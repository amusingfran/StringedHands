# Real recordings (optional)

Put real instrument recordings here to check the detector against real audio:

- Format: mono WAV at 48 kHz.
- Name: `<instrument>_<note>.wav`, for example `guitar_E2.wav`, `bass_B0.wav`, `guitar_F#3.wav`.
- The note in the name (English names, A4 = 440 Hz) is the expected pitch.

The `realRecordingFixtures` test loads any WAV files in this folder (with AVFoundation, test target only), analyses a window 150 ms after the attack and checks there are no octave errors (under 50 cents from the named note). With no WAV files here, the test is skipped without failing.
