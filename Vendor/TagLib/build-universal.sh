#!/bin/sh
set -eu
vendor_dir=$(CDPATH= cd -- "$(dirname -- "$0")" && pwd)
work=$(mktemp -d "${TMPDIR:-/tmp}/audit-tags.XXXXXX")
trap 'rm -rf "$work"' EXIT
archive="$vendor_dir/taglib-2.3.2.tar.gz"
test "$(shasum -a 256 "$archive" | cut -d' ' -f1)" = 3ca2d8afaa7f1cf7f6ed10e511ebc368bfacd6dcaa3dbfa690b89e502e8963dc
tar -xzf "$archive" -C "$work"
# Build both macOS slices into a static library. The app ships the bridge dylib, with TagLib
# compiled into it.
cmake -S "$work/taglib-2.3.2" -B "$work/build" -DCMAKE_OSX_ARCHITECTURES='arm64;x86_64' \
    -DCMAKE_OSX_DEPLOYMENT_TARGET=26.0 -DCMAKE_INSTALL_PREFIX="$work/install" -DCMAKE_BUILD_TYPE=Release \
    -DBUILD_TESTING=OFF -DBUILD_BINDINGS=OFF -DBUILD_SHARED_LIBS=OFF -DVISIBILITY_HIDDEN=ON \
    -DWITH_APE=OFF -DWITH_ASF=OFF -DWITH_DSF=OFF -DWITH_MATROSKA=OFF -DWITH_MOD=OFF -DWITH_SHORTEN=OFF -DWITH_TRUEAUDIO=OFF
cmake --build "$work/build" --parallel 8
cmake --install "$work/build"
xcrun clang++ -arch arm64 -arch x86_64 -std=c++17 -O2 -fvisibility=hidden -fobjc-arc -mmacosx-version-min=26.0 \
    -I"$work/install/include" "$vendor_dir/AudioTags.mm" "$work/install/lib/libtag.a" -lz -framework Foundation \
    -dynamiclib -install_name @rpath/libAUditTags.dylib -o "$work/libAUditTags.dylib"
codesign --force --sign - "$work/libAUditTags.dylib"
mv "$work/libAUditTags.dylib" "$vendor_dir/libAUditTags.dylib"
