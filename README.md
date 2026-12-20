<p align="center">
  <img src="docs/screenshots/app-icon.png" width="128" alt="Stringed Hands">
</p>

<h1 align="center">Stringed Hands</h1>

<p align="center">
  Your guitar practice in one macOS window.<br>
  Free, no account, no subscription. Your data stays yours.
</p>

![Home](docs/screenshots/home.png)

## What it does
- **Guitar Pro tabs** (`.gp`, `.gpx`, `.gp5`, `.gp4`, `.gp3`) with multitrack, a mixer, standard notation and speed control without changing pitch. Play along with the original recording or a YouTube video, and sync the tab by tapping the bars.
- **Routines and a practice journal:** build your own programme in blocks, practise with the session clock and keep a journal in Markdown. Statistics show your streaks and minutes.
- **Fretboard trainer** played with your guitar plugged in: find and name notes, every position, intervals, reading tab and reading notation. A learning path starts with two notes on the low E string and ends with all twelve notes against the clock.
- **Chords, scales and modes** with fingerings for your tuning, plus a reference piano.
- **Tuner** and a **polyrhythmic metronome** (Polymeter).
- **Library** for method books in PDF and EPUB, audio (the tracks from your books) and videos, with folders and tags. It can link a Calibre library, read-only.
- **Practice packs:** import a programme a teacher shares with you without losing anything of yours.
- **Assistant (MCP):** Claude or another compatible assistant can read your routines and statistics and suggest new routines. It never deletes or replaces your files.

## Screenshots
| | |
|---|---|
| ![Tab](docs/screenshots/tab-player.png) | ![Fretboard trainer](docs/screenshots/fretboard.png) |
| ![Chords](docs/screenshots/chords.png) | ![Modes](docs/screenshots/modes-dark.png) |
| ![Scales](docs/screenshots/scales.png) | ![Piano](docs/screenshots/piano-dark.png) |
| ![Tuner](docs/screenshots/tuner-dark.png) | ![Polymeter](docs/screenshots/polymeter-dark.png) |
| ![Statistics](docs/screenshots/statistics.png) | |

## Install
On an Apple Silicon Mac with macOS 26 or later, [download the DMG](https://github.com/amusingfran/StringedHands/releases/download/v1.0/StringedHands-1.0.dmg), open it and drag Stringed Hands to Applications.

The app is not notarized by Apple. The first time you open it, macOS says it can't verify it: go to **System Settings › Privacy & Security** and click **Open Anyway**. You only do this once.

The DMG includes both instrument banks. You can play tabs offline from the first launch.

## Getting started
The app comes without music or books: you bring your own.

![Welcome](docs/screenshots/welcome.png)

- Click **Add files**, or drag files and folders onto the window. The app **copies** them into your data folder and leaves the originals alone.
- Tabs and LilyPond exercises go to `Tabs/`, PDF and EPUB books to `Methods/`, and audio (`.mp3`, `.m4a`, `.wav`, `.aiff`, `.flac`) to `Audio/`.
- Videos are YouTube links; add them from the Videos section.
- To connect the trainer and the tuner to your guitar, pick your audio interface in **Settings › Audio**.

## Your data
Everything is saved as plain files in a folder you choose (`~/Guitar/` by default): tabs, method books, routines, journal and notes. You can open, move or back them up like any other file. No account, no cloud, no telemetry.

## Build from source
You need Xcode 27 (or the Command Line Tools with Swift 6) and stable Rust from [rustup](https://rustup.rs).
```bash
./scripts/fetch-assets.sh   # fonts and sounds for development
./scripts/build-ffi.sh      # Rust core and Swift bindings
./scripts/install.sh        # builds and installs "Stringed Hands.app" in /Applications
```
`./scripts/test.sh` runs every test and `./scripts/make-dmg.sh` builds the DMG. More in [docs/BUILD_INSTRUCTIONS.md](docs/BUILD_INSTRUCTIONS.md).

## Support
If Stringed Hands is useful to you, you can support its development on [GitHub Sponsors](https://github.com/sponsors/amusingfran). Thank you!

## License
Stringed Hands is released under the [MIT](LICENSE) license. Third-party resources keep their own:

| Resource | License |
|---|---|
| [Phosphor](https://github.com/phosphor-icons/core) icons | MIT |
| Space Grotesk, Geist and Bravura (SMuFL) | SIL OFL 1.1 |
| GeneralUser GS 2.0.3 | free license from its author |
| TimGM6mb | GPL-2 (included as an unmodified, separate SoundFont file) |

Screenshots use demo data and an original étude.
