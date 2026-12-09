# Sistema de diseño: String Hub · v3 «Estudio Cromático» (macOS 26)

Especificación visual, cromática, espacial y de componentes para **String Hub v3**, creada en respuesta directa a la revisión del usuario sobre la v2. Reemplaza el minimalismo monocromo y de columna estrecha por una interfaz **rica en color semántico, densa, armónica y nativa de macOS 26 Liquid Glass**, manteniendo intactos los invariantes técnicos del proyecto (`0,0 %` de CPU en reposo, animaciones continuas a `120 Hz` exclusivas en `Core Animation` y contraste mínimo **WCAG AA** verificado por pruebas).

El documento está redactado en español; todos los textos visibles de interfaz se especifican en **inglés en *sentence case*** (`Start practice`, `Today`, `Guided routine`).

---

## 1. Dirección visual v3: Color, densidad y armonía

La versión v2 pecaba de vacío espacial, botones negros funerarios, iconos grises sin identidad y conceptos confusos (`Free practice`, lista desplegada de `Techniques` en la barra lateral y cronómetro aislado en el centro de la barra superior). La dirección **v3 «Estudio Cromático»** establece seis decisiones fundacionales:

1. **Identidad cromática por dominio**: Cada sección y herramienta posee un color propio calibrado para modo claro y modo oscuro (Cobalto para `Today`, Coral para `Routines`, Ámbar cobre para `Tabs`, Esmeralda para `Methods`, Rubí para `Videos`, Amatista para `Statistics` y Cian petróleo para `Tools` y telemetría). Los iconos se dibujan en variante **rellena (`-fill`) coloreada** o dentro de pastillas duotono translúcidas, y **la fila seleccionada del menú resalta siempre con un lavado translúcido de su propio color**, nunca con gris neutro.
2. **Barra lateral flotante nativa de macOS 26**: Construida sobre `List` con `.listStyle(.sidebar)` dentro de `NavigationSplitView` para que el sistema dibuje el panel flotante redondeado de cristal con los semáforos integrados (siguiendo la referencia `docs/reference/sidebar-example-clips.png`): elemento principal **`Today`** arriba con fondo de color translúcido, contador a la derecha y línea divisoria inferior; grupos plegables en versalitas (`LIBRARY`, `TOOLS`, `ROUTINES`) con `⌄` y botón `+`; tarjeta de rutina activa mejorada al pie; y botón circular de `Settings` (`⚙️`) abajo a la izquierda.
3. **Aprovechamiento completo del ancho con retícula Bento armónica**: `Home` (`TodayView`) abandona la hoja estrecha de una sola columna (`860 pt`) y emplea una retícula adaptable de estudio (`hasta 1360 pt`) que presenta simultáneamente: banda de 4 indicadores de progreso con color, rutina del día con todos sus bloques numerados visibles en línea, tarjeta de continuación rápida y cuadrícula `2 × 2` de herramientas, estudio de polirritmos, recordatorios interactivos, actividad reciente y estantes de biblioteca.
4. **Eliminación total del concepto «Free practice»**: Desaparece toda mención visible a `Free practice` en `Home`, barra superior, cuaderno y `Settings`. Practicar sin rutina funciona de forma natural: basta reproducir cualquier recurso o pulsar el botón **`Start practice`**, y `SessionStore` registra los minutos activos en segundo plano sin exponer jerga interna.
5. **Cronómetro unido al grupo derecho de herramientas**: Se elimina el ítem `.principal` centrado de `SessionToolbar`. El control `Start practice` / reloj activo (`09:59 left`, pausa, siguiente bloque y menú de sesión) se integra a la derecha junto a `Metronome`, `Tuner`, `Recorder`, `Focus` y `Notebook`, dejando despejado el eje central de la barra unificada de macOS 26.
6. **Eliminación del panel `Techniques` en la barra lateral**: Se retira la lista larga de encabezados de `Techniques.md` de la barra lateral. El `Technique map` permanece accesible como destino propio dentro de `Library` y en la retícula de `Home`.

---

## 2. Paleta de colores y resaltados (claro y oscuro)

Todos los tokens existentes de `StringHubDesign` se conservan por compatibilidad con módulos paralelos (`Fretboard`), actualizando los valores base hacia superficies más armónicas y añadiendo los pares semánticos de color + lavado translúcido por sección. Todo color de texto e icono principal cumple contraste **WCAG AA (`>= 4.5:1`)** sobre `surfaceCanvas` y `surfacePanel`.

