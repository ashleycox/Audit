#!/bin/sh
set -eu
vendor_dir=$(CDPATH= cd -- "$(dirname -- "$0")" && pwd)
work=$(mktemp -d "${TMPDIR:-/tmp}/audit-lame.XXXXXX")
trap 'rm -rf "$work"' EXIT
archive="$vendor_dir/lame-3.100.tar.gz"
expected=ddfe36cab873794038ae2c1210557ad34857a4b6bdc515785d1da9e175b1da1e
test "$(shasum -a 256 "$archive" | cut -d' ' -f1)" = "$expected"
# Build each architecture with its own compiler target, then combine the resulting libraries for the
# macOS app bundle.
for arch in arm64 x86_64; do
    mkdir "$work/$arch"
    tar -xzf "$archive" -C "$work/$arch"
    (
        cd "$work/$arch/lame-3.100"
        # The upstream export list also names the disabled decoder and an obsolete constructor.
        sed -i '' -E '/^(hip_|lame_decode|lame_init_old)/d' include/libmp3lame.sym
        host=$arch
        if [ "$arch" = arm64 ]; then host=aarch64; fi
        CC="/usr/bin/clang -arch $arch" CFLAGS="-O2 -isysroot $(xcrun --show-sdk-path) -mmacosx-version-min=15.0" \
            ./configure --host="$host-apple-darwin" --disable-frontend --disable-decoder \
                        --disable-gtktest --disable-nasm --disable-static --enable-shared || { tail -160 config.log; exit 1; }
        make -C libmp3lame -j"$(sysctl -n hw.logicalcpu)"
        cp libmp3lame/.libs/libmp3lame.0.dylib "$work/$arch.dylib"
    )
    install_name_tool -id @rpath/libmp3lame.dylib "$work/$arch.dylib"
done
lipo -create "$work/arm64.dylib" "$work/x86_64.dylib" -output "$vendor_dir/libmp3lame.dylib"
codesign --force --sign - "$vendor_dir/libmp3lame.dylib"
