# Grabaciones reales (opcional)

Coloca aquí grabaciones reales de instrumentos para validar el detector con audio de verdad:

- Formato: WAV mono a 48 kHz.
- Nombre: `<instrumento>_<nota>.wav`, por ejemplo `guitar_E2.wav`, `bass_B0.wav`, `guitar_F#3.wav`.
- La nota del nombre (notación anglosajona, A4 = 440 Hz) es la frecuencia esperada.

El test `realRecordingFixtures` carga automáticamente los WAV que haya en esta carpeta
(con AVFoundation, solo en el target de pruebas), analiza una ventana 150 ms después del ataque
y verifica que no haya errores de octava (desviación menor a 50 cents respecto a la nota nominal).
Si la carpeta no contiene WAV, el test se omite sin fallar.
