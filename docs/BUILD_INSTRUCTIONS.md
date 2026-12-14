# Cómo construir Stringed Hands

Requisitos: macOS 26 o posterior en Apple Silicon, Xcode 27 (o las Command Line Tools con Swift 6) y Rust estable con [rustup](https://rustup.rs).

```bash
./scripts/fetch-assets.sh   # fuentes y sonidos para desarrollo (no van en el repositorio)
./scripts/build-ffi.sh      # núcleo en Rust y bindings de Swift (UniFFI)
./scripts/make-app.sh       # arma dist.nosync/Stringed Hands.app con firma ad-hoc
./scripts/install.sh        # la copia a /Applications
./scripts/make-dmg.sh       # DMG sin firmar con la app y un acceso a Aplicaciones
```

## Pruebas
```bash
./scripts/test.sh           # todas: Rust, paquetes de Swift y la app
cargo test --workspace      # solo Rust
(cd app && swift test)      # solo la app
```

## Estructura
| Carpeta | Contenido |
|---|---|
| `crates/` | Núcleo en Rust: formato Guitar Pro, notación, audio, diario, biblioteca, servidor MCP y puente FFI. |
| `app/` | Interfaz en SwiftUI y AppKit, con los paquetes AudioCore, ReaderCore, MetronomeKit y PolymeterUI. |
| `vendor/` | Código de proyectos propios anteriores; el origen está en `vendor/ORIGIN.md`. |
| `assets/` | Iconos y licencias. Las fuentes y los sonidos se descargan con `fetch-assets.sh`. |

La librería Rust se enlaza como `.a` por ruta: con `-l` el linker prefiere el `.dylib` y la app queda atada a la carpeta de build. El sufijo `.nosync` evita que iCloud Drive copie los builds.
