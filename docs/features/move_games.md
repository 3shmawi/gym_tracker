# Feature: Move games

> Keep this page current — it is how a new developer or AI agent learns the feature.
> Spec (approved 2026-11-12, game concept A · Stack): [`../designs/move_games.md`](../designs/move_games.md).
> Mockup: https://claude.ai/artifact/V6dWNvw3rFaUKBtMoaeJ26

## What it does
Short camera-controlled exercise games. The phone's front camera watches
the member, an on-device pose model (Google ML Kit) finds their joints,
and a rep detector counts **real** push-ups; each rep drives an original
game ("Stack": every full rep places a block on a tower). Nothing about the
camera leaves the phone; only the reps the member chooses to save are kept.

**Built so far (PR 1, nothing visible in the store app):**
- The rep detection core, pure Dart: `RepDetector`, the shared `RepCycle`
  state machine and `PushUpDetector` (side view left or right, front view).
- `PoseSource` and its two implementations: `MlKitPoseSource` (front
  camera + ML Kit, Android) and `RecordedPoseSource` (replays landmark
  recordings: tests, the coming demo, the simulator).
- The **pose check**, a screen for testers only (staging/dev builds with
  the `move_games_debug` flag): start the camera, see the body the model
  sees, the frames per second and what the detector decides. It is how
  phones are measured before the games ship.

**PR 2 (behind `move_games`, off in prod):**
- The **Move** entry: a card on Today (under the level, hidden during a
  workout) and a row in the home menu.
- The hub, the form tip, "why the camera", the camera round (placement
  with live checks, 3-2-1, the round, pause, body lost, results) and the
  **manual counter** (the same rounds, no camera).
- **Saving** a round to training history as a set of the new library
  exercise **Push-ups**; the history fixes below.
- The captain's dashboard names a Move round and knows Push-ups.

**PR 3 (behind `move_games`):**
- The **Stack** game («البُرج») in the camera round: every counted rep
  drops a glass block on a tower. A deep rep gives a centred block, a
  steady one (≥ 1.4 s) a green rim; a half rep shows a fading outline
  and "Go lower", a rushed rep adds nothing and says "Slow down". There
  is no way to lose. Rules are pure Dart (`StackRules`), Flame only draws.
- Short **sounds** (a note per block, two notes every fifth), our own
  tones, with a mute button in the round's bar (remembered).
- Not in the manual counter (a tap counter would reward tapping).

