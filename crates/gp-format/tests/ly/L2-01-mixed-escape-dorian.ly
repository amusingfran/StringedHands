\version "2.24.0"
% autor: agente
\header { title = "Mixed-escape matrix & speed bursts (E Dorian)" }

matrix = {
  \time 4/4 \key e \dorian \tempo 4 = 75
  \tuplet 6/4 { e16\5 fis\5 g\4 a\4 b\4 cis'\3 } \tuplet 6/4 { d'16\3 e'\3 fis'\2 g'\2 a'\1 b'\1 }
  \tuplet 6/4 { a'16\1 g'\2 fis'\2 e'\3 d'\3 cis'\3 } \tuplet 6/4 { b16\4 a\4 g\4 fis\5 e\5 d\5 } |
  e'8.\2-> d'16\3 \palmMute { e,8\6 e,\6 } \xNotesOn e,8\6 e,\6 \xNotesOff e,4\6 |
}

\score { \new StaffGroup << \new Staff { \matrix } \new TabStaff { \matrix } >> }
