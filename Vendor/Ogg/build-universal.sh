#!/bin/sh
set -eu
vendor_dir=$(CDPATH= cd -- "$(dirname -- "$0")" && pwd)
work=$(mktemp -d "${TMPDIR:-/tmp}/audit-ogg.XXXXXX")
trap 'rm -rf "$work"' EXIT
archives="${1:-$work}"
mkdir -p "$archives"
fetch() {
    archive="$archives/$2"
    if [ ! -f "$archive" ]; then curl --fail -LsS "https://downloads.xiph.org/releases/$1/$2" -o "$archive"; fi
    test "$(shasum -a 256 "$archive" | cut -d' ' -f1)" = "$3"
}
fetch ogg libogg-1.3.5.tar.xz c4d91be36fc8e54deae7575241e03f4211eb102afb3fc0775fbbc1b740016705
fetch vorbis libvorbis-1.3.7.tar.xz b33cc4934322bcbf6efcbacf49e3ca01aadbea4114ec9589d1b1e9d20f72954b
fetch opus opus-1.5.2.tar.gz 65c1d2f78b9f2fb20082c38cbe47c951ad5839345876e46941612ee87f9a7ce1
fetch opus libopusenc-0.2.1.tar.gz 8298db61a8d3d63e41c1a80705baa8ce9ff3f50452ea7ec1c19a564fe106cbb9
fetch opus opusfile-0.12.tar.gz 118d8601c12dd6a44f52423e68ca9083cc9f2bfe72da7a8c1acb22a80ae3550b
for arch in arm64 x86_64; do (
    host=$arch
    if [ "$arch" = arm64 ]; then host=aarch64; fi
    prefix="$work/$arch"
    mkdir -p "$prefix/src"
    cd "$prefix/src"
    export CC="/usr/bin/clang -arch $arch"
    export CFLAGS="-O2 -fPIC -isysroot $(xcrun --show-sdk-path) -mmacosx-version-min=15.0"
    export SDKROOT="$(xcrun --show-sdk-path)"
    export CPPFLAGS="-I$prefix/include -isysroot $SDKROOT"
    export LDFLAGS="-L$prefix/lib -isysroot $SDKROOT -arch $arch -mmacosx-version-min=15.0"
    export PKG_CONFIG_LIBDIR="$prefix/lib/pkgconfig"
    for component in libogg-1.3.5 libvorbis-1.3.7 opus-1.5.2 libopusenc-0.2.1 opusfile-0.12; do (
        tar -xf "$archives/$component".tar.*
        cd "$component"
        # Apply the AUdit patch to the extracted source for each architecture so the reader accepts
        # an explicit discrete channel map.
        if [ "$component" = opusfile-0.12 ]; then
            patch -p1 < "$vendor_dir/opusfile-discrete.patch"
        fi
        if [ "$component" = libvorbis-1.3.7 ]; then
            sed -i '' 's/-force_cpusubtype_ALL//g' configure
        fi
        export DEPS_LIBS="-L$prefix/lib -lopus -logg"
        export DEPS_CFLAGS="-I$prefix/include/opus"
        ./configure --with-ogg="$prefix" --disable-oggtest --host="$host-apple-darwin" --prefix="$prefix" --disable-shared --enable-static \
                    --disable-http --disable-examples --disable-doc --disable-extra-programs || { grep -B12 -A10 error: config.log | tail -100; exit 1; }
        make -j"$(sysctl -n hw.logicalcpu)" install >/dev/null
    ); done
    /usr/bin/clang -arch "$arch" $CFLAGS $CPPFLAGS -I"$prefix/include/opus" "$vendor_dir/AudioOgg.c" -dynamiclib \
        -install_name @rpath/libAUditOgg.dylib $LDFLAGS -lopusenc -lopusfile -lopus -lvorbisenc -lvorbisfile -lvorbis -logg -o "$work/$arch.dylib"
); done
lipo -create "$work/arm64.dylib" "$work/x86_64.dylib" -output "$vendor_dir/libAUditOgg.dylib"
codesign --force --sign - "$vendor_dir/libAUditOgg.dylib"
