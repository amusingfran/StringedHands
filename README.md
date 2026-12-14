<p align="center">
  <img src="docs/screenshots/app-icon.png" width="128" alt="Stringed Hands">
</p>

<h1 align="center">Stringed Hands</h1>

<p align="center">
  Tu práctica de guitarra en una sola ventana de macOS.<br>
  Gratis, sin cuenta y sin suscripción. Tus datos son tuyos.
</p>

<p align="center">
  <a href="https://github.com/sponsors/amusingfran">Apoya el proyecto en GitHub Sponsors</a>
</p>

![Home](docs/screenshots/home.png)

## Qué hace
- **Tablaturas Guitar Pro** (`.gp`, `.gpx`, `.gp5`, `.gp4`, `.gp3`) con multipista, mezclador, partitura y velocidad sin cambiar el tono. Puedes tocar sobre la grabación original o un video de YouTube y sincronizar la tab marcando los compases.
- **Rutinas y diario:** arma tu programa por bloques, practica con el reloj de sesión y lleva un diario en Markdown. Las estadísticas muestran rachas y minutos.
- **Entrenador de diapasón** que se juega con la guitarra conectada: encontrar y nombrar notas, todas las posiciones, intervalos, leer tab y leer partitura. Un camino gradual empieza con dos notas en la sexta cuerda y termina con las doce notas contra reloj.
- **Acordes, escalas y modos** con digitaciones para tu afinación, y un piano de referencia.
- **Afinador** y **metrónomo polirrítmico** (Polymeter).
- **Biblioteca** de métodos en PDF y EPUB, audio (los tracks de tus libros) y videos, con carpetas y etiquetas. Se puede conectar a una biblioteca de Calibre, solo para leerla.
- **Paquetes de práctica:** importa el programa que te comparta un profesor sin perder nada de lo tuyo.
- **Asistente (MCP):** Claude u otro asistente compatible puede leer tus rutinas y estadísticas y proponerte rutinas nuevas. Nunca borra ni reemplaza tus archivos.

## Capturas
| | |
|---|---|
| ![Tab](docs/screenshots/tab-player.png) | ![Fretboard trainer](docs/screenshots/fretboard.png) |
| ![Chords](docs/screenshots/chords.png) | ![Modes](docs/screenshots/modes-dark.png) |
| ![Scales](docs/screenshots/scales.png) | ![Piano](docs/screenshots/piano-dark.png) |
| ![Tuner](docs/screenshots/tuner-dark.png) | ![Polymeter](docs/screenshots/polymeter-dark.png) |
| ![Statistics](docs/screenshots/statistics.png) | |

## Instalar
Necesitas macOS 26 o posterior en una Mac con Apple Silicon.

La app no está notarizada por Apple. La primera vez que la abras, macOS dirá que no puede verificarla: ve a **Configuración del Sistema › Privacidad y seguridad** y pulsa **Abrir de todos modos**. Solo hace falta una vez.

Los sonidos de guitarra (38 MB) se descargan solos la primera vez que abres la app. Mientras tanto suena un sonido sintético.

## Primeros pasos
La app no trae música ni libros: usas los tuyos.

![Bienvenida](docs/screenshots/welcome.png)

- **Add files** o arrastra archivos y carpetas a la ventana. La app los **copia** a tu carpeta de datos y no toca los originales.
- Las tabs y los ejercicios LilyPond van a `Tabs/`, los PDF y EPUB a `Methods/` y el audio (`.mp3`, `.m4a`, `.wav`, `.aiff`, `.flac`) a `Audio/`.
- Los videos son enlaces de YouTube y se añaden desde la sección Videos.
- Para conectar el entrenador y el afinador a tu guitarra, elige la interfaz de audio en **Settings › Audio**.

## Tus datos
Todo se guarda en archivos normales dentro de una carpeta que eliges (por defecto `~/Guitar/`): tabs, métodos, rutinas, diario y notas. Puedes abrirlos, moverlos o respaldarlos como cualquier archivo. Sin cuenta, sin nube y sin telemetría.

## Compilar desde el código
Requisitos: Xcode 27 (o las Command Line Tools con Swift 6) y Rust estable con [rustup](https://rustup.rs).
```bash
./scripts/fetch-assets.sh   # fuentes y sonidos para desarrollo
./scripts/build-ffi.sh      # núcleo en Rust y bindings de Swift
./scripts/install.sh        # construye e instala «Stringed Hands.app» en /Applications
```
`./scripts/test.sh` corre todas las pruebas y `./scripts/make-dmg.sh` arma el DMG. Más detalle en [docs/BUILD_INSTRUCTIONS.md](docs/BUILD_INSTRUCTIONS.md).

## Apoya el proyecto
Stringed Hands es gratis y lo seguirá siendo. Si te sirve, puedes apoyarlo en [GitHub Sponsors](https://github.com/sponsors/amusingfran). El primer objetivo es pagar la cuenta de desarrollador de Apple para firmar la app, y que se abra sin pasar por «Abrir de todos modos».

## Licencia
Stringed Hands se publica con licencia [MIT](LICENSE). Los recursos de terceros conservan las suyas:

| Recurso | Licencia |
|---|---|
| Iconos [Phosphor](https://github.com/phosphor-icons/core) | MIT |
| Space Grotesk, Geist y Bravura (SMuFL) | SIL OFL 1.1 |
| GeneralUser GS 2.0.3 | licencia libre del autor |
| TimGM6mb | GPL-2 (se descarga aparte, no va dentro de la app) |

Las capturas usan datos de demostración y un estudio original.