### 2.1 Superficies, bordes y acción primaria

| Token (`Tokens.*`) | Modo claro | Modo oscuro | Uso principal |
|---|---|---|---|
| `surfaceCanvas` | `#F5F6FA` | `#101217` | Lienzo base de `Home`, páginas de biblioteca, partitura y lectores |
| `surfacePanel` | `#EAECEF` | `#161921` | Cabeceras secundarias, barra de transporte, columna `Notebook` |
| `surfaceSubtle` | `#DFE3EC` | `#1E232E` | Pistas de controles segmentados, hover neutro y fondos de entrada |
| `surfaceFloating` | `#FFFFFF` | `#191D26` | Tarjetas de la retícula Bento, mosaicos, `⌘K`, popovers y `BlockCard` |
| `scrimBackdrop` | `rgba(14, 18, 28, 0.20)` | `rgba(4, 6, 10, 0.48)` | Velo plano tras `⌘K` y modales (sin blur continuo en GPU) |
| `borderHairline` | `rgba(18, 22, 33, 0.09)` | `rgba(255, 255, 255, 0.08)` | Contorno de `1 pt` en tarjetas Bento, divisores y tablas |
| `borderStrong` | `rgba(18, 22, 33, 0.24)` | `rgba(255, 255, 255, 0.19)` | Casillas `HubCheckbox`, *keycaps*, interruptores `M`/`S` y bordes activos |
| `borderFloating` | `rgba(18, 22, 33, 0.13)` | `rgba(255, 255, 255, 0.14)` | Anillo exterior de paneles flotantes (`⌘K`, tarjeta de bloque) |
| `inkPrimary` | `#12151E` (`17.1:1`) | `#EFF2F8` (`16.7:1`) | Texto primario, títulos, cifras focales y números de traste |
| `inkMuted` | `#4E5565` (`5.90:1` s/ subtle) | `#969FB0` (`6.05:1` s/ subtle) | Subtítulos, metadatos, cabeceras en versalitas y contadores |
| `ctaFill` | `#2452D6` (`6.28:1` c/ blanco) | `#5E8BFF` (`6.65:1` c/ tinta oscura) | Botón primario lleno (`Start routine`, `Next block`, `Open file`) |
| `ctaInk` | `#FFFFFF` | `#071024` | Texto, icono y *keycap* sobre `ctaFill` |

### 2.2 Colores cromáticos por sección y lavados translúcidos de selección

Cada sección dispone de un token de tinta viva (`hue*`) para iconos rellenos, contadores activos, rieles e insignias, y un token de lavado translúcido (`wash*`, `14 %` de opacidad en claro y `20 %` en oscuro) para **resaltar el elemento seleccionado del menú lateral, tarjetas destacadas y etiquetas**:

| Dominio / Sección | Token de color (`hue*`) | Claro (`>= 4.9:1`) | Oscuro (`>= 6.5:1`) | Lavado de selección (`wash*`) | Icono Phosphor (`-fill`) |
|---|---|---|---|---|---|
| **Today (Home)** | `hueToday` | `#2452D6` (Cobalto) | `#6895FF` | `alpha 0.14 / 0.22` | `calendar-blank-fill` |
| **Routines y Sesión** | `hueRoutines` | `#B63220` (Coral) | `#FF7661` | `alpha 0.14 / 0.20` | `list-numbers-fill` |
| **Tabs y LilyPond** | `hueTabs` | `#9E4B06` (Ámbar cobre) | `#F6A73A` | `alpha 0.14 / 0.20` | `guitar-fill` |
| **Methods (PDF/EPUB)** | `hueMethods` | `#0F6E40` (Esmeralda) | `#3ED389` | `alpha 0.14 / 0.20` | `books-fill` / `book-open-fill` |
| **Videos y Segmentos** | `hueVideos` | `#B52150` (Rubí) | `#FF6C99` | `alpha 0.14 / 0.20` | `video-fill` |
| **Statistics y Mapa** | `hueStats` | `#6735C4` (Amatista) | `#A88BFA` | `alpha 0.14 / 0.20` | `chart-bar-fill` / `graph-fill` |
| **Tools y Telemetría** | `hueTools` (`accentSignal`) | `#07687A` (Cian petróleo) | `#30C7E0` | `alpha 0.13 / 0.19` | `metronome-fill` / `tuning-fork-fill` |

