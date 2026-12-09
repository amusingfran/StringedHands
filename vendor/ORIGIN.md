# Origen de `vendor/`

| Crate | Proyecto | Ruta original | Fecha | Cambios |
|---|---|---|---|---|
| metronome-core | Polymeter | `~/Documents/Polymeter/crates/metronome-core` | 2026-12-07 | Ninguno |
| metronome-engine | Polymeter | `~/Documents/Polymeter/crates/metronome-engine` | 2026-12-07 | Ninguno. `device.rs` y `probe.rs` se copian para que sus pruebas compilen, pero String Hub no los usa: la salida vive en `crates/audio-engine` |

`Cargo.lock` se copió de Polymeter para fijar las mismas versiones (cpal 0.16, rtrb 0.3, uniffi 0.29).
Las pruebas pasaron en origen (42) y aquí (42) el 2026-12-07. `metronome-ffi` no se copia: sus tipos (`ProgramSpec`, `LayerSpec`, `TransportSnapshot`) se reexportan desde `stringhub-ffi` en la Fase 1.

## Partes de `metronome-ffi` (Polymeter) en `crates/stringhub-ffi/src/metronome.rs` (2026-12-07, Fase 2)
Copiados de `~/Documents/Polymeter/crates/metronome-ffi/src/lib.rs`: los records y enums (`RatioSpec`, `AccentSpec`, `TempoSpec`, `LayerSpec`, `SectionSpec`, `ProgramSpec`, `LayerPhase`, `TransportSnapshot`, `Diagnostics`, `MetronomeError`), las conversiones a `metronome-core`, `validate_program`, `simple_program` y `MetronomeEngine::snapshot`. Cambios: `Diagnostics` deriva `Default`; `MetronomeEngine` ya no abre su propio stream: manda mensajes al hilo de audio compartido del Hub (`host.rs`), que mezcla el `Mixer` de Polymeter (sin cambios, en su propio búfer) con la canción. La regla de "tasa equivocada" (reabrir tras 20 ventanas fuera de tolerancia) no se trajo.
