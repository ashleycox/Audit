# TagLib in AUdit

AUdit uses TagLib 2.3.2 to read and edit tags and cover art. When you save changes, AUdit writes the tags to a temporary copy before replacing the file. Swift calls TagLib through `AudioTags.mm`. Xcode signs the library when it copies it into the app.

The source archive contains both licence texts and the author list. Its SHA-256 is `3ca2d8afaa7f1cf7f6ed10e511ebc368bfacd6dcaa3dbfa690b89e502e8963dc`. The app includes the Mozilla Public License. [TagLib source archive](taglib-2.3.2.tar.gz) · [Bundled licence](TagLibLicense.txt) · [TagLib project](https://taglib.org/)

To rebuild the library for Apple silicon and Intel, install CMake and the Xcode command-line tools. Run these commands from the project root to build it, check both architectures and verify the signature.

```sh
Vendor/TagLib/build-universal.sh
lipo -archs Vendor/TagLib/libAUditTags.dylib
codesign --verify --strict Vendor/TagLib/libAUditTags.dylib
```
