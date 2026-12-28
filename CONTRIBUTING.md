# Contributing to Vibophone

Musicians can help without writing code. Open an [issue](https://github.com/vibenya/vibophone/issues) with your iPhone model, iOS version, app build, audio route and the shortest sequence of gestures that reproduces the problem. Tell us where the sound or response surprised you. Only attach recordings you have permission to share.

For sensitive reports, use [private support](https://vibophone.com/support/). Keep personal data, signing files and credentials out of issues and patches.

## Where to start

- `App/InstrumentScreen.swift` and `App/TouchSurface.swift` connect the playing surface to the model.
- `App/SynthPanel.swift` and `App/InstrumentModel.swift` handle sound controls and preset recall.
- `Sources/MusicCore/RuleFingering.swift` maps gestures to notes. `SynthRenderer.swift`, `LiveLooper.swift` and `HarmonyLoop.swift` handle sound and timing.
- `Tests/MusicCoreTests/` covers the engine. `Tests/BlueHourUITests/` exercises the iPhone app.

## Make a small change

1. Fork the repository, create a branch and follow the [build instructions](README.md#build-from-source).
2. Keep the patch focused. For a bug, add a test that reproduces it. Avoid locks, allocations and file access on the audio rendering thread.
3. After adding or removing Swift files, run `python3 Scripts/generate_project.py` and include the updated Xcode project. This replaces manual project edits. Edit `Scripts/generate_settings.py` to change advanced settings, then run it with Python 3 to refresh the settings bundle.
4. Run `swift test`. For interface changes, choose a **disposable simulator** from the list below. The UI tests reset app data and change settings. Use an English-language simulator with no recordings to keep.

```sh
xcrun simctl list devices available
VIBOPHONE_SIMULATOR="iPhone 18 Pro" sh Scripts/test_ios_simulator.sh
```

Replace the example with the exact simulator name on your Mac. To check a simulator build without running UI tests, use the following command.

```sh
xcodebuild -project BlueHour.xcodeproj -scheme BlueHour -configuration Debug \
  -destination 'generic/platform=iOS Simulator' CODE_SIGNING_ALLOWED=NO build
```

In your pull request, describe the audible or visible change and list what you tested. For performance changes, check sustained notes, rapid taps and a running loop on an iPhone when possible. Mention anything you could only test in the simulator.

Contributions are welcome under the [MIT License](LICENSE). Please leave out local signing settings, build output, personal recordings and unrelated changes.
