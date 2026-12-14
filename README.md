# Stringed Hands

App nativa de macOS para practicar guitarra sin salir de una sola ventana:
- tablaturas Guitar Pro sincronizadas con audio o YouTube;
- metrónomo polirrítmico (Polymeter) y afinador;
- biblioteca de métodos en PDF y EPUB, de videos y de audio (los tracks de tus libros), con carpetas;
- rutinas guiadas por bloques y diario de práctica en Markdown;
- estadísticas y un entrenador de diapasón que se juega con tu guitarra conectada: seis juegos y un camino gradual que empieza con dos notas;
- acordes, escalas y modos con digitaciones para tu afinación, y un piano de referencia que suena.

Gratis, sin cuenta y sin suscripción. Tus datos son archivos de texto en tu propia carpeta.

![Stringed Hands](docs/media/ads/hero-16x9.png)

![Home](docs/screenshots/home.png)

## Requisitos
- macOS 26 o posterior, en Apple Silicon.
- Xcode 27 o las Command Line Tools con Swift 6.
- Rust estable instalado con [rustup](https://rustup.rs).

## Construir e instalar
```bash
./scripts/fetch-assets.sh   # fuentes y SoundFonts para desarrollo (no van en el repositorio)
./scripts/build-ffi.sh      # librería Rust y bindings de Swift
./scripts/test.sh           # todas las pruebas
./scripts/install.sh        # construye y copia «Stringed Hands.app» a /Applications
```
Más detalle en [docs/BUILD_INSTRUCTIONS.md](docs/BUILD_INSTRUCTIONS.md).

La app pesa unos 21 MB. Los sonidos de guitarra «Realistic» y «Light» (38 MB) no van dentro: se descargan solos la primera vez que la abres, se verifican con SHA-256 y quedan en `~/Library/Application Support/StringHub/SoundFonts`. Mientras tanto suena el sonido sintético. El estado y un botón para reintentar están en Settings › Audio.

## Instalar sin compilar (DMG)
`./scripts/make-dmg.sh` deja `dist.nosync/StringHub-<versión>.dmg` (unos 8 MB): la app, un acceso a Aplicaciones y una nota «Read me first». La app no está notarizada por Apple, así que la primera vez hay que abrirla desde Configuración del Sistema › Privacidad y seguridad › «Abrir de todos modos». Solo para Apple Silicon.

## Asistente (MCP)
`stringhub-mcp` es un servidor MCP local que va dentro de la app. Con él, Claude u otro asistente compatible puede leer tus rutinas, tu diario y tu biblioteca, ver tus estadísticas y escribir rutinas nuevas cuando se lo pides. Solo toca tu carpeta de datos y nunca borra ni reemplaza archivos. Settings › Assistant muestra la configuración lista para copiar.

## Paquetes de práctica
Un paquete es una carpeta con `Routines/` (y si hace falta `Tabs/`, `Playlists/`, `Notes/`, `Audio/`) y un `pack.md` opcional con `title`, `author` y `description`. Library › Import Practice Pack… lo copia en subcarpetas con su nombre, corrige los enlaces y avisa qué recursos (un libro, por ejemplo) tienes que poner tú. Nada de lo tuyo se reemplaza. Quien arma un paquete no debe incluir material con derechos de otros.

## Cómo cargar tus archivos
La app no trae música ni libros: cada quien usa los suyos. La primera vez que la abres, Home muestra una tarjeta para traerlos.

![Bienvenida](docs/screenshots/welcome.png)

- **Add files** (o el **+** junto a LIBRARY en la barra lateral): eliges tabs, métodos o carpetas enteras. La app los **copia** a tu carpeta de datos y no toca los originales.
- **Arrastrar y soltar:** arrastra archivos o carpetas a la ventana.
- **Formatos:** Guitar Pro (`.gp`, `.gpx`, `.gp5`, `.gp4`, `.gp3`) y ejercicios LilyPond (`.ly`) van a `Tabs/`; los PDF y EPUB van a `Methods/`; el audio (`.mp3`, `.m4a`, `.wav`, `.aiff`, `.flac`) va a `Audio/`. Una carpeta añadida conserva su nombre, así los tracks de un libro quedan juntos.
- **Carpetas:** en Tabs, Methods, Videos y Audio puedes crear carpetas (por ejemplo «Ejercicios» y «Canciones»), entrar en ellas, añadir archivos directamente ahí y arrastrar un archivo sobre una carpeta para moverlo; sus etiquetas se conservan.
- **Videos:** son enlaces de YouTube; se añaden desde la sección Videos.
- **Calibre:** si tienes una biblioteca de Calibre, enlázala en Settings › Library. La app solo la lee y puede filtrar los libros por etiqueta.
- **A mano:** también puedes copiar archivos con el Finder dentro de la carpeta de datos («Show folder in Finder»). La app los detecta al actualizar.

¿Quieres cambiar de carpeta? Settings › Library.

### Tocar con la grabación (tab + mp3)
En el reproductor de una tab, **Play along** te deja elegir la grabación (la canción o el track del libro). La grabación suena en lugar del sonido interno y la tab la sigue. Para sincronizarlas, pulsa **Tap to sync** y presiona **T** al inicio de cada compás mientras suena: la tab sigue el tempo real de la grabación aunque acelere o frene. Speed (sin cambiar el tono), Repeat y Section funcionan también sobre la grabación. La sincronización se guarda junto a la tab en `Canción.sync.md`.

## Capturas
| | |
|---|---|
| ![Tab](docs/screenshots/tab-player.png) | ![Statistics](docs/screenshots/statistics.png) |
| ![Chords](docs/screenshots/chords.png) | ![Modes](docs/screenshots/modes-dark.png) |
| ![Scales](docs/screenshots/scales.png) | ![Piano](docs/screenshots/piano-dark.png) |
| ![Tuner](docs/screenshots/tuner-dark.png) | ![Polymeter](docs/screenshots/polymeter-dark.png) |
| ![Fretboard trainer](docs/screenshots/fretboard.png) | |

Las capturas usan datos de demostración y un estudio original (*First light étude*).

Material para prensa y redes en [`docs/media`](docs/media): 20 capturas en claro y oscuro (`stills/`) y anuncios (`ads/`). Las ilustraciones se generaron con IA, sin marcas.

## Estructura
| Carpeta | Contenido |
|---|---|
| `crates/` | Núcleo en Rust: formato Guitar Pro, notación, audio, diario, biblioteca y puente FFI (UniFFI). |
| `app/` | Interfaz en SwiftUI/AppKit y los paquetes Swift (AudioCore, ReaderCore, MetronomeKit, PolymeterUI). |
| `vendor/` | Código copiado de proyectos propios anteriores; el origen de cada pieza está en `vendor/ORIGIN.md`. |
| `assets/` | Iconos Phosphor y licencias. Las fuentes y los SoundFonts se descargan con `fetch-assets.sh`. |
| `docs/` | Diseño (`docs/design/DESIGN-v3.md`), instrucciones de compilación y capturas. |

## Datos del usuario
La app guarda todo en archivos normales dentro de una carpeta que eliges (por defecto `~/Guitar/`): tabs, métodos, rutinas, diario y notas. El índice de búsqueda se puede reconstruir y vive en `~/Library/Application Support/StringHub/`. El material comprado (tabs, libros, audio) **no** forma parte del repositorio.

## Licencias de terceros
| Recurso | Licencia | Dónde |
|---|---|---|
| Iconos [Phosphor](https://github.com/phosphor-icons/core) | MIT | `assets/icons/Phosphor-LICENSE.txt` |
| Space Grotesk, Geist y Bravura (SMuFL) | SIL OFL 1.1 | se descargan con `fetch-assets.sh` |
| GeneralUser GS 2.0.3 | licencia libre del autor | la app lo descarga al primer arranque |
| TimGM6mb | GPL-2 | la app lo descarga al primer arranque |

## Licencia
El código de Stringed Hands se publica con licencia [MIT](LICENSE). Los recursos de terceros conservan sus propias licencias (tabla de arriba).
