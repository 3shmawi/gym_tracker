# Azm promo video v2

The second promo: a 240 s master and four vertical cuts (trainee, online coach,
gym and captain, Azm Desk). `SCRIPT.md` is the approved script with the list of
features that were checked. The chosen intro is «ب» (`?v=b`). **All scenes are built
as stills; the full render, its music, covers and captions come next.**

```bash
docs/brand/promo_video_v2/build.sh                 # → build/Azm_Intro_{A,B}.mp4 (about 2 min on 4 cores)
docs/brand/promo_video_v2/build.sh sound           # new sound over the frames already rendered
docs/brand/promo_video_v2/build.sh still a 1,10.5  # single frames → build/stills/
docs/brand/promo_video_v2/build.sh web             # real dashboard and Desk screens → build/img/web/ (run it once first)
docs/brand/promo_video_v2/build.sh still coach 7.5 # a vertical cut: trainee | coach | gym | desk
CONTACT_WHATSAPP="+20 1xx xxx xxxx" CONTACT_EMAIL=you@example.com docs/brand/promo_video_v2/build.sh still b 239  # WhatsApp code on the last card; kept in build/, not in git
```

Needs node with Playwright (Chromium), python3 with numpy, scipy and Pillow, and
ffmpeg. Video files stay out of git (`build/` is ignored).

- `core.js`: every frame is a function of `t`; `__seek(t)` draws it.
- `barbell.js`: the plates and the bar, on a canvas with a real camera.
- `intro.js`: the intro. `?v=a` «الرقم», `?v=b` «الدماغ» (they differ from 4 to 9 s).
- `screens.js`, `screens.css`: the app and Desk screens, redrawn from the goldens
  and `dashboard/src/desk`. Names and numbers are made up.
- `app.js`, `app.css`: the other phone screens; words come from `lib/l10n/app_ar.arb`.
- `web_shots.spec.ts`: captures the dashboard and Desk with the e2e fake backend and
  made-up Arabic data (needs `npm ci` in `dashboard/`).
- `film.js`: captions, phones, windows and every scene. `cuts.js`: the timeline of the
  master and the four cuts, their hooks and last cards (`?film=master|trainee|…`).
- `props.py`: neutral pictures: a body outline, a machine, codes that hold no data.
- `base.css`, `synth.py`: tokens and synth voices from the first promo (`../promo_video/`).
- `music.py`: the soundtrack (120 BPM), about -15 LUFS after `build.sh`.

Exercise drawings: Everkinetic, CC BY-SA 4.0 (the credit goes on the last frame).
