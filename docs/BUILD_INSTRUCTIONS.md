# Building Stringed Hands

You need macOS 26 or later on Apple Silicon, Xcode 27 (or the Command Line Tools with Swift 6) and stable Rust from [rustup](https://rustup.rs).

```bash
./scripts/fetch-assets.sh   # fonts and sounds for development (not in the repository)
./scripts/build-ffi.sh      # Rust core and Swift bindings (UniFFI)
./scripts/make-app.sh       # builds dist.nosync/Stringed Hands.app with an ad-hoc signature
./scripts/install.sh        # copies it to /Applications
./scripts/make-dmg.sh       # unsigned DMG with the app and an Applications shortcut
```

## Tests
```bash
./scripts/test.sh           # everything: Rust, the Swift packages and the app
cargo test --workspace      # Rust only
(cd app && swift test)      # the app only
```

## Layout
| Folder | Contents |
|---|---|
| `crates/` | Rust core: Guitar Pro format, notation, audio, journal, library, MCP server and the FFI bridge. |
| `app/` | SwiftUI and AppKit interface, with the AudioCore, ReaderCore, MetronomeKit and PolymeterUI packages. |
| `vendor/` | Code from earlier projects of the author; see `vendor/ORIGIN.md`. |
| `assets/` | Icons and licenses. Fonts and sounds are downloaded by `fetch-assets.sh`. |

The Rust library is linked as a `.a` by path: with `-l` the linker prefers the `.dylib` and the app would depend on the build folder. The `.nosync` suffix keeps iCloud Drive from copying build output.

## Offline release

The app includes both verified SoundFonts and ReaderCore's resource bundle. The original SoundFont files remain editable in Contents/Resources/SoundFonts. Their license notices are in Contents/Resources/Licenses.

After editing ReaderKit's Localizable.xcstrings, run `python3 scripts/reader-resources.py` to regenerate the English and Spanish tables for builds without Xcode.
