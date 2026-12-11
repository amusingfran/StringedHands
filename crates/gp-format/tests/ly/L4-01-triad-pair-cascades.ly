\version "2.24.0"
% autor: agente
\header { title = "Triad pair cascades" composer = "Stringed Hands method" }

cascades = {
  \time 4/4 \key d \major \tempo 4 = 90
  \tuplet 3/2 { d'8\3 fis'\2 a'\1 } \tuplet 3/2 { e'8\3 g'\2 b'\1 } \tuplet 3/2 { fis'8\2 a'\1 d''\1 } \tuplet 3/2 { g'8\2 b'\1 e''\1 } |
  a'4\1\glissando b'4\1 d''4\1\^ e''4\1 |
  \repeat volta 2 { <d'\3 fis'\2 a'\1>2 <e'\3 g'\2 b'\1>2 }
  \alternative { { <fis'\3 a'\2 d''\1>1 } { <g'\3 b'\2 e''\1>1 } }
  e''1\1\prall \bar "|."
}

\score { << \new Staff { \cascades } \new TabStaff { \cascades } >> }
