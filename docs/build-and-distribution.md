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
xcodebuild -project AUdit.xcodeproj -scheme AUdit -destination "platform=macOS,arch=$(uname -m)" build
xcodebuild -project AUdit.xcodeproj -scheme AUdit -destination "platform=macOS,arch=$(uname -m)" test
```

Add `-only-testing:AUditTests/LocalKeyboardRoutingTests` to run just the keyboard routing suite. The background tests leave desktop focus where it is. New unit tests run here by default. If a suite needs a visible window, add its filename to `AUDIT_INTERACTIVE_SOURCES` in [TestSources.xcconfig](../Configuration/TestSources.xcconfig). The two hosts use that list to keep the suite out of the background run and include it in the interactive run. Use **AUdit Interactive Tests** for checks that need a visible window or audio hardware.

The tests generate their own audio and plug-in settings. The test bundle includes a VST3 echo, a delay that reports 317 frames of latency, an effect that fails on its second block, a gain control and a guitar amp. The spatial tests mix two generated tracks.

The speech tests use a system voice and generated transcript data. Checks for specific voices, speech recognition, translation and Apple Intelligence depend on which resources macOS has installed.

[Background plan](../Configuration/AUdit.xctestplan) · [Interactive plan](../Configuration/AUdit%20Interactive.xctestplan) · [VST3 gain test](../AUditTests/Multitrack/LiveMonitorTests.swift) · [Guitar amp test](../AUditTests/Multitrack/GuitarAmpTests.swift)

### Check the app in a foreground session

The **AUdit Interactive Tests** scheme builds a separate copy of AUdit with its own bundle identifier and preferences. It runs the interactive unit tests and the app tests. Run the background plan separately. The app tests create temporary WAV files, a project in the older file format and a practice sound. The test copy clears its own preferences at launch. It does not change the startup choice in your usual copy of AUdit.

The background plan collects code coverage. The interactive plan leaves it off because Xcode cannot reliably read profiles from the sandboxed UI test runner. Both plans still run the tests and record failures and runtime warnings.

Build the tests without opening any windows first.

```sh
xcodebuild -project AUdit.xcodeproj -scheme 'AUdit Interactive Tests' -destination "platform=macOS,arch=$(uname -m)" build-for-testing
```

Use a logged-in, unlocked Mac set aside for testing. The tests move the pointer, open menus and type into windows. Run the following command with the same build settings and Derived Data location. Rebuild first if the source has changed.

```sh
xcodebuild -project AUdit.xcodeproj -scheme 'AUdit Interactive Tests' -destination "platform=macOS,arch=$(uname -m)" test-without-building
```

Add `-only-testing:AUditUITests` for the app tests or `-only-testing:AUditTests` for the foreground unit tests. Check that the result includes the suites you selected. These tests check the controls that macOS exposes to automation. A VoiceOver session, listening checks and recording through a physical interface still need separate checks.

### Measure large sessions

Run the **AUdit Performance** plan separately on local APFS with 24 GB of free temporary space. Use an idle Mac on power and compare runs on the same hardware, display scale, macOS and Xcode versions. The plan generates its recordings and uses the bundled test plug-in. It runs in the background, with coverage turned off by the command below.

~~~sh
xcodebuild -project AUdit.xcodeproj -scheme AUdit -destination "platform=macOS,arch=$(uname -m)" \
  -testPlan 'AUdit Performance' -enableCodeCoverage NO \
  SWIFT_OPTIMIZATION_LEVEL=-O SWIFT_COMPILATION_MODE=wholemodule test
~~~

To measure one workload, add `-only-testing:AUditTests/AudioPerformanceBenchmarks/testLargeMixerDuringPlayback` before `test`, replacing the final name as needed. Open the test log in Xcode for timings, physical memory and storage counters. For repeated operations the median describes a typical run, and the 95th percentile shows how long the slower operations took. Compare the slowest run too. Process footprint includes allocator pages and framework caches. Check it alongside the tests for retained documents and sessions.

| Test | What it measures |
| --- | --- |
| `testRepeatedLargeProjectOpenClose` | Save a 200-track project with 6,400 clips. After one warm-up, read the package, attach the document session, index every clip and close the project 20 times. The test checks that the document and its session are released after each close. |
| `testLargeMixerDuringPlayback` | Mix 200 simultaneous stereo tracks in 100 consecutive 50 ms blocks. Check both output channels and every track meter. Replay these readings through the playback clock update and lay out the 910 × 460 mixer offscreen. The first and last draws include software rendering. |
| `testLongUndoHistoryAndRelease` | Delete 1,000 separate passages, undo each edit and redo them all. Time the commands with the document history attached. Check the cut boundaries, restored audio and memory use before editing, with the history retained and after closing. |
| `testMultiHourWaveformZoomAndScroll` | Build a two-hour stereo waveform. Zoom 20 times around the middle of the recording and scroll a ten-second window 100 times. Check the displayed peaks against samples and report cache use and tile builds. |
| `testRepeatedSeeksAcrossDistinctEditedSources` | Measure cold preparation and 1,000 seeks across 960 clips with a delayed insert. The 95th and 99th percentiles cover requests for a 512-frame buffer, excluding sample checks. |
| `testDenseOneHourEditingSession` | Feed a four-track mix for an hour using shared media. Measure RMS, waveform generation and the storage cost of resaving after a track rename. |
| `testFourDistinctHourLongStereoSources` | Generate four independent 48 kHz PCM16 stereo recordings, open their packed snapshots and feed every sample through the mix. Count blocks that take longer to render than their playback duration. |
| `testSevenHourPortableProject` | Open a single stereo PCM16 recording larger than 4 GiB. Read both channels at 1,000 offsets, retain 100 edits, then save, trim, resave and reopen the project. |

For the four independent sources, the default is the Mac’s temporary folder. To measure this workload separately on an APFS RAM disk with at least 3 GiB free, set `AUDIT_BENCHMARK_RAM_VOLUME` to its mount point in the test environment or pass `TEST_RUNNER_AUDIT_BENCHMARK_RAM_VOLUME` to `xcodebuild`. Compare these results only with other RAM disk runs.

[Performance plan](../Configuration/AUdit%20Performance.xctestplan) · [Session tests](../AUditTests/Audio/LargeSessionBenchmarks.swift) · [Audio tests](../AUditTests/Audio/AudioPerformanceBenchmarks.swift)

For the seven-hour test, the targets are under five seconds each for source open, project reopen and a trim-only resave, and under 90 seconds for the first verified save. The 95th percentile must be below 10 ms for a 512-frame read and 5 ms for a cut. The waveform editor also runs 100 seek and delete commands, then undoes every cut. The 95th percentile for each command must stay below 16 ms. Sampled process footprint growth must stay below 512 MiB. The log also reports the process’s peak physical footprint and peak resident bytes, which include mapped file pages. Timing excludes fixture generation, window drawing and device latency. The test removes its temporary directory on exit.


### Check a release candidate

Record the source revision, app version and build number, macOS version, Mac model, audio devices and test results for each run. Keep the original documents and use copies for upgrade and recovery checks.

- [ ] Run the background plan first, then the interactive and performance plans. Check test counts, failures, skips and diagnostics in each result bundle.
- [ ] On a clean account, launch without a document, open a WAV and an AUdit project from Finder, then try all five startup choices. Check that opening an existing file never creates an extra window. Repeat on the oldest supported macOS version and the current version.
- [ ] Upgrade an account with older shortcut layouts, settings, presets and projects. Check removed and reassigned keys, per-project overrides and missing media. Edit a copy of an older project, save it and reopen it. Compare clip positions, fades, source audio and channel order.
- [ ] Edit an interview using the pointer, keyboard and VoiceOver. Check focus when opening and leaving the track list, mixer, effect sheets and Settings. Test a small window, full screen, light and dark appearances, increased contrast and enlarged text.
- [ ] Record on built-in and external inputs. Check channel assignments, monitoring, latency, permission denial and recovery after disconnecting an input. Listen to a cut, a loop, a processed selection and the exported mix. Check for missing samples, changed levels and unexpected silence.
- [ ] Interrupt an edit and a save on disposable copies. Check the last saved document, recovered takes and missing-media workflow. Check that failed exports preserve existing files and identify any outputs that need another attempt.
- [ ] Run `python3 Help/generate-help.py --check` in the Help environment. Open Help from the app, follow links and check that the illustrations load. Test Quick Look in Finder.
- [ ] For distribution, check the final app and installer signatures and notarisation tickets. Install on a clean Mac and upgrade a previous installation. Test launching, opening both document types and updating from the signed feed. Record any checks that still need hardware or credentials.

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
