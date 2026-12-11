\version "2.24.0"
% autor: agente
\header {
  title = "Isometric anchor"
  subtitle = "Level 1 · fretting-hand independence"
  composer = "Stringed Hands method"
}

ejUno = {
  \time 4/4
  \key e \minor
  \tempo 4 = 70
  \mark \markup { "A" }
  e8\5 g\4 fis\5 a\4 g\5 b\4 a\5 c'\4 |
  b8\4 d'\3 c'\4 e'\3 d'\3 fis'\2 e'\3 g'\2 |
  \repeat volta 2 {
    g'16\2( fis'\2) e'8\3 d'16\3( c'\3) b8\4 a4\4 g\5 |
  }
  <e\5 b\4 e'\3>1 \bar "|."
}

\score {
  \new StaffGroup <<
    \new Staff { \clef "treble_8" \ejUno }
    \new TabStaff { \ejUno }
  >>
  \layout { }
}