**PR 4 (store side, nothing new in the app's screens):**
- The **privacy policy** has a "Move games (camera)" section (English and
  Arabic): the camera image and body positions never leave the phone, only
  saved reps are kept, the microphone is never used, and **Google ML Kit**
  sends Google technical usage data (named, with what it is). The QR
  scanner's use of ML Kit on Android is disclosed in the same place. Dated
  2026-11-13, so every member is asked to agree again.
- The **terms** have "Training safely" (not medical advice, stop if
  anything hurts, a stable phone and a clear space for Move games).
- **Store forms** (`store/privacy_forms.md`): ML Kit added to the
  inventory and to both forms, with the sources.
- **Rollout** steps for both flags in `docs/release.md` → "Move games
  flags": staging first, and what must be done before prod.

**PR 5 (spoken count, decision 7 of the spec):**
- The phone **says the count out loud** ("1, 2, 3…") in the app's
  language (Arabic or English), so you hear it on the floor, 2 m away. It
  replaces the tones while it speaks.
- The round's sound button cycles **count out loud → tones → off**
  (remembered; a round muted before keeps being muted).
- Only a **voice on the phone** is used (`flutter_tts`): on Android a voice
  that is installed and needs no network; iOS voices are on the device.
  Only the number is spoken. With no such voice for the language, the
  round plays tones and the button skips the voice.
- Music keeps playing: Android takes no audio focus; iOS uses the same
  ambient session as the tones (the silent switch mutes it).

Next: measure phones (iPhone and Android), real recordings.

**PR 6: Plank and big hints** (spec: [`../designs/plank_hold.md`](../designs/plank_hold.md),
approved 2026-11-23):
- **Plank** (*بلانك*): the hub's exercise choice (push-ups / plank). Rounds
  30, 45, 60 s and **As long as you can** (ends after 5 s out of the plank,
  on *End*, or at the 2-minute cap of every round). The camera counts
  **seconds held with a straight body** (`PlankDetector`: the push-up
  detector's view, body and framing checks, plus a straight
  shoulder–hip–ankle line and the body raised on forearms or hands). While
  the body bends the clock stops; nothing held is lost. Every whole second
  is a `RepCounted`, so `RoundState` counts it only while running.
- The tower adds a block every **5 s** held (`HoldStackRules`); the voice
  says every 5 s and the last 3 s of a target; a best is kept for *As long
  as you can* only.
- Without the camera: a stopwatch (`RoundState.tick` sets the seconds).
- Saved as a set of the library's **Plank** in **seconds**
  (`ExerciseUnit.seconds`, docs/features/workout.md → "Seconds"). Plank
  seconds never count toward the level (push-up reps only).
- **Big hints, every round:** a hint or notice is a full-width callout in
  display-size bold text on a solid amber/brown fill (≥ 7:1, `onTrendDown`),
  above the tower; on a small screen with large text it takes at most half
  the space left and scales down whole. In voice mode a hint is **said out
  loud** once (not again within 6 s), and counts that fall within 2.5 s
  are skipped so it is heard (`CameraRoundController.hintRepeat` /
  `hintQuiet`). In placement a hint shows the same way (the spec's "first
  red check as a callout" was left out: the check list is right below).

## User flows
**Camera round:** Today → *Move* card (or menu → *Move · rep games*) →
pick a round (30 s, 60 s, 10 reps, 20 reps) → *Play with the camera* →
the form tip (first time only) → "why the camera" (until the camera was
allowed once) → *Start camera* (the system asks the first time) →
placement: put the phone on the floor at your side, the checks turn green
(body in view, view found, light, plank held a second); **zoom** − / + under
the picture when the phone can zoom → 3-2-1 by itself →
the round (time, reps, depth, the body in the corner, one hint at a time)
→ results (reps, steady reps, half reps, time, new best) → *Save to my
training* (never automatic) → *See progress*.

**Manual counter:** the hub (or any camera dead end) → *Count by hand* →
*Start* → 3-2-1 → tap the big target after each rep, *Remove one* for a
mistake → results → save, the same way.

**Paused:** the pause button, the body out of the picture for 1.5 s, or the
app leaving the front (the camera is released at once). Back in the
picture after a body-lost pause, 3-2-1 starts again by itself; otherwise
*Resume (3, 2, 1)*. Leaving the picture during 3-2-1 also pauses it (the
clock never starts without the member), and after a background pause
*Resume* waits until the new camera sees them, then counts down. *Switch to counting by hand* or *End round* keep the
reps done.

**Can't use the camera:** refused → *Open settings* or *Count by hand*;
no front camera, model can't run, or slower than 8 frames/s for 5 s in
a row **during 3-2-1 or the round** (never during placement; the first 3 s
are not judged) →
"Camera games don't work on this phone" → *Count by hand*.

**Pose check (testers):** Settings → About → *Pose check (testing)* →
*Start camera* (the system asks for the camera the first time) → put the
phone on the floor at your side, 1.5–2 m away → do push-ups. The screen
shows the reps, speed (frames/s), view (side/front), position, depth and the
last event or hint. *Stop* or leaving the app releases the camera.

## Architecture
- `lib/features/move/` (layered):
  - `domain/entities/`: `PoseFrame` (13 joints as fractions of the upright
    image + likelihood), `RepEvent` (counted, half rep, too fast, body
    lost/found, hints), `RepState`, `MoveExerciseId`.
  - `domain/detectors/`: `RepCycle` + `RepTuning` (shared by every future
    exercise), `PushUpDetector` + `PushUpTuning`, `OneEuroFilter`,
    `HintGate`, `geometry.dart`.
  - `domain/repositories/pose_source.dart`: the camera is behind this.
  - `domain/move_exercises.dart`: the registry (an exercise = a detector,
    later a placement guide and a catalog entry).
  - `data/datasources/`: `MlKitPoseSource`, `landmark_mapping.dart` (ML Kit
    → `PoseFrame`, Android rotation), `PoseRecording` (the JSON format),
    `RecordedPoseSource`.
  - `presentation/`: `MoveCheckPage` → `MoveCheckView`,
    `MoveCheckController` (Riverpod `Notifier`), `PoseBodyPainter` (draws
    landmarks as an outlined body in the exercise pictures' style, not a
    stick figure).
- Composition root: `Dependencies.poseSource` (a factory: one source per
  screen); presentation reads it through `poseSourceFactoryProvider`.
- Routes: `/move/check` (`move_check`), testers only. Opening it never
  starts the camera.
- **Games** (PR 3):
  - `domain/games/game_rules.dart`: `GameRules` (`start`, `onEvent`),
    `GameState` (score, last `GameMoment`), `MoveGameId`. A game never
    fails and has no time rule; a round ends on its time or target.
  - `domain/games/stack_rules.dart`: `StackRules` / `StackState` (floors:
    steady or not, offset from the centre by depth).
  - `MoveExercises.gameFor(exercise)` picks the game (push-ups → Stack).
    A new exercise can start with Stack: any rep can be a block.
  - `CameraRoundController` feeds each event to the game only while the
    round runs (the last rep of a target round included) and plays a
    sound for a new block.
  - `presentation/game/stack_game.dart`: `StackGame` (`FlameGame`) with a
    `TowerComponent` that draws the state: a block falls (350 ms ease;
    150 ms fade with Reduce Motion), a half rep's outline fades over
    1.2 s, every fifth block glows once (not with Reduce Motion), a tall
    tower scrolls down. **The engine runs only while something moves**
    and pauses itself after, so an idle round costs nothing and tests
    settle. No text is drawn in the canvas.
  - `stack_game_view.dart`: `GameWidget` inside the app's UI, clipped,
    one picture to a screen reader ("Stack: 7 floors"); colours from
    `MoveGameTheme.of(context.palette)`.
- **Sounds**: `MoveSounds` (domain) → `FlameMoveSounds` (`flame_audio`
  `AudioPool`s of `assets/audio/move_rep.wav` and `move_five.wav`).
  `Dependencies.moveSounds` is silent until `init` (and in widget tests).
  iOS: the **ambient** session (mixes with music, the silent switch
  mutes it); Android: **no audio focus** (music is never paused or
  lowered). A sound that fails is reported to monitoring once and the
  game goes on silently.

### How a push-up is counted
1. **Signal (0 = top, 1 = full depth).** Side view: the elbow angle of the
   arm the camera sees best (165° → 0, 90° → 1). Front view: how far the
   shoulders dropped towards the wrists, in shoulder widths, against the
   highest point of the last 6 s (a 60 % drop → 1). The view is the
   majority of the last 15 frames (shoulder width ÷ torso length < 0.35 →
   side; hips hidden → front).
2. **Cycle (hysteresis).** Top (≤ 0.20) → going down (> 0.25) → bottom
   (≥ 0.80) → going up (< 0.70) → back at the top: **one rep**, if it took
   ≥ 0.7 s top to top (else *too fast*). Back at the top without reaching
   the bottom, after going past 0.40: *half rep*. Smaller dips are ignored.
   The top must be seen before the first rep.
3. **Visibility.** Needed joints missing for 1.5 s → *body lost* (a rep in
   progress is dropped); visible again for 0.5 s → *body found*.
4. **Noise.** A 1€ filter smooths the signal; one wild frame is dropped.
   Frames out of order, NaN, infinities and absurd coordinates are ignored.
5. **Hints** (advice only, at most every 5 s): move back (a needed joint at
   the edge), move closer (body < 25 % of the picture), more light (every
   joint unsure), keep your body straight (side view, hips bent < 150°).

All numbers are in `RepTuning` / `PushUpTuning`: starting values, tested on
synthetic sets, to be tuned on recordings (below).

## Platforms and devices
- **Android 8+ (API 26, the app's minimum):** the live source works.
- **iOS 15+ (set up 2026-11-13):** ML Kit through Swift Package Manager
  (`d-date/google-mlkit-swiftpm` 9.0.2, pulled in by the plugin). Two things
  the package can't do by itself are in the project:
  - the **model bundles** in `ios/Runner/MLKit/` (base model only: Fast,
    Common, Xeno; 5.6 MB), copied into the app by the Runner target's *Copy
    Bundle Resources*. They are **Google's own files** (dl.google.com,
    `MLKitPoseDetection` 1.0.0-beta16), byte for byte the same as the
    third-party release bundles; `scripts/ios_mlkit_bundles.sh` checks them
    against pinned SHA-256 sums (`--fetch` gets them again from Google);
  - the linker flags `-ObjC -all_load` (`ios/Flutter/MLKit.xcconfig`,
    included by every build configuration).
  `test/security/platform_config_test.dart` checks the files, the pins, the
  Copy Bundle Resources entries and the flags.
- **The iOS Simulator can't run the model** (it needs the device's GPU): on
  the simulator the source reports "model unavailable" without calling ML
  Kit (`MlKitPoseSource.onIosSimulator`), so the pose check and rounds offer
  the manual counter there. Real counting needs an iPhone.
- **To check on a real iPhone** (staging build, `move_games_debug` on): the
  pose check finds the body, the dots line up with the camera picture (iOS
  sends the front camera's frames upright and mirrored, like the preview),
  the speed is ≥ 8 frames/s, and push-ups count. Do the same on Android: its
  frames are not mirrored, so the dots over the preview may be flipped there
  (counting isn't affected: the detector works for either side).
- Speed: measured with the pose check (`docs/performance.md` → Move games).

## Recordings (test fixtures)
`PoseRecording` stores **joints and times only, never an image**:
`{"version": 1, "aspect": 0.75, "frames": [{"t": ms, "j": {"leftShoulder":
[x, y, likelihood], …}}]}`. Decoding never throws (bad frames are skipped,
30,000 frames at most).

**Real sets (decision 9).** Until there are some, the detector is tested on
synthetic sets (`test/features/move/helpers/synthetic_pose.dart`: side
left/right and front, 8–30 fps, body size ×0.4–×1.4, noise, dropped
frames, gaps, half and rushed reps, sagging hips).

1. **Film** with the phone on the floor, as in the app (front camera or
   any camera, portrait, 1.5–2 m away, the whole body in the picture). One
   short set per video, and count the reps yourself:
   | File | Set |
   |---|---|
   | `side_left_10.json` | 10 steady push-ups, left side to the phone |
   | `side_right_10.json` | 10 steady push-ups, right side to the phone |
   | `front_10.json` | 10 push-ups, head towards the phone |
   | `half_reps.json` | 5 full + 5 half push-ups, mixed |
   | `too_fast.json` | 5 steady + 5 very fast push-ups |
   | `walk_away.json` | 5 push-ups, stand up, walk out of the picture, come back, 5 more |
2. **Turn each video into a recording** on your computer (the video never
   leaves it; only joints and times are written):
   `python3 -m venv .venv && .venv/bin/pip install -r tool/pose_record/requirements.txt`, then
   `.venv/bin/python tool/pose_record/record.py set.mp4 --out test/fixtures/move/push_ups/side_left_10.json`.
   The tool uses MediaPipe Pose Landmarker *lite* (pinned by URL and
   SHA-256), the same BlazePose family as ML Kit's base model, sampled at
   15 frames/s like the app.
3. **List it** in `test/fixtures/move/push_ups/manifest.json`:
   `{"file": "side_left_10.json", "view": "side_left", "reps": 10}`, and for
   the special sets `"half_reps": 5` or `"too_fast": 5`; `"tolerance": 1`
   only if a count is honestly ambiguous on the video.
4. `flutter test test/features/move/recordings_test.dart` replays each one
   through `PushUpDetector`. A wrong count is a tuning job: change
   `RepTuning` / `PushUpTuning`, never the expected number.

Videos never go in the repo (`.gitignore` refuses video files; the test
fails on any non-JSON file under `test/fixtures/move/` and on any key other
than joints and times). The tool's own tests
(`tool/pose_record/test_record.py`) run inside `recordings_test.dart`.

## Rules
- **Rounds:** `s30`, `s60` (default), `r10`, `r20`; no round lasts more
  than 2 minutes. A rep counts only while running; 3-2-1 before every
  start and resume. Steady rep = ≥ 1.4 s top to top (shown, not saved).
- **Saving:** its own session, `day_id` `move`, one set of `push_ups`,
  weight 0, reps clamped to 0..999 (like a logged set); a round with 0
  reps can't be saved; the chosen day is kept. Every round is its own
  session (sessions are immutable, see Decisions).
- **History:** Move sessions never move the plan on and never mark today
  as trained; for the level they count as one workout on a day with at
  least 20 reps in all (`GetLevel.moveRepsForLevel`); push-ups from rounds
  show in Progress even when push-ups is not in the plan; in a gym they
  upload like any workout, and the dashboard names them.
- **Best score** per exercise and round kind, on the phone (`move.best.*`
  in shared preferences, 1..999 only).
- **Stack:** score = floors + steady bonuses (the same as the round's
  score); saved reps are reps only. A block is centred at depth ≥ 0.95,
  otherwise off centre by up to 12 % of its width, alternating sides (it
  never falls). Every 5th block is a milestone (the other sound, a glow).
- **Sound** (`MoveSoundMode`): `voice` (the default), `tones`, `off`,
  stored as `move.sound_mode`; an old `move.sound_on = false` reads as
  `off`, anything odd as the default. The button cycles from what actually
  plays (voice → tones → off → voice; without a voice: tones → off →
  tones). The voice is asked for once per round (`MoveVoice.prepare`), only
  when the sound isn't off.
- **Spoken count:** `FlutterTtsMoveVoice` (`data/datasources/`) picks a
  voice with `pickVoice` (same language, `network_required` 0, not
  `notInstalled`; `ar-EG` / `en-US` first), speaks only `0..999`, and a new
  count cuts off one still being spoken. `Dependencies.moveVoice` is silent
  until `init` (and in widget tests). Android 11+ needs the
  `TTS_SERVICE` intent in the manifest's `<queries>` (no permission).
- **Screen on** during the camera round (`azm/screen_awake`), off at the
  end, on pause by background and when the screen closes.

## Analytics events
No images, landmarks or personal data, ever; counts and durations are
buckets (`MoveAnalytics`). The pose check sends none.

| Event | When | Properties |
|---|---|---|
| `move_opened` | the hub opens | `source`: `card`, `menu`, `link` |
| `move_camera_answered` | the camera was asked for (first time, or refused) | `result`: `granted`, `denied` |
| `move_unsupported` | the camera can't be used | `reason`: `no_camera`, `model_failed`, `too_slow`; `fps_band` (`0_2`/`2_4`/`4_6`/`6_8`) with `too_slow` |
| `move_game_started` | a round starts (after 3-2-1 or Start) | `exercise`, `game` (`stack` with the camera, `none` by hand), `mode` (`camera`/`manual`), `round`, `sound` (camera only: `voice`/`tones`/`off`, what actually plays) |
| `move_game_finished` | a round ends | `exercise` (`push_ups` / `plank`), `game`, `mode`, `round` (`s30`, `s60`, `r10`, `r20`, `h30`, `h45`, `h60`, `hmax`), `reps_bucket`, `duration_bucket`, `ended` (`completed`/`quit`), `fps_bucket` (camera only) |
| `move_round_saved` | *Save to my training* | `exercise`, `mode` |
| `move_zoom_changed` | − or + at placement | `direction` (`wider`/`closer`) |

## Feature flags
- `move_games_debug`: the pose check. **Never in prod builds**, whatever
  the flag says (`moveCheckAllowed()`).
- `move_games`: the Move card, the menu row and every `/move` screen;
  off, `/move` links open home.

## Tests
- Unit: `test/features/move/domain/detectors/` (`RepCycle`,
  `PushUpDetector`: views, speeds, sizes, noise, drops, half/rushed reps,
  leaving the picture, hints, garbage, a 10-minute set),
  `test/features/move/data/datasources/` (mapping, rotation, recordings,
  hostile JSON, replay), `move_check_controller_test.dart`.
- Widget: `move_check_view_test.dart` (states, the page never starts the
  camera by itself, leaving the app releases it, the body painter on
  garbage; `screensUiTests` for idle, side, front, denied, model failed).
- Security: `test/security/deep_link_test.dart` (`/move/check` from a link
  never reaches the page in prod or with the flag off, never makes a
  camera source), `platform_config_test.dart` (removed library
  permissions, optional camera, the accurate model left out).
- Rounds and saving: `test/features/move/domain/round_test.dart`,
  `save_move_round_test.dart`, `placement_test.dart`,
  `presentation/round_controllers_test.dart` (placement → round → results
  → saved; refused; too slow; background; body lost; 0 reps; saving once).
- Game: `domain/games/stack_rules_test.dart` (floors, steady bonus, score
  = the round's score, half and rushed reps, milestones, offsets for
  hostile depths, a 500-rep round), `round_controllers_test.dart` (the
  game grows only while running, sounds per block and per fifth, muted,
  the stored choice, sounds freed on close),
  `data/flame_move_sounds_test.dart` (no audio focus, ambient on iOS,
  small mono WAVs).
- Spoken count: `domain/move_sound_mode_test.dart` (ids, cycling, the
  fallback), `data/datasources/tts_move_voice_test.dart` (`pickVoice`:
  Egyptian first, never a network or missing voice, iOS lists, garbage),
  `save_move_round_test.dart` (the stored mode, the old mute, odd values),
  `round_controllers_test.dart` → "spoken count" (every rep said in the
  app's language, no tones meanwhile; the button's cycle; tones mode; the
  voice asked for once; freed on close), `platform_config_test.dart` (the
  manifest only queries the speech engine).
- Screens: `presentation/move_screens_test.dart` (`screensUiTests` for 21
  states: hub, tip, why, placement, 3-2-1, running side and front, a tall
  tower muted, a half-rep notice, paused,
  body lost, results, saved, refused, too slow, manual ready / running /
  paused / results).
- History: `get_next_workout_test`, `get_level_test`,
  `get_exercise_history_test` (Move groups).
- Security: `deep_link_test.dart` → `/move (Move games)`: a link to
  `/move/push_ups/play` lands on the tip, never the camera; hostile
  exercises and rounds; flag off → home.
- Demo: `integration_test/flows/move_flow.dart`, run on the simulator
  (`app_test.dart`) and headless (`test/features/move/move_e2e_test.dart`):
  a recorded synthetic set, ten push-ups counted by the real detector
  build the tower, saved, shown in history. Widget tests also check that
  a new block wakes the engine and it rests again, with and without
  Reduce Motion, and that a tall tower scrolls.

## Decisions & edge cases
- Approved spec: [`docs/designs/move_games.md`](../designs/move_games.md)
  (Stack game; the recommended choice in each decision).
- **Two rounds are two sessions**, not merged: a session's id is a hash of
  its content and the phone's database never edits a workout (spec §8
  said "merged within 30 min"; not possible without editing history).
- A link can open the hub, the tip, "why the camera" and the manual
  counter; only the app can open the camera round (`MoveLaunch`).
- Placement uses the detector's live `issues`, not its hints: a hint is
  given once in a while, so a check driven by hints turned green while
  the feet were still out of the picture.
- The placement card takes its full height (up to 60% of the screen) and
  the camera the rest, so every step can be read; the card clears the home
  indicator.
- With a screen reader on, *Count by hand* comes first on the hub; the
  big target is one button that says the count.
- The camera is released when the app is **off screen** (`hidden` /
  `paused`: the app switcher, another app, the lock screen; the camera
  plugin leaves lifecycle to the app), on Stop and when the screen closes;
  the camera goes off before the listeners are dropped. **Not on
  `inactive`**: Android and iOS also report it while the camera
  permission dialog, the notification shade or a call banner covers the
  app. Releasing then cut the camera off in its first start, behind the
  permission dialog, and left the round on an endless loader (fixed
  2026-11-13, `presentation/app_lifecycle.dart`). Back on screen before
  the round started (loader or placement), the camera starts again by
  itself; a round that had started waits for *Resume*.
- **A new camera means a new detector.** Each camera start has its own
  clock from 0 s, and the detector ignores frames older than the last one
  it saw. Keeping the old detector after a background pause dropped every
  frame for as long as the camera had been on before: no reps counted
  and placement stuck after coming back (found 2026-11-14). The round
  keeps its own count, so a fresh detector loses nothing.
- Only ML Kit's **base** model ships; the accurate one is excluded in
  Gradle (R8 is told its classes are missing on purpose).
- **The speed check (fixed 2026-11-14):** judged only during 3-2-1 and the
  running round, after 3 s, and only after 5 s in a row below 8 frames/s.
  With nobody in position (sitting, walking to the phone, out of the
  picture) ML Kit runs its person detector on every frame and is much
  slower than while it tracks a body; judging from the camera start (4 s,
  one reading) sent the owner's OPPO (CPH2565) to "doesn't work on this
  phone" before they were even down. Placement now keeps guiding however
  slow it is. `move_unsupported` sends `fps_band` (`0_2` … `6_8`) for
  `too_slow`.
- **Privacy (PR 4):** the Arabic privacy text is in the same formal Arabic
  as the rest of the page, not the Egyptian draft in the spec. The QR
  scanner on Android already sent ML Kit metrics (bundled barcode model in
  `mobile_scanner`); the new section discloses both.
- **Sounds** are ours: plain tones made by `scripts/move_sounds.py`
  (no samples), released as **CC0 1.0**; the script makes the same files
  every time. Decision 6 of the spec.
- The HUD is real widgets in a `Stack` around the `GameWidget`, not Flame
  overlays: the same `app_ui` parts, RTL, fonts and `screensUiTests` as
  every other screen. The body preview and the rep count sit in a row
  above the game, so the tower never hides behind them.
- `GameRules` has no `onTick` (the spec listed one): Stack has no rule in
  time; animation is drawing only.
- Measured app growth (Android, arm64, release, 2026-11-12): **+17.7 MB**
  installed (ML Kit native library 10.3 MB, models 5.8 MB, code); the
  spec's 10 MB was Google's figure and too low. Universal APKs (the staging
  pre-release) carry the native library for three CPU types: +35 MB.

## Camera zoom (2026-11-14, the owner's ask: "zoom out further")
- **What happens.** The camera opens at the **widest** the front camera
  allows (`getMinZoomLevel`, camera plugin 0.12.2). Many front cameras go no
  wider than 1×; some go to 0.6×–0.8×, and those now use it by default.
- **The control.** During placement only, − and + move it in 0.25× steps,
  between the phone's minimum and at most 3× (more only crops). A level
  outside the range is kept inside it.
  - The choice is remembered on the phone (`move.camera_zoom`), and a
    stored value outside 0.1–10 is ignored.
  - Each change restarts the placement checks, because the body's size in
    the picture changed.
- **When it is hidden.** There is no control while the round runs, since a
  change would change how deep a rep looks, and none when the phone reports
  no range (1×–1×).
- **The picture is no longer stretched.** The preview is centred at its own
  shape, so the whole camera picture shows, lined up with the joints drawn
  over it. Before, it filled the card, which stretched it.
- **Code.** `CameraZoom` and `ZoomablePoseSource` (domain),
  `MlKitPoseSource.setZoom`, `CameraRoundController.zoomIn/zoomOut`, and
  `_ZoomControl` in `camera_round_view.dart`.
- **Tests:** `camera_zoom_test.dart`, the "camera zoom" group in
  `round_controllers_test.dart`, the view test, and the golden
  `move_placement_zoom`.

## Play again (fixed 2026-11-15)
*Play again* on the results starts a new round on the same screen. It
invalidates the round's controller and starts it again.
- **Before.** It opened the same route with the same `MoveLaunch`, and the
  controller is kept per launch, so the finished round (its results) came
  back and nothing started.
- **Fields reset in `build()`.** Riverpod runs `build()` again on the same
  notifier instance, so both controllers reset every field of the last
  round there. A `_finishing` left `true` kept the second round's results
  from ever showing.
- **Tests:** `move_e2e_test.dart`, "play again after a camera round" and
  "after counting by hand", each to a full second round.

## Demo & post
<!-- The video is recorded on demand (the `demo` label). -->
**Hook (first 2 seconds):** a glass tower rising one block per push-up,
"7… 8… 9… 10".
**Scenario:** home → Move → 10 reps → the form tip → why the camera →
the checks turn green → 3-2-1 → ten push-ups, each one drops a block on
the tower → results → Save → push-ups in the exercise's history.
**Caption (English):** Every push-up builds the tower. Your phone counts
real reps with its camera (on the phone only: nothing recorded, nothing
sent); half reps and rushed reps add nothing, slow ones get a green
rim. The round goes straight into your training log.
**Caption (Egyptian Arabic):** كل عدّة ضغط بتبني دور في البُرج. الموبايل
بيعدّ العدّات الحقيقية بالكاميرا (على الموبايل بس: مفيش تسجيل ولا حاجة
بتتبعت)، نص العدّة والعدّة المستعجلة مابتضيفش حاجة، والبطيئة بتاخد إطار
أخضر. والجولة بتتحفظ على طول في تمرينك.
**Hashtags:** #flutter #flame #buildinpublic #fitness #pushups #عزم


**Plank (second demo, `integration_test/flows/plank_flow.dart`):** home →
Move → Plank → 30 s → the plank's tip → why the camera → placement → 3-2-1
→ the seconds climb, a block every 5 s → the hips sag: the big "Keep your
body in one straight line" → straight again → 0:30 → Save → history.
**Hook:** "Your hips are sagging" in letters you can read from the floor.
**Caption (English):** Plank with your phone on the floor: it counts only
the seconds your body is straight, says it out loud when your hips sag,
and builds the tower every 5 seconds.
**Caption (Egyptian Arabic):** اعمل بلانك والموبايل على الأرض: بيعدّ بس
الثواني وجسمك مفرود، ويقولك بصوت عالي لو وسطك نزل، وكل 5 ثواني دور
جديد في البرج.
