# Cómo construir Stringed Hands

Requisitos: macOS 26 o posterior, Xcode 27 (o Command Line Tools con Swift 6), Rust estable vía rustup.

```bash
export PATH=/opt/homebrew/opt/rustup/bin:$HOME/.cargo/bin:$PATH
./scripts/test.sh          # todas las pruebas
cargo test --workspace     # solo Rust
(cd app/Packages/AudioCore && swift test)
(cd app/Packages/ReaderCore && swift test)
```

Desde la Fase 1: `./scripts/build-ffi.sh` genera la librería Rust y los bindings de Swift; `./scripts/make-app.sh` arma `dist.nosync/Stringed Hands.app` (el sufijo `.nosync` evita que iCloud Drive copie los builds) con firma ad-hoc; `./scripts/install.sh` lo copia a `/Applications`.

La librería Rust se enlaza como `.a` por ruta: con `-l` el linker prefiere el `.dylib` y la app queda atada a la carpeta de build.
