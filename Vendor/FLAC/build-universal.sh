#!/bin/sh
set -eu
vendor_dir=$(CDPATH= cd -- "$(dirname -- "$0")" && pwd)
work=$(mktemp -d "${TMPDIR:-/tmp}/audit-flac.XXXXXX")
trap 'rm -rf "$work"' EXIT
archive="${1:-$work/flac-1.5.0.tar.xz}"
if [ ! -f "$archive" ]; then curl -fLsS https://downloads.xiph.org/releases/flac/flac-1.5.0.tar.xz -o "$archive"; fi
test "$(shasum -a 256 "$archive" | cut -d' ' -f1)" = f2c1c76592a82ffff8413ba3c4a1299b6c7ab06c734dee03fd88630485c2b920
# Build static codec slices individually so the exported bridge can link each one with the
# corresponding architecture.
for arch in arm64 x86_64; do (
    host=$arch
    if [ "$arch" = arm64 ]; then host=aarch64; fi
    dir="$work/$arch"
    mkdir "$dir"
    tar -xf "$archive" -C "$dir"
    cd "$dir/flac-1.5.0"
    export SDKROOT="$(xcrun --show-sdk-path)"
    export CC="/usr/bin/clang -arch $arch" CXX="/usr/bin/clang++ -arch $arch"
    export CFLAGS="-O2 -fPIC -mmacosx-version-min=15.0 -isysroot $SDKROOT"
    ./configure --host="$host-apple-darwin" --disable-shared --enable-static --disable-ogg \
        --disable-cpplibs --disable-doxygen-docs --disable-examples --disable-programs
    make -C src/libFLAC -j"$(sysctl -n hw.logicalcpu)" >/dev/null
    /usr/bin/clang -arch "$arch" $CFLAGS -Iinclude "$vendor_dir/AudioFLAC.c" -dynamiclib \
        -install_name @rpath/libAUditFLAC.dylib src/libFLAC/.libs/libFLAC.a -o "$dir.dylib"
); done
lipo -create "$work/arm64.dylib" "$work/x86_64.dylib" -output "$vendor_dir/libAUditFLAC.dylib"
codesign --force --sign - "$vendor_dir/libAUditFLAC.dylib"
