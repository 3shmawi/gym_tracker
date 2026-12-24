# Azm promo video v2

The second promo: a 152 s master (1920×1080) and four vertical cuts of 35–39 s
(1080×1920): trainee, online coach, gym and captain, Azm Desk. Egyptian Arabic on
screen, original music and an Egyptian Arabic voice-over. `SCRIPT.md` is the first approved
script with the list of features that were checked (the films were then shortened, see
`SC` in `cuts.js`), `VOICE.txt` is the voice-over, `CAPTIONS.md` has the post texts.

Video files stay out of git (`build/` is ignored). **Don't publish before v0.115.0 is
live on both stores:** older versions have no cardio.

```bash
cd docs/brand/promo_video_v2
./build.sh web                     # once: real dashboard and Desk screens (needs `npm ci` in dashboard/)
CONTACT_WHATSAPP="+20 1xx xxx xxxx" CONTACT_EMAIL=you@example.com ./build.sh still b 150   # once: contact on the last card
python3 voice.py                   # after a new take: cuts build/vo/take.mp3 into lines (see below)
./build.sh                         # every film and cover → build/Azm_*.mp4, *_cover.jpg
./build.sh film desk               # one film: master | trainee | coach | gym | desk
./build.sh sound                   # new music and voice over the pictures already rendered
./build.sh still coach 7.5,18      # single frames → build/stills/  (b = the master)
```

Needs node with Playwright (Chromium), python3 with numpy, scipy and Pillow, and
ffmpeg. Everything is rendered in 15 s parts, `JOBS` (default 4) at a time. The contact
details are kept in `build/contact.js` only, because this repository is public.

| File | What |
|---|---|
| `core.js` | Every frame is a function of `t`; `__seek(t)` draws it |
| `barbell.js`, `intro.js` | The 16 s intro. The film uses `?v=b` «الدماغ»; `?v=a` «الرقم» is the other version |
| `screens.js`, `app.js` | Phone screens redrawn from the goldens; words come from `lib/l10n/app_ar.arb` |
| `film.js` | Captions, phones, windows with a camera, and every scene |
| `cuts.js` | The timeline of the five films, the vertical hooks, last cards and covers |
| `VOICE.txt`, `voice.py`, `mix.py` | The voice-over text with vowel marks, its cutting into lines, and the mix (the music steps back under the voice) |
| `web_shots.spec.ts` | Captures the dashboard and Desk with the e2e fake backend and made-up data |
| `props.py` | Neutral pictures: a body outline, a machine, codes that hold no data |
| `music.py`, `synth.py` | The soundtrack (120 BPM, one bar = 2 s). Cuts, taps and notifications come from the page (`render.js cues`): the music is muffled while a page is seen whole, opens when a part rises out of it, and stops at a refused card |

**Voice.** Paste `VOICE.txt` into ElevenLabs in one go (voice: Haytham - Dramatic and
Narrative, model Eleven v4), save it as `build/vo/take.mp3` and its speech-to-text JSON with word
times as `build/vo/take.json`. The take stays out of git. Publishing it needs a plan with
a commercial licence (checked 2026-12-24: the free plan has none, Starter has).

**Layout.** One screen at a time: a dashboard page is shown whole, then the part that
matters rises out of it (`fullVis`); the phone gets its own scene. A scene is as long as
its voice line, and from 16 s on every cut is on a beat. Vertical films are laid out
again, not cropped: key text sits between y 220 and y 1540. Loudness is about -15 LUFS.
Names, numbers and gyms are made up. Exercise drawings: Everkinetic, CC BY-SA 4.0
(credited on the last card).
