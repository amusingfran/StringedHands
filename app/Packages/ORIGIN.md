# Origen de `app/Packages/`

| Paquete | Proyecto | Ruta original | Fecha | Cambios |
|---|---|---|---|---|
| AudioCore | Afinador | `~/Documents/Afinador/Packages/AudioCore` | 2026-12-07 | Fase 2: grabación. `AudioCapture` copia el canal elegido a un segundo anillo mientras graba y `drain()` lo escribe a un WAV mono float32 (`startRecording(to:)`, `stopRecording()`); `TunerEngine` expone `startRecording`, `stopRecording`, `isRecording`, `recordedSeconds`, `adoptCapture()` y `releaseCapture()` para compartir la captura con el afinador. El resto, sin cambios |
| ReaderCore | Reader (SciReader) | `~/Documents/Reader/Sources/{ReaderKit,ReaderPDF}` y `Tests/{ReaderKitTests,ReaderPDFTests}` | 2026-12-07 | `Package.swift` nuevo con productos `ReaderKit` y `ReaderPDF`. Quitado `IconTests.swift` (probaba el icono de la app Reader). `LocalizationTests.everyKeyUsedInSourcesExists` ya no busca en `Sources/ReaderApp` (no se copia) y su mínimo bajó de 100 a 15 claves |
| PolymeterUI | Polymeter | `~/Documents/Polymeter/app/Sources/PolymeterUI/{DisplayView,LayerBank,LiveLayers,SectionTape,TempoPanel,ViewState}.swift` y `Design/{Finish,Flat}.swift` | 2026-12-08 | Módulo de Stringed Hands. `RootView.swift` reescrito: `PolymeterModule` sin la cabecera POLYMETER, la guía PDF ni el icono, con un acabado `Finish.hub(dark:)` hecho con los tokens de DESIGN v2. Bucle de sincronía solo mientras suena. Textos traducidos al inglés. `Design/StageStyle.swift` copia el enum `StageStyle` de `MetronomeKit/Theme.swift`. `SettingsView.swift` no se copia |
| MetronomeKit | Polymeter | `~/Documents/Polymeter/app/Sources/MetronomeKit/{Model,MetronomeStore}.swift` | 2026-12-07 | Target `MetronomeKit` de `app/Package.swift` (Fase 2). `Exports.swift` nuevo: reexporta `StringHubKit` (donde viven los bindings) e importa SwiftUI (`Array.move`, que en Polymeter llegaba por `Theme.swift`). Único cambio en `MetronomeStore.swift`: guarda en `Application Support/Stringed Hands/metronome-project.json`, nunca en la carpeta de Polymeter. `Theme.swift` no se copia |

Las pruebas de contraste y snapshot del `DesignSystem` del Afinador están en `docs/reference/DesignSystem-tests/` como patrón para `StringHubDesign`; los temas no se copian.

Pruebas, 2026-12-07: AudioCore 56/56 en origen y aquí (tras la grabación: 55 con `--skip Performance`, todas verdes); Reader 194 en origen, ReaderCore 188 aquí (sin las 2 de icono ni las 4 de HelpGen, que no se copian). `mpmPerformance` mide tiempo de reloj y falla si corre en paralelo con los barridos de tono (2,28 s contra un límite de 2 s); `scripts/test.sh` la corre aparte.

2026-12-08 (inglés como idioma principal): AudioCore traduce nombres de afinaciones («Standard») y sus mensajes de error; MetronomeKit traduce nombres por defecto (Section, Layer, Untitled) y su mensaje de error. Sin otros cambios.

2026-12-08 (noche): MetronomeKit traduce `soundNames` al inglés («High click», «Low click», …). Sin otros cambios.
