# Contributing to AUdit

## Set up a local checkout

Clone the repository or your fork and start a branch from the default branch. Open `AUdit.xcodeproj` and select the shared **AUdit** scheme. You can build with ad hoc signing or use your own Apple development team. [Build guide](docs/build-and-distribution.md)

## Develop a change

- Use native macOS controls and test them with the keyboard and VoiceOver. Keep focus on the right control after a change. Text fields keep their usual editing keys.
- Use the same action and disabled state for a command in the menu, toolbar, context menu and Keyboard Shortcuts. Give new commands and controls stable shortcut IDs. Keep the ID if the label changes.
- Keep playback, winding and marking a selection as separate actions. Store edit bounds in sample frames. Check audio formats and ranges where the app reads, writes or converts them. Keep the last good copy when a save fails.
- Update the interface on the main actor. Run file I/O, waveform generation and audio processing off it. In a real-time audio callback, keep the work bounded and avoid allocation, locks, logging, disk access and new tasks.
- Keep code with the feature that uses it. Use comments to explain assumptions, units, ownership and what happens when the code fails. [Workflows and shortcuts](docs/manual.md)

## Verify the change

Use the shared **AUdit** scheme. Run the checks that cover the code you changed. For example, build the app or run the background keyboard routing tests from the repository root.

```sh
xcodebuild -project AUdit.xcodeproj -scheme AUdit -destination "platform=macOS,arch=$(uname -m)" build
xcodebuild -project AUdit.xcodeproj -scheme AUdit -destination "platform=macOS,arch=$(uname -m)" \
  -only-testing:AUditTests/LocalKeyboardRoutingTests test
```

- Test edits with known samples. Check the channels, frame count and selection. Test keyboard actions on an offscreen responder with separate preferences and speech turned off in the test.
- Try the command where users will find it. Check when it should be available and when it should be disabled. Use **AUdit Interactive Tests** if the test needs a visible window, VoiceOver or hardware.
- For a visible change, check the window at its smallest size, while resizing and in full screen. Look at the relevant appearances. Check that labels fit, controls line up and focus and disabled states are easy to see. Work offscreen or in an isolated session. [Test options](docs/build-and-distribution.md#build-and-test)

## Update the manual and Help

If the change affects how someone uses AUdit, update the manual and feature list. Use the labels shown in the app. Say when the control appears, what it does and how to use it with the keyboard and VoiceOver. Refresh screenshots of the steps that changed. Use demo data and write alt text that names the controls or describes the result.

Regenerate the Help book after changing the manual or one of its images. Run the generator with `--check` and include the generated Help changes. [Manual](docs/manual.md) · [Feature list](docs/features.md) · [Help book setup](docs/build-and-distribution.md#update-the-help-book)

## Submit a contribution

Keep each change focused. Keep build products, local signing files, credentials and private audio out of commits. If you work from a fork, push your branch there and open a pull request against this project's default branch. Describe the problem, what changed, what you checked and which checks still need hardware or a separate setup. [GNU General Public License version 3](LICENSE)

## Support AUdit

If you like AUdit and you’d like to support my work, you can [make a donation](https://www.paypal.com/donate/?hosted_button_id=WMLX4PLED9PRE). There’s no pressure or hard sell. AUdit is and always will be free.
