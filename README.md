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

## Find a sound

Pick a register, then tap the sound button at the top left. Tap **Choose sound** to browse the current voice by feel, or use the arrows to try one at a time. Tap a name to hear it. **Done** keeps the choice and **Cancel** restores the sound you came in with.

| Voice | Sounds | Try |
|---|---:|---|
| Bass | 14 | Trip Hop Bass, Hard Bass, Rubber Ladder |
| Tenor | 10 | Square Reed, Shadow Pulse, Felt Vibes |
| Alto | 9 | Sprout Whistle, Glass Vibes, Solo Viola |
| Harmony · Pad | 9 | Slow Aurora, Glacial Choir, Smoked Chords |
| Harmony · Arpeggio | 8 | Star Drops, Tape Marimba, Harp Thread |

These are original synth settings. The mallet control blends in a struck bar with a short metallic attack. Try a short tap and a held note to hear the difference.

**Swipe the sound button left or right while playing** to cycle through sounds. Saving a sound to a numbered slot makes swipes cycle through your saved slots instead. The full collection stays available inside the panel.

Tap the save arrow and pick one of four slots. Long-press a saved slot to clear it. Bass, tenor and alto each remember their last sound and four slots. On upgrade, each starts with a copy of the previous melody bank. The four harmony slots each store both voices, their motion and the selected mode. Tap the sliders in the panel for finer controls. Additional preferences live in Settings → Apps → Vibophone.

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
