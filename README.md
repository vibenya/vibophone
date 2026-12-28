# Vibophone

Vibophone is a free, open-source instrument for iPhone. Touch the blank screen to play a note. Lift your finger and a ring stays behind. Tap that ring to repeat the note, or move into open space to find the next one.

[App Store](https://apps.apple.com/app/vibophone/id6811673908) · [Watch and listen](https://vibophone.com/) · [TestFlight](https://testflight.apple.com/join/Gj5TcHb3) · [Source](https://github.com/vibenya/vibophone)

Requires iOS 18 or later. No account, ads, purchases or subscription. The source and beta can include features ahead of the App Store release.

## Play your first loop

1. Tap near the middle, then a little higher. Vertical movement follows the scale. Sideways movement gives you semitones. Try playing with two fingers at once.
2. Tap an empty ring at the bottom. Your next note starts the recording. Play a short phrase, then tap the same ring to loop it.
3. Pick another register at the top and play over your phrase. Tap the active register again to change octave.
4. Swipe a loop sideways to mute or unmute it. Drag up or down for volume. Double-tap to delete it.

Open the chord tab to play harmony. Its own ring records chord changes. Enable the chain in settings to transpose new melody notes with the chords while preserving the intervals.

## Keep a sound you like

Open the sound button at the top left. Adjust the synth, tap the save arrow and pick one of four numbered slots. Tap a filled slot to recall it. Melody and harmony have separate banks.

While playing, **swipe the sound button left or right** to cycle through saved sounds without opening the panel. Tap the sliders in the sound panel for more controls. Long-press a saved slot to clear it. Additional preferences live in Settings → Apps → Vibophone on your iPhone.

## Build from source

Use a Mac with full Xcode, the iOS SDK and an iPhone simulator running iOS 18 or later. This project uses Apple frameworks and Swift's standard libraries. There are no external packages to install.

```sh
git clone https://github.com/vibenya/vibophone.git
cd vibophone
open BlueHour.xcodeproj
```

Choose the **BlueHour** scheme and an iPhone simulator, then press **⌘R**. BlueHour is the internal project name. For your own iPhone, select your signing team and a unique bundle identifier under **Signing & Capabilities**. Use a separate identifier to protect your installed app and its recordings.

Run the music engine tests on macOS 15 or later with Swift 6 or later.

```sh
swift test
```

See [Contributing](CONTRIBUTING.md) for UI checks and a guide to the code.

## Feedback and license

[Report an issue](https://github.com/vibenya/vibophone/issues) or [contact the developer privately](https://vibophone.com/support/). Describe the gesture, what you heard and what you expected.

[MIT License](LICENSE) · [Privacy](https://vibophone.com/privacy/)
