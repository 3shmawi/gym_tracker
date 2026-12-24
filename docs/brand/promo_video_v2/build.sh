#!/usr/bin/env bash
# The 16 s intro, two versions. build.sh → build/Azm_Intro_{A,B}.mp4 · build.sh sound · build.sh still a 1,3.7,10.5
# Needs node + playwright (Chromium), python3 + numpy + scipy + pillow, ffmpeg.
set -euo pipefail
cd "$(dirname "$0")"
ROOT="$(git rev-parse --show-toplevel)"
mkdir -p build/img build/fonts "build/${STILLS:-stills}"
cp ./*.js ./*.css build/
if [ "${1:-}" = web ]; then   # real dashboard and Desk screens → build/img/web (needs `npm ci` in dashboard/)
  mkdir -p build/web build/img/web; cp web_shots.* build/web/; python3 props.py; echo "{\"type\":\"module\"}" > build/web/package.json
  ln -sfn "$ROOT/dashboard/node_modules" build/web/node_modules
  [ $# -gt 1 ] || : > build/img/web/rects.jsonl
  cfg="$PWD/build/web/web_shots.config.ts"; cd "$ROOT/dashboard"   # the fixtures read files from here
  node node_modules/@playwright/test/cli.js test -c "$cfg" "${@:2}"; exit
fi
cp "$ROOT"/website/assets/fonts/*.woff2 build/fonts/
python3 - "$ROOT" <<'PY'
import re, sys
from PIL import Image
root = sys.argv[1]
Image.open(f'{root}/assets/branding/icon_foreground.png').crop(Image.open(f'{root}/assets/branding/icon_foreground.png').getbbox()).save('build/img/icon_foreground.png')
for n in ['flat_db_press', 'lat_pulldown_machine', 'incline_machine_press', 'close_grip_row', 'pec_deck', 'abs', 'db_shoulder_press', 'db_front_raise', 'alternating_db_curl', 'cable_kickback']:
    im = Image.open(f'{root}/assets/exercises/{n}.webp'); im.thumbnail((200, 200)); im.save(f'build/img/{n}.png')
Image.open(f'{root}/assets/exercises/flat_db_press.webp').save('build/img/flat_db_press_l.png')
Image.open(f'{root}/assets/branding/icon.png').resize((160, 160)).save('build/img/icon.png')
lv = Image.open(f'{root}/test/features/workout/presentation/widgets/goldens/level_card/phone_ar_dark.png')   # the three level figures, as the app draws them
for i, y in enumerate((258, 357, 462, 570)): lv.crop((int(308 * 2.841), int((y - 18) * 2.841), int(366 * 2.841), int((y + 58) * 2.841))).save(f'build/img/level_{i}.png')
# the approved logo, still, from the first promo's splash drawing: three parts that pop one after the other
src = open(f'{root}/docs/brand/promo_video/index.html').read()
defs = re.search(r'<defs>.*?</defs>', src, re.S)[0]
man = re.search(r'<g class="f1all">(.*?)<g class="mid">', src, re.S)[1].rsplit('</g>', 1)[0]
mid = re.search(r'<rect class="b2fade".*?/>', src)[0]
top = re.search(r'<g class="b3fade">(.*?)</g></g>', src, re.S)[1]
svg = f'<svg width="100%" height="100%" viewBox="-4 4 112 85">{defs}<g class="lp">{man}</g><g class="lp">{mid}</g><g class="lp">{top}</g></svg>'
open('build/index.html', 'w').write(open('index.html').read().replace('<!--LOGO-->', svg))
PY
python3 props.py
[ -f build/contact.js ] || : > build/contact.js
if [ -n "${CONTACT_WHATSAPP:-}" ]; then node make_contact.js; fi   # e.g. CONTACT_WHATSAPP='+20 1xx xxx xxxx' CONTACT_EMAIL=...
cd build
if [ "${1:-}" = still ]; then node render.js still "$2" "$3"; exit; fi
for v in a b; do
  python3 ../music.py $v music_$v.wav
  [ "${1:-}" = sound ] && continue   # new sound only, over the frames already rendered
  node render.js video $v p1_$v.mp4 0 8 & node render.js video $v p2_$v.mp4 8 16 &
done
wait
for v in a b; do
  printf "file 'p1_%s.mp4'\nfile 'p2_%s.mp4'\n" $v $v > list_$v.txt
  # measured gain + limiter: keeps the true silence at 9 s, lands at -15 LUFS
  I=$(ffmpeg -hide_banner -nostats -i music_$v.wav -af ebur128 -f null - 2>&1 | awk '/I:/{x=$2}END{print x}')
  G=$(python3 -c "print(-14.4 - ($I))")
  ffmpeg -y -loglevel error -f concat -safe 0 -i list_$v.txt -i music_$v.wav -map 0:v -map 1:a -c:v copy \
    -af "volume=${G}dB,aresample=192000,alimiter=limit=0.63:attack=2:release=60:level=false,aresample=48000" -c:a aac -b:a 320k -movflags +faststart -shortest "Azm_Intro_${v^^}.mp4"
done