### 2.3 Estados semánticos y notación

* `statusOK`: `#0E7A3E` (claro) / `#3CCB7F` (oscuro) para afinación centrada (`±2 ct`), racha activa y bloques completados.
* `statusWarn`: `#B54708` (claro) / `#F5A524` (oscuro) para pista en `Solo`, bucle `A/B` y pausa por inactividad.
* `statusDanger`: `#C92A2A` (claro) / `#FF6B63` (oscuro) para grabación activa (`Recorder`), `CLIP` y alertas de error.
* `notationLine`: `#68707E` (claro) / `#5A6372` (oscuro) multiplicado por la preferencia `Line opacity`; cursor híbrido `CALayer` en `accentSignal` + `accentWash`.

---

## 3. Tipografía y jerarquía

Se conservan las dos familias variables locales registradas por proceso (`HubFonts.register()`, `< 310 KB` totales, licencia SIL OFL 1.1, cero red) más `Bravura` para SMuFL, ajustando pesos, versalitas de grupo y densidad para eliminar la sensación de texto suelto:

1. **`Space Grotesk` (`Font.display` / `Font.hub` >= `18 pt`, OpenType `tnum`)**:
   * Títulos de página (`24 pt` Semibold, tracking `-0.03em`).
   * Métricas de las tarjetas de progreso (`22 pt` Semibold `tnum`).
   * Encabezados de tarjeta Bento (`18 pt` Semibold) y lectura central de `Tuner` (`96 pt`) y `Polymeter` (`numeral` unificado con `Space Grotesk` en lugar de `SF Rounded` suelto).
2. **`Geist` (`Font.ui` / `Font.hub` < `18 pt`, OpenType `tnum`)**:
   * Filas de la barra lateral flotante (`15 pt` Regular en reposo, Semibold al seleccionarse, como en la referencia de macOS 26).
   * Cuerpo denso de tarjetas, filas de rutina, listas de biblioteca y `⌘K` (`14 pt` a `15 pt`).
   * Metadatos, contadores laterales, pastillas de tiempo/BPM y controles (`13 pt` Medium `tnum`).
   * **Títulos de grupo en barra lateral** (`LIBRARY`, `TOOLS`, `ROUTINES`): `11.5 pt` Semibold en mayúsculas con tracking `+0.07em` en `inkMuted`, reservado exclusivamente a cabeceras plegables de sección en la barra lateral flotante (siguiendo la referencia visual del usuario).

---

## 4. Retícula, espaciados y arquitectura de ventana

### 4.1 Barra lateral flotante (`LibraryColumn`, `230 a 310 pt`, ideal `252 pt`)

Construida íntegramente sobre `List` con `.listStyle(.sidebar)` y `.scrollContentBackground(.visible)` para activar el contenedor flotante redondeado de macOS 26:

1. **Elemento principal `Today` arriba**: Fila destacada (`36 pt` de alto, radio `9 pt`), icono relleno `calendar-blank-fill` en `hueToday`, título `Today` en `15 pt` Semibold y contador tabular a la derecha (minutos practicados hoy si `> 0`, o número de bloques de la rutina del día). Cuando `Today` está activo, toda la fila se tiñe con `washToday`; en reposo conserva un tinte sutil (`hueToday` al `6 %`) que lo ancla como cabecera, seguido de un divisor horizontal fino.
2. **Conmutador contextual discreto cuando hay recurso abierto**: Si el usuario tiene abierta una tablatura o un método PDF/EPUB (o activa `leftResource`), aparece una sección plegable superior **`OPEN RESOURCE`** (o conmutador compacto `Library · Inspector` integrado en la cabecera de lista) que expone las pistas (`Tracks` con `M`/`S`) o el índice y ejercicios del libro sin abandonar la `List` flotante.
3. **Grupo plegable `LIBRARY` (`⌄` + botón `+` para abrir archivo)**:
   * `Routines` (icono `list-numbers-fill` en `hueRoutines` + contador)
   * `Tabs` (icono `guitar-fill` en `hueTabs` + contador)
   * `Methods` (icono `books-fill` en `hueMethods` + contador)
   * `Videos` (icono `video-fill` en `hueVideos` + contador)
   * `Technique map` (icono `graph-fill` en `hueTools`)
   * `Statistics` (icono `chart-bar-fill` en `hueStats`)
