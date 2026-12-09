\version "2.24.0"
% autor: agente
\header { title = "Session pocket (funk 16ths)" }

pocket = {
  \time 4/4 \key e \dorian \tempo 4 = 96
  \xNotesOn <e\4 b\3 d'\2>16 \xNotesOff <e\4 b\3 d'\2> \xNotesOn q q \xNotesOff
  <e\4 a\3 cis'\2>8 r16 q16 \xNotesOn q8 q \xNotesOff q4 |
  \grace { fis16\4 } g4\4 \grace a16\4 b4\4~ b8\4 a\4 g4\4 |
  R1*2 |
}

\score { \new TabStaff \with { stringTunings = #guitar-tuning } \pocket }
