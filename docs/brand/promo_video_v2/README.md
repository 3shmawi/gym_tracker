# Azm promo video v2

The second promo: a 240 s master and four vertical cuts (trainee, online coach,
gym and captain, Azm Desk). `SCRIPT.md` is the approved script with the list of
features that were checked. **So far only the 16 s intro is built**, in two versions.

```bash
docs/brand/promo_video_v2/build.sh                 # → build/Azm_Intro_{A,B}.mp4 (about 2 min on 4 cores)
docs/brand/promo_video_v2/build.sh sound           # new sound over the frames already rendered
docs/brand/promo_video_v2/build.sh still a 1,10.5  # single frames → build/stills/
```

Needs node with Playwright (Chromium), python3 with numpy, scipy and Pillow, and
ffmpeg. Video files stay out of git (`build/` is ignored).

- `core.js`: every frame is a function of `t`; `__seek(t)` draws it.
- `barbell.js`: the plates and the bar, on a canvas with a real camera.
- `intro.js`: the intro. `?v=a` «الرقم», `?v=b` «الدماغ» (they differ from 4 to 9 s).
- `screens.js`, `screens.css`: the app and Desk screens, redrawn from the goldens
  and `dashboard/src/desk`. Names and numbers are made up.
- `base.css`, `synth.py`: tokens and synth voices from the first promo (`../promo_video/`).
- `music.py`: the soundtrack (120 BPM), about -15 LUFS after `build.sh`.

Exercise drawings: Everkinetic, CC BY-SA 4.0 (the credit goes on the last frame).
