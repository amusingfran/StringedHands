\version "2.24.0"
% autor: agente
\header { title = "Prog étude in 7/8" composer = "Stringed Hands method" }

etude = {
  \set TabStaff.stringTunings = \stringTuning <b,, e, a, d g b e'>
  \time 2,2,3 7/8 \key b \phrygian \tempo 8 = 220
  \mark \default
  \palmMuteOn b,,8\7 b,,\7 \palmMuteOff c,8\7 b,,\7 \palmMuteOn b,,\7 b,,\7 \palmMuteOff d,\7 |
  b,,8\7 b,,\7 c,8\7( b,,\7) d,4.\7 |
  \time 5/8
  \mark \default
  <b,,\7 fis,\6 b,\5>8-> r8 <c,\7 g,\6 c\5>8-> r8 r8 |
  \time 9/8
  \tuplet 3/2 4 { b'8\2 a'\2 fis'\3 } \tuplet 3/2 4 { e'8\3 d'\4 b\4 } b'4.\2\^ cis''4\2 \bar "|."
}

\score { \new TabStaff \etude }
