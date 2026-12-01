# Build AUdit from source

Use Xcode with the macOS 27 SDK or later. AUdit runs on macOS 26 or later. The project uses Swift 6 with complete concurrency checking.

Open `AUdit.xcodeproj`, select the shared **AUdit** scheme and choose **Product → Run**. Xcode fetches the pinned Sparkle package and uses the audio libraries supplied with the project. [Third-party code and licences](../Vendor/README.md)

## Local signing

AUdit uses ad hoc signing for local builds by default. To use your Apple Development certificate, add your account in **Xcode → Settings → Accounts**. For a new signing setup, copy the example from the project root.

```sh
cp Configuration/Signing.local.xcconfig.example Configuration/Signing.local.xcconfig
```

Set `DEVELOPMENT_TEAM` in your copy to your Apple Team ID. The local file is ignored by Git. The app, plug-in worker, Quick Look extensions and tests use it. [Signing example](../Configuration/Signing.local.xcconfig.example)

The app turns off hardened runtime for ad hoc builds so it can load the bundled audio libraries. Setting a team turns hardened runtime on. The **AUdit App Store** scheme uses the sandboxed build configuration and needs a development team.

## Build and test

Use the **AUdit** scheme for a normal run. It runs the optimised build. For a debug session, select the **AUdit Tests** scheme and choose **Product → Run**. Both schemes use the background test plan when you choose **Product → Test**.

From the project root, run a build or the full background test plan.

```sh
xcodebuild -project AUdit.xcodeproj -scheme AUdit -destination 'platform=macOS' build
xcodebuild -project AUdit.xcodeproj -scheme AUdit -destination 'platform=macOS' test
```

Add `-only-testing:AUditTests/LocalKeyboardRoutingTests` to run just the keyboard routing suite. The background tests leave desktop focus where it is. Use **AUdit Interactive Tests** for checks that need a visible window or audio hardware. Some plug-in tests need local test plug-ins. [Background plan](../Configuration/AUdit.xctestplan) · [Interactive plan](../Configuration/AUdit%20Interactive.xctestplan) · [VST3 gain test](../AUditTests/Multitrack/LiveMonitorTests.swift) · [Guitar amp test](../AUditTests/Multitrack/GuitarAmpTests.swift)

Select the **AUdit Performance** test plan under the **AUdit** scheme for audio benchmarks. For comparable timings, turn off code coverage and set `SWIFT_OPTIMIZATION_LEVEL=-O` and `SWIFT_COMPILATION_MODE=wholemodule`. The independent-source test needs an APFS RAM disk with at least 3 GiB free. Set `AUDIT_BENCHMARK_RAM_VOLUME` to the mount point in the test environment, or pass `TEST_RUNNER_AUDIT_BENCHMARK_RAM_VOLUME` to `xcodebuild`. [Performance plan](../Configuration/AUdit%20Performance.xctestplan) · [Benchmark tests](../AUditTests/Audio/AudioPerformanceBenchmarks.swift)

## Test app updates

Set `AUDIT_ENABLE_DEV_UPDATES = YES` in `Configuration/Signing.local.xcconfig` to show the update commands in a source build.

To use your own signed test feed, set `AUDIT_UPDATE_FEED_URL` and `AUDIT_UPDATE_PUBLIC_KEY` in that file. Write the URL as `https:/$()/example.com/appcast.xml` so Xcode keeps both slashes. Use the Ed25519 public key for the feed and update archives. Keep the private key in Keychain.

Run the **AUdit** scheme and choose **AUdit → Check for Updates…**. Mac App Store builds get updates through the App Store. [Update controls](manual.md#check-for-updates)

## Update the Help book

Edit the manual, then run the Help generator from the project root. Xcode copies the generated book into the app. [Manual](manual.md)

```sh
help_venv=$(mktemp -d)
python3 -m venv "$help_venv"
"$help_venv/bin/python" -m pip install 'markdown-it-py==4.0.0'
"$help_venv/bin/python" Help/generate-help.py
"$help_venv/bin/python" Help/generate-help.py --check
```

Each level-two heading becomes a Help topic. When you add or rename one, update its entry in `TOPIC_GROUPS` in the generator. Level-three headings appear under **On this page**. Lower headings also get links. The heading above a table gives it a name. The first column labels its rows. [Help generator](../Help/generate-help.py)

Take screenshots in an isolated session or render them offscreen. Use demo files such as `audit-demo.wav` and FM music when the steps need a waveform. Crop the image to show the working area. Check for readable labels and make sure the image shows only demo content.

Save screenshots in `docs/images`. Put each image on its own line near the step it illustrates. Write alt text that names the control or shows how it looks after the step. Check that the instructions still work without the image. Review narrow and wide views of the Help topic, and include the generated Help files when you submit the change. The `--check` command compares the generated HTML and images against the manual.

## Support AUdit

AUdit is developed by [Ashley Cox](https://ashleycox.co.uk).

If you like AUdit and you’d like to support my work, you can [make a donation](https://www.paypal.com/donate/?hosted_button_id=WMLX4PLED9PRE). There’s no pressure or hard sell. AUdit is and always will be free.