4. **Grupo plegable `TOOLS` (`⌄`)**:
   * `Polymeter` (`metronome-fill` en `hueTools` + BPM activo)
   * `Fretboard trainer` (`squares-four-fill` en `hueStats`)
   * `Tuner` (`tuning-fork-fill` en `hueMethods`)
5. **Grupo plegable `ROUTINES` (`⌄` + botón `+` para nueva rutina rápida)**: Acceso directo de un clic a las rutinas guardadas (`Daily technique`, etc.) con su duración total.
6. **Pie fijo de barra lateral (`.safeAreaInset(edge: .bottom)`)**:
   * **Panel `RoutineMini` mejorado** (visible mientras corre una rutina guiada): Tarjeta tintada con `washRoutines`, riel izquierdo de `3.5 pt` en `hueRoutines`, barra de progreso lineal integrada, botón directo de pausa/continuar y los dos bloques siguientes numerados.
   * **Barra inferior de utilidades**: A la izquierda, **botón circular de `32 × 32 pt`** (`surfaceSubtle` con borde `borderHairline`) con el engranaje relleno `gear-six-fill` (`SettingsLink` nativo para `⌘,`); a la derecha, botones compactos de búsqueda (`⌘K`) y reescaneo (`Rescan`).

### 4.2 Barra superior unificada (`SessionToolbar`) sin reloj central

* **Izquierda (`.navigation`)**: Indicador cromático del recurso o bloque activo (`Warm-up · 1 of 5` acompañado de `Next: Spider exercise`, o el título de la sección actual). Sin menciones a `Free practice` (si corre el cronómetro sin rutina y sin archivo abierto, dice `Practice session`).
* **Centro**: Vacío (sin `.principal`), respetando la limpieza del cristal nativo de macOS 26.
* **Derecha (`.primaryAction`)**:
  1. **Grupo de sesión y cronómetro**: Sin sesión activa, botón con icono relleno en `hueRoutines` **`▶ Start practice`**. Con sesión activa, reloj tabular (`09:59 left` o `14:20 active` / `paused`), botón `Pause / Resume`, botón `Next block` (en rutina) y menú `Session` (`New quick routine…`, `End session`).
  2. **Separador fijo (`ToolbarSpacer`) + Grupo de herramientas**: `Metronome` (pulso `CALayer` + icono coloreado `hueTools` + BPM), `Tuner` (diapasón en `hueMethods`), `Recorder` (círculo en `statusDanger` + tiempo activo).
  3. **Separador fijo + Grupo de espacio**: `Focus mode` (icono en `hueStats`) y `Notebook` (`⌥⌘S`, icono en `hueToday` con insignia si hay recordatorios).

### 4.3 Retícula densa de `Home` (`TodayView`)

Contenedor fluido (`maxWidth: 1320 pt`, padding exterior `24 pt`, separación de rejilla `14 pt`) estructurado en cuatro bandas armónicas sin huecos muertos:

```
+-----------------------------------------------------------------------------------+
| December 8, 2026                                    [Search ⌘K]  [▶ Start practice]|
+-------------------+-------------------+-------------------+-----------------------+
| [Cal] 20 min      | [Bar] 1 h 5 min   | [Chk] 2 days      | [Lib] 4 items         |
| Practiced today   | This week         | Active streak     | 1 tab · 1 book · 1 vid|
+-------------------+-------------------+-------------------+-----------------------+
| COLUMNA PRINCIPAL (flex 1.35)                | COLUMNA LATERAL (flex 1.0)         |
| +------------------------------------------+ | +--------------------------------+ |
| | TODAY'S ROUTINE · Daily technique [Start]| | | CONTINUE & STUDIO TOOLS        | |
| | 1  Warm-up, chromatic      80 bpm  10m   | | | [Continue: Speed Mechanics →]  | |
| | 2  Spider exercise · p.2  100 bpm  15m   | | | [Polymeter]   [Fretboard]      | |
| | 3  Verse riff · bars 5-8   90 bpm  20m   | | | [Tuner]       [Recorder]       | |
| | 4  Sweep segment                   10m   | | +--------------------------------+ |
| | 5  Improvisation                   15m   | | +--------------------------------+ |
| +------------------------------------------+ | | REMINDERS & RECENT ACTIVITY    | |
| +------------------------------------------+ | | [ ] Verse riff: palm mute even | |
| | POLYRHYTHM STUDIO               100 bpm  | | | + Add quick reminder...        | |
| | [3:2] [4:3] [3:4] [5:4] [5:3] [7:4] [Go] | | | • 09:30 Warm-up · 20m · 84 bpm | |
| +------------------------------------------+ | +--------------------------------+ |
+----------------------------------------------+------------------------------------+
| LIBRARY SHELVES: [Tabs]  [Methods]  [Videos]  [Routines]  [Technique map]  [Stats]|
+-----------------------------------------------------------------------------------+
```

