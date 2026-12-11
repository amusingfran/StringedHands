#!/usr/bin/env bash
# Download the open sound and font assets Stringed Hands uses, and verify them.
#   GeneralUser GS 2.0.3 (S. Christian Collins, free license, see GeneralUser-GS-LICENSE.txt): "Realista"
#   TimGM6mb (Tim Brechbill, GPL-2, copy shipped by the pretty_midi project): "Ligero"
#   Bravura (Steinberg, SIL OFL 1.1, see assets/fonts/Bravura-OFL.txt): SMuFL music glyphs
#   Space Grotesk and Geist (SIL OFL 1.1, Google Fonts repository): DESIGN v2 display and UI type
# The Phosphor icons (MIT, assets/icons/Phosphor-LICENSE.txt) are small and live in the repository.
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
D="$ROOT/assets/soundfonts"; mkdir -p "$D"; cd "$D"
get() { [ -f "$2" ] || curl -sSfL -o "$2" "$1"; echo "$3  $2" | shasum -a 256 -c -; }
get https://raw.githubusercontent.com/mrbumpy409/GeneralUser-GS/main/GeneralUser-GS.sf2 GeneralUser-GS.sf2 9575028c7a1f589f5770fccc8cff2734566af40cd26ed836944e9a5152688cfe
get https://raw.githubusercontent.com/craffel/pretty-midi/main/pretty_midi/TimGM6mb.sf2 TimGM6mb.sf2 82475b91a76de15cb28a104707d3247ba932e228bada3f47bba63c6b31aaf7a1

F="$ROOT/assets/fonts"; mkdir -p "$F"; cd "$F"
get https://raw.githubusercontent.com/steinbergmedia/bravura/master/redist/otf/Bravura.otf Bravura.otf cdf0f893ee1fdb64b7f6713d71ee0dcfc349c0ac01429a8e451b01a9e79f5f3b
get https://raw.githubusercontent.com/steinbergmedia/bravura/master/redist/OFL.txt Bravura-OFL.txt c24929be7028026a65ee8894da1e3c36d2a4ccce0548d9ba8ba64509f46319ee
get 'https://raw.githubusercontent.com/google/fonts/main/ofl/spacegrotesk/SpaceGrotesk%5Bwght%5D.ttf' SpaceGrotesk.ttf acad6de1fc93436f5c0f1f4137751ef04f1aea3063e7036535970ffcfbd79f72
get https://raw.githubusercontent.com/google/fonts/main/ofl/spacegrotesk/OFL.txt SpaceGrotesk-OFL.txt 564ce565c371c5e5bbf286006565a7c9aa55a9f56e7ca58d56e05d649dd61a72
get 'https://raw.githubusercontent.com/google/fonts/main/ofl/geist/Geist%5Bwght%5D.ttf' Geist.ttf 73894e0448cae90a92b6c2f8732b7bb9acb7b94c418bff559dad4a18e1de9659
get https://raw.githubusercontent.com/google/fonts/main/ofl/geist/OFL.txt Geist-OFL.txt 1781d2806a07d91c4edf4740b88449fab7d0eadad53f7c351b94cd4d4eb8c00f
