# Origin of `app/Packages/`

These packages come from earlier projects by the same author.

| Package | Project | Changes |
|---|---|---|
| AudioCore | Afinador (tuner) | Recording: `AudioCapture` copies the chosen channel to a second ring buffer while recording, and `drain()` writes it to a mono float32 WAV (`startRecording(to:)`, `stopRecording()`). `TunerEngine` exposes `startRecording`, `stopRecording`, `isRecording`, `recordedSeconds`, `adoptCapture()` and `releaseCapture()` to share the capture with the tuner. Tuning names, messages and advice are in English. |
| ReaderCore | Reader | New `Package.swift` with the `ReaderKit` and `ReaderPDF` products. `IconTests.swift` removed (it tested the Reader app icon). `LocalizationTests.everyKeyUsedInSourcesExists` no longer scans `Sources/ReaderApp` (not copied), and its minimum went from 100 to 15 keys. |
| PolymeterUI | Polymeter | Stringed Hands module. `RootView.swift` rewritten: `PolymeterModule` without the POLYMETER header, PDF guide or icon, with a `Finish.hub(dark:)` finish built from the app's design tokens. The sync loop only runs while it plays. Texts in English. `Design/StageStyle.swift` copies the `StageStyle` enum from `MetronomeKit/Theme.swift`. |
| MetronomeKit | Polymeter | Target `MetronomeKit` in `app/Package.swift`. New `Exports.swift` re-exports `StringHubKit` (where the bindings live) and imports SwiftUI. `MetronomeStore.swift` saves to `Application Support/Stringed Hands/metronome-project.json`. Default names and sound names are in English. |

`mpmPerformance` (AudioCore) measures wall-clock time and fails when it runs in parallel with the pitch sweeps, so `scripts/test.sh` runs it on its own.
