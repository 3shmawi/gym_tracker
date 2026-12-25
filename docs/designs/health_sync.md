# Design: Apple Health and Health Connect

*   **Status:** DRAFT. Waits for the `azm.db` backup change and someone to test on real phones.
*   **Date:** 2026-12-25 (code read at `a3ae4f4`)
*   **Boards:** [Azm nutrition and set effort](https://claude.ai/artifact/Qdq4q6HLu75TVHC2i5nxA7), board 13
*   **Not reviewed with EGM yet:** the plugin was not loaded in this session.

## Overview
Optional: read weight and steps from the phone's health app, and save finished
Azm workouts to it. Three separate switches, all off at first.

## Goals
1. A smart-scale weight shows up in Body without typing.
2. Steps on the Progress screen.
3. An Azm workout counts in the person's health app.
4. Saying no, or taking permission away later, breaks nothing.

## Non-goals
Heart rate, sleep, calories burned, nutrition, live workouts, a watch app,
background sync, sending steps to our server, showing steps to a coach.

## Checked on 2026-12-25
- Package [`health`](https://pub.dev/packages/health) 14.0.0 (2026-11-20) covers
  both platforms. It needs Flutter 3.44+ and Dart 3.12+; we pin Flutter 3.47.8.
  Our Android minimum is 26. Confirm the package's own minimum when adding it.
- **Google** ([rules](https://support.google.com/googleplay/android-developer/answer/12991134)):
  each data type needs its own reason in Play Console, and requests are reviewed.
  Allowed uses include fitness, wellness and coaching. Ask only for what is used.
- **Apple** ([5.1.3](https://developer.apple.com/app-store/review/guidelines/)): no
  ads or data mining, nothing false written to HealthKit, no personal health
  information in iCloud. See the `azm.db` backup risk in `nutrition.md`: that
  must be settled **before** this ships.

## Rules
- **Weight in:** becomes a normal body entry marked as imported, with the health
  app's own id so it is never added twice. One a day, the latest. At most 90
  days back the first time. A weight typed in Azm the same day wins, and deleting
  an imported entry doesn't bring it back.
- Imported weights follow the existing Body sharing. If sharing is already on,
  the switch says so before it turns on, because the coach will see them.
- **Steps:** read when Progress opens, kept on the phone, never uploaded.
- **Workouts out:** start and end time only, once per workout, no calories.
  Only workouts finished after turning it on.
- Reads happen while the app is open. No background permission.
- iOS doesn't tell an app that reading was refused. An empty result says "No
  data found. Check access in Health", never "You refused".
- Each permission is asked when its own switch is turned on, not at first start.

## Delivery: one PR each
| PR | What |
|---|---|
| H1 | Package, permissions, Settings screen, steps; flag `health_sync` |
| H2 | Weight import (body entry id and marker, on phone and server) |
| H3 | Workouts out |
| H4 | Privacy text, Play declaration, App Store text |

It can't be tested in a cloud session: it needs a **real iPhone and Android
phone**, or a Mac, before release. Play's review of the permissions takes time we
don't control, so send the form early.

## Decisions for the owner
1. All three, or weight and steps first? *Recommended: weight and steps first.*
2. Keep steps private to the phone in v1? *Recommended: yes.*
3. Who tests on real phones?
