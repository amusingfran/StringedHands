# Entrenador de diapasón · v2

Desde **Home → Tools → Fretboard trainer**, el alumno estudia una zona del instrumento, responde diez consignas y revisa las posiciones que conviene volver a tocar. Puede recorrer el mástil con el ratón o tocar un instrumento conectado. En la modalidad instrumental, *Hide the diagram during recall* permite practicar con la vista apartada del mástil.

## Preparar el instrumento

El mástil aparece al abrir el entrenador. Muestra las cuerdas reales de la afinación, con la primera arriba como en tablatura. La cejuela separa la cuerda al aire del primer traste. Las distancias entre trastes se acortan con la escala temperada, las cuerdas graves tienen mayor grosor y los marcadores señalan 3, 5, 7, 9 y la octava doble en 12. En paneles estrechos se puede recorrer el diapasón horizontalmente.

Los nombres de las notas y sus colores permiten estudiar la zona antes de iniciar el reloj. Una misma clase de altura conserva su color al cambiar de octava. Las etiquetas siguen la nomenclatura del afinador. El mástil usa tonos planos de madera, metal y marfil en apariencias clara y oscura. Mantener visibles las cuerdas fuera de la zona ayuda a situar físicamente la mano desde el primer nivel.

El selector cubre guitarras de 5, 6, 7 y 8 cuerdas y bajos de 4, 5 y 6. Usa el catálogo de AudioCore y las afinaciones personalizadas compatibles. La altura se deriva de la nota MIDI al aire más el número de traste. Un cambio de afinación cambia tanto el mapa de estudio como el conjunto de objetivos.

## Qué se aprende

| Ejercicio | Ejemplo en guitarra estándar | Aplicación al método |
| --- | --- | --- |
| **Note locations** | G2 en la cuerda 6 se toca en el traste 3. | Recuperar una posición desde el nombre de la nota, variar el orden y comprobar la respuesta después de tocar. |
| **Chord tones** | Una tercera mayor por encima de C3 en la cuerda 4 pide E3, traste 2. | Relacionar una fundamental con una tercera menor, tercera mayor o quinta justa. Es un paso monofónico hacia las inversiones de tríadas de METHOD. |

En *Chord tones* se elige primero una posición alcanzable. La consigna se construye retrocediendo 3, 4 o 7 semitonos desde esa nota para obtener la fundamental. La respuesta que se pide siempre cae en la zona activa. Para llevarlo a una lección de inversiones, encuentra esa tercera en un voicing de la misma zona y toca la tríada completa al terminar la ronda.

La decisión de presentar la solución tras el intento sigue el principio de recuperación activa. El alumno puede estudiar la corrección antes de pulsar *Next note*. Para trabajar retención, puede retomar en otro día las posiciones que Statistics identifica. La revisión general de aprendizaje informa este protocolo. Los tiempos y el umbral de promoción son parámetros del juego. [Revisión sobre espaciado y recuperación](https://www.nature.com/articles/s44159-022-00089-1)

## Zona, tiempo y puntuación

| Etapa | Posiciones elegibles | Plazo |
| --- | --- | --- |
| 1 | Naturales en la cuerda más grave, trastes 0–5 | 12 s |
| 2 hasta el número de cuerdas | Se añade una cuerda por etapa. Naturales, trastes 0–7 | 8 s |
| Chromatic recall | Todas las cuerdas, todas las notas, trastes 0–12 | 4 s |

La ronda baraja las posiciones elegibles y agota cada baraja antes de reponerla. El ejercicio guiado propone la primera etapa pendiente para esa afinación, entrada y ejercicio. Una ronda completa con al menos 8/10 acredita la etapa. *Difficulty* permite seleccionar directamente otra.

Un acierto recibe `100 + floor(900 × (1 − tiempo / plazo))` puntos. En el primer nivel, responder a los 3 s da 775 puntos y hacerlo a los 9 s da 325. Un error o una respuesta en el límite da cero. La tira de diez intentos conserva el número y un símbolo por resultado, para distinguir acierto, error y tiempo agotado. La barra de tiempo se interpola en Core Animation a partir del reloj monotónico. Con movimiento reducido avanza en pasos de un segundo. La corrección señala la solución en el mástil incluso si se ocultó durante la pregunta.

## Entrada de instrumento

Selecciona el dispositivo y canal en **Settings → Audio**. En el entrenador, elige *Instrument*, habilita la entrada y espera a que esté disponible. Silencia las cuerdas al empezar cada consigna y toca una nota. El afinador compartido usa el A4 configurado y amplía su rango de análisis para las cuerdas graves. Una altura estable durante 100 ms dentro de ±35 cents confirma la respuesta. El ratón comprueba la casilla exacta. La entrada monofónica comprueba altura y octava y deja la elección de cuerda física al músico cuando hay unísonos.

## Revisar y conservar el progreso

La revisión muestra precisión, tiempo medio de los aciertos, diferencia de puntos frente a la ronda comparable anterior y hasta tres posiciones que conviene repetir. Un 1/1 y un 3/8 se muestran con su denominador para que el alumno pueda interpretar la cantidad de evidencia. La prioridad es el número de fallos. En caso de empate se prioriza la menor cantidad de intentos. Los vencimientos también cuentan como fallos.

**Library → Statistics** permite elegir una ronda, ver el puntaje de hasta doce rondas comparables y revisar las posiciones que más fallaron hasta aquella fecha. La comparación exige igual afinación, etapa, entrada y ejercicio. Esto permite distinguir un cambio de dificultad de una mejora real dentro del mismo ejercicio.

Las rondas completas se guardan de manera atómica en `Journal/Fretboard/<UUID>.json` dentro de la carpeta de datos elegida. Se preservan las rutas, identificadores, afinaciones e intentos de v1. V2 añade los campos opcionales `exercise` en la ronda e `interval` en cada intento. Un JSON anterior se interpreta como *Note locations*. La promoción y las estadísticas se reconstruyen al leer el historial. Cerrar una ronda sin completar sus diez intentos la descarta.

[Capturas de preparación, juego y revisión](handoff/v3/) · [Verificación y protocolo con instrumento físico](briefs/INFORME-astra.md)