---

## 5. Componentes, estados e iconografía

### 5.1 Iconografía Phosphor coloreada (`HubIcon` y `HubBadgeIcon`)

* `HubIcon(name, size:, filled:)` soporta ahora `filled: Bool` (por defecto `false` para no alterar llamadas existentes). Cuando `filled == true`, resuelve automáticamente `<icono>-fill.svg` del paquete local `assets/icons/` (`76` pares outline + fill MIT ya incluidos, `0 B` de descarga nueva).
* `HubBadgeIcon(symbol, hue:, size:)`: Cuadrado redondeado (`size × size`, radio `size * 0.26`) con relleno `hue.opacity(0.14)` en claro (`0.20` en oscuro), borde sutil `hue.opacity(0.24)` e icono relleno centrado en color `hue`. Usado en cabeceras de tarjeta, métricas de `Home`, estantes, `Statistics` y `Tuner`.

### 5.2 Tarjetas Bento (`HubCard`) y botones

* **`HubCard`**: Superficie `surfaceFloating`, radio `Radius.lg` (`12 pt`), contorno `1 pt` `borderHairline` y, opcionalmente, franja o destello superior sutil del color de la sección. Agrupa información densa con filas internas separadas por `Hairline()`, evitando anidar tarjetas pesadas con sombra dentro de otras tarjetas.
* **`PrimaryButton`**: Relleno `ctaFill` (Cobalto vivo), texto `ctaInk`, altura `34 pt` (`30 pt` en variante compacta de cabecera), radio `Radius.sm` (`7 pt`), micro-tecla opcional `⌘↩` y respuesta física `MonolithPress` (`scale 0.98` en `60 ms`).
* **`TintedPillButton`**: Botón secundario armónico con lavado translúcido (`hue.opacity(0.14)`), icono relleno en `hue` y texto en `inkPrimary` o `hue`, empleado para `Start practice`, ratios de `Polyrhythm` (`3:2`…`7:4`) y acciones rápidas de cabecera.

### 5.3 Coherencia en resto de pantallas y módulos

* **`BrowsePage` (`Tabs`, `Routines`, `Videos`) y `MethodShelf`**: Cabecera ancha con `HubBadgeIcon` del color de la sección, contador total, campo de filtro rápido en línea y acciones (`Open file`, `New routine`, `Add YouTube link`). En `MethodShelf`, portadas `3:4` con radio `8 pt`, sombra suave, etiqueta de formato (`PDF`, `EPUB`, `AZW3`) y progreso de lectura.
* **Lector de tabs (`HeaderStrip` y `TransportBar`)**: Icono relleno Ámbar en cabecera, pastillas de afinación y BPM, botón `Play / Pause` destacado en `ctaFill` al reproducir, bucle `A / B` tintado en Ámbar (`statusWarn`) y clic de canción iluminado en `hueTools`.
* **`SearchPanel` (`⌘K`)**: Cada resultado luce el icono relleno del color de su tipo (`Tab` Ámbar, `Method` Esmeralda, `Video` Rubí, `Routine` Coral, `Journal` Cobalto), y la fila activa se ilumina con el lavado translúcido de ese mismo tipo.
* **`StatisticsView`**: Deja de ser un marcador vacío: muestra las 4 tarjetas de resumen cromático, un gráfico de barras de los últimos 14 días leído directamente de `Journal/`, las piezas recientes con su mejor BPM y el contenedor estilizado de `FretboardStatistics`.
* **`PolymeterUI` y `TunerModule`**: `PolymeterUI` unifica su tipografía (`Face.numeral`, `Face.name`, `Face.silk`) con `Space Grotesk` y `Geist` conservando su pantalla oscura hundida y sus lámparas multicapa, mientras `TunerModule` y `ToolPanels` adoptan bordes redondeados (`Radius.sm`), medidores enmarcados en `HubCard` y clavijas con resaltado cromático Esmeralda/Cian.
