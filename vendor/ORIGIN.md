# Origin of `vendor/`

| Crate | Project | Changes |
|---|---|---|
| metronome-core | Polymeter | None |
| metronome-engine | Polymeter | None. `device.rs` and `probe.rs` are kept so their tests compile, but Stringed Hands doesn't use them: audio output lives in `crates/audio-engine`. |

`Cargo.lock` started from Polymeter's to pin the same versions (cpal 0.16, rtrb 0.3, uniffi 0.29).

## Parts of `metronome-ffi` (Polymeter) in `crates/stringhub-ffi/src/metronome.rs`
Copied from Polymeter's `metronome-ffi`: the records and enums (`RatioSpec`, `AccentSpec`, `TempoSpec`, `LayerSpec`, `SectionSpec`, `ProgramSpec`, `LayerPhase`, `TransportSnapshot`, `Diagnostics`, `MetronomeError`), the conversions to `metronome-core`, `validate_program`, `simple_program` and `MetronomeEngine::snapshot`. Changes: `Diagnostics` derives `Default`; `MetronomeEngine` no longer opens its own stream but sends messages to the app's shared audio thread (`host.rs`), which mixes Polymeter's `Mixer` (unchanged, in its own buffer) with the song. The "wrong rate" rule (reopen after 20 windows out of tolerance) was not brought over.
