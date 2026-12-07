# Rest over on Android: a foreground service while a rest runs

Status: draft v2 for owner approval (2026-12-07). v1 was reviewed by two
fresh reviewers (design; codebase accuracy); their findings are folded in
(see 10).

## 1. Problem

"Rest over" doesn't ring on Android with the app in the background or the
phone locked. Cause, from the app's own analytics (PostHog
`rest_alarm_answered`, 2026-11-23 → 2026-12-07): every real Android phone
(Samsung SM-A556B Android 16, OPPO, TECNO, HONOR, Infinix, Samsung A12)
answered `on_time: false`: "Alarms & reminders" (`SCHEDULE_EXACT_ALARM`) is
off. It is off by default for new installs on Android 14+
([Schedule exact alarms are denied by default](https://developer.android.com/about/versions/14/changes/schedule-exact-alarms)),
and members dismiss the "late" sheet. The app then schedules an inexact
alarm, which Android delivers "within one hour of the supplied trigger
time" and can delay by at least 10 minutes on Android 12+
([Schedule alarms](https://developer.android.com/develop/background-work/services/alarms)).
A 90 s rest ringing 10+ minutes late looks like "nothing happened".

The plugin setup is correct (receiver, icon kept by `keep.xml`,
desugaring), checked against flutter_local_notifications 23.0.4's README
on 2026-12-07.

## 2. Goal / non-goals

Goal: on Android, "Rest over" rings within ~1 s of the rest's end with the
app in the background or the phone locked, with **no special permission**,
for rests of 0–600 s (`PlanLimits.maxRest`, `plan_rules.dart:20`).

Non-goals: iOS (unchanged); the on-screen chime (unchanged); phones whose
maker kills the whole app when it is swiped from recents (OPPO, TECNO,
Infinix, HONOR often do: nothing rings then, as today; dontkillmyapp.com);
"Force stop"; reboot.

## 3. Options (official docs read 2026-12-07)

| Option | Verdict |
|---|---|
| `SCHEDULE_EXACT_ALARM` (today) | Off for every phone we can see; a settings page, not a dialog. |
| `USE_EXACT_ALARM` | Play allows it only when exact timing is the app's core function (alarm/timer/calendar apps): rejection risk. |
| FGS `shortService` | No permission, but "about 3 minutes", not extendable from the background ([FGS timeouts](https://developer.android.com/develop/background-work/services/fgs/timeout)); rests go to 10 min. |
| FGS `health` | Meant for "apps in the fitness category such as exercise trackers", but Android 14+ needs a runtime permission granted first (`ACTIVITY_RECOGNITION` "Physical activity", or body sensors) ([FGS types](https://developer.android.com/develop/background-work/services/fgs/service-types)): one more prompt to dismiss. |
| **FGS `specialUse`** (chosen) | `FOREGROUND_SERVICE_SPECIAL_USE` is install-time, no prompt, no timeout. The stated use is reviewed in the Play Console. |

**Plan B** if Play rejects `specialUse`: switch the type to `health`
(manifest + `FOREGROUND_SERVICE_HEALTH`) and ask "Physical activity" at the
first rest, before notifications; members who say no get today's
fallback. Only the manifest, one permission request and the sheet change.

## 4. Design

Native code owns "the app left the screen"; Dart only says which rest is
running.

### 4.1 Flow

1. **In the app (Dart → native, no notification):** whenever the rest
   shown changes (`RestAlarmSync.rest`), Dart calls `arm(endsAt, title,
   body, runningText, color, vibrationPattern)` on method channel
   `azm/rest_timer`; `disarm()` when there is no rest or the workout
   closes. `MainActivity` only stores the armed rest in memory.
2. **`MainActivity.onStop`** (the activity is no longer visible: home,
   app switch, power button): if a rest is armed and ends more than 1 s
   from now, `startForegroundService(RestTimerService)` synchronously.
   Starting here is allowed: the app "transitions from a user-visible
   state, such as an activity"
   ([Restrictions on starting a FGS from the background](https://developer.android.com/develop/background-work/services/fgs/restrictions-bg-start)).
   `onStop`, not Flutter's `inactive`: the notification shade, split
   screen and the permission dialog fire `inactive` without leaving the
   screen, and must not start anything.
3. **`MainActivity.onResume`**: `stopService` synchronously (before Dart
   hears `resumed`), so the service can't post while the member is back.
4. **The service** counts down and posts "Rest over" at `endsAt`, then
   stops itself.
5. **Refused**: if `startForegroundService` throws, or `startForeground`
   throws inside the service (the service catches it and stops itself),
   native calls Dart (`azm/rest_timer` → `refused`); Dart schedules today's
   plugin alarm (exact when allowed, else inexact) for that rest, and
   counts it in analytics. Expected on some phones, never a crash.

Rests only change in the app (+15 s, skip, log/edit/delete a set, finish,
discard): no notification action changes them. So while the app is in the
background the only Dart event is the rest's natural end, and that must not
stop or cancel anything (see 4.4).

### 4.2 `RestTimerService` (Kotlin, `android/app/src/main/kotlin/com/mohager/azm/`)

Manifest (minSdk is 26, `build.gradle.kts:36`). `FOREGROUND_SERVICE` and
`WAKE_LOCK` are already merged in (WorkManager, `AndroidManifest.xml:25-29`);
they are declared explicitly now because this code uses them. New:
`FOREGROUND_SERVICE_SPECIAL_USE`.

```xml
<uses-permission android:name="android.permission.FOREGROUND_SERVICE"/>
<uses-permission android:name="android.permission.FOREGROUND_SERVICE_SPECIAL_USE"/>
<uses-permission android:name="android.permission.WAKE_LOCK"/>
<service android:name=".RestTimerService" android:exported="false"
         android:foregroundServiceType="specialUse">
  <property android:name="android.app.PROPERTY_SPECIAL_USE_FGS_SUBTYPE"
            android:value="Workout rest timer: counts down the rest the member started between sets and rings when it ends while the phone is locked."/>
</service>
```

`onStartCommand` (every call, including an update):

- `ServiceCompat.startForeground(this, 2, running, FOREGROUND_SERVICE_TYPE_SPECIAL_USE)`
  in try/catch (every `startForegroundService` must be followed by
  `startForeground`, or Android throws or ANRs). On failure: report
  `refused`, `stopSelf()`, return.
- "Running" notification, id 2, channel `rest_running`: ongoing, small icon
  `ic_stat_rest`, color from the arm call, text `runningText` (localized,
  from Dart), a system-drawn countdown (`setUsesChronometer(true)`,
  `setChronometerCountDown(true)`, `setWhen(endsAt)`),
  `setForegroundServiceBehavior(FOREGROUND_SERVICE_IMMEDIATE)` (Android 12+
  otherwise delays it up to 10 s), tap → opens the app (4.3). On Android
  13+ the member can swipe it away; the service keeps running (documented).
- Wake lock: one `PARTIAL_WAKE_LOCK`, `setReferenceCounted(false)`,
  (re)acquired with timeout `endsAt − now + 10 s` on every start.
- Timer: `Handler.postDelayed` for `endsAt − now`, replacing any earlier
  one. When it fires, re-check `SystemClock.elapsedRealtime()` against the
  target computed at start; if early (CPU slept despite the wake lock),
  post again for the rest.
- `START_NOT_STICKY`; not `stopWithTask`: swiping the app away keeps the
  service (unless the maker kills the process, section 2).

At the end: post "Rest over", id 1 (`NotificationRestAlarm.notificationId`,
so Dart's `cancel()` clears it like today), channel `rest_over`, title and
body from the arm call, color, `CATEGORY_ALARM`, `PRIORITY_MAX`,
`VISIBILITY_PUBLIC`, `setAutoCancel(true)`, tap → opens the app. Then
`stopForeground(STOP_FOREGROUND_REMOVE)`, `stopSelf()`, release the wake
lock. `onDestroy` always releases the wake lock and the timer. A stop that
arrives after posting changes nothing.

### 4.3 Channels have one owner

Notification channels can't change after creation. Dart creates both,
through flutter_local_notifications' `createNotificationChannel`, on the
first `arm` (in front, so names are localized and before any background):
`rest_over` with exactly today's settings (importance max, sound on,
vibration pattern `LocalNotifications.vibrationPattern`
`[0,400,200,400,200,600]`, public on the lock screen), and `rest_running`
(importance low: no sound, no pop-up; name from l10n). The service only
uses them; a missing channel is reported, never created natively. A test
pins both channels' settings.

### 4.4 Dart side

- `lib/core/notifications/rest_timer_channel.dart` (new), following the
  existing wrappers (`ChannelScreenAwake`, `StrongVibration`): interface
  `RestTimer` + `ChannelRestTimer` with `static const channel`
  (`azm/rest_timer`), catching `PlatformException` /
  `MissingPluginException`; a `refused` stream. Non-Android: does nothing.
- `RestAlarmSync` on Android (injected `RestTimer`, null elsewhere):
  - `arm`/`disarm` from `rest(...)` and `close()`, in front or not.
  - It no longer schedules the plugin alarm when the app leaves the screen
    (native does it); it schedules the plugin alarm only on `refused`
    (rest still ahead, app still away).
  - A rest that ends while the app is away (`rest(null)` at 0:00, or
    `_apply` seeing `at` passed) **does not call `cancel()`**: the service
    is posting "Rest over" at that moment.
  - `resumed` calls `cancel()` as today: it clears a shown "Rest over"
    (id 1) and any fallback alarm (plugin `cancel(1)` cancels both).
  - iOS path unchanged (`scheduleInFront`).
- `NotificationRestAlarm`: `askOnce()` and `status()` on Android stop
  using `canRingOnTime()`: notifications allowed → `allowed` / `on`.
  `needsOnTime` / `late` remain only for the fallback (doc comments in
  `rest_alarm.dart` updated); the "late" sheet is no longer shown on
  Android. Existing tests in `notification_rest_alarm_test.dart` updated.
- `NotificationRestAlarm.openedApp()` = plugin launch details **or**
  `RestTimer.openedFromRest()` (cold start). Bootstrap stays as is.
- Warm start (the service keeps the process alive, so a tap usually lands
  on the running activity): `MainActivity.onNewIntent` calls `setIntent`
  and, when the boolean extra `azm.rest_over` is set, sends `opened` to
  Dart; `RestTimer.opened` stream → `appRouter.go(AppRoutes.workout)`
  (wired next to `openWorkoutFromRestAlarm` in `bootstrap.dart`). Only
  this one boolean is read: a notification can't steer the app anywhere
  but `/workout`.
- l10n (en + ar): `restRunningText` ("Rest · {next}"),
  `restRunningChannel` ("Rest countdown").

### 4.5 Notifications off

The service runs even when notifications are denied (Android 13+), but
nothing shows. Dart only arms when `notificationsEnabled()` is true; the
"off" sheet stays as it is.

## 5. Edge cases

- Back in the app just before 0:00: `onResume` stops the service on the
  main thread before Dart resumes; the handler runs on the same thread, so
  it can't post after that. If the service posted at 0:00 and the member
  opens the app within 2 s (`ringWindow`), the chime may ring once more on
  screen: accepted (the member is looking at the phone).
- Rest over before the app leaves the screen: `onStop` starts nothing
  (end < now + 1 s).
- Clock change mid-rest: the timer uses elapsed time; the rest keeps its
  length.
- App swiped away mid-rest: rings (the service survives) on stock Android
  and Samsung; on makers that kill the process, nothing rings. Next launch:
  the first lifecycle update cancels (`_scheduled = _unknown`), as today.
- Deep Doze ignores wake locks
  ([Doze](https://developer.android.com/training/monitoring-device-state/doze-standby))
  but needs the phone still with the screen off for a long time; a rest
  (≤ 10 min) starts right after use. Light Doze doesn't ignore wake locks.

## 6. Store, privacy, security

- Play Console → App content → Foreground service permissions: declare
  `specialUse`, description "Workout rest timer that rings when the rest
  between sets ends while the phone is locked", plus a short screen
  recording (start a rest, lock, countdown on the lock screen, "Rest
  over"). Added to `store/play_app_content.json` and `docs/release.md` →
  One-time setup, done by the owner before this release goes to review.
- No new data, nothing leaves the phone: privacy policy unchanged.
- `docs/security.md`: the WorkManager paragraph is updated (WAKE_LOCK and
  FOREGROUND_SERVICE now used by the app too) and the service added.
- `test/security/platform_config_test.dart`: the service is
  `exported="false"`, type `specialUse` with the subtype property, no
  other FGS type or `FOREGROUND_SERVICE_*` permission, launcher still the
  only exported activity, the tap reads only the `azm.rest_over` boolean.

## 7. Tests

- `rest_timer_channel_test.dart`: method names and arguments, false/no-op
  on `PlatformException` / `MissingPluginException`, non-Android no-op,
  `refused` and `opened` streams.
- `rest_alarm_sync_test.dart` (extended): Android arms/disarms on rest
  changes in front; leaving the screen schedules no plugin alarm; a rest
  ending in the background calls no `cancel`; `refused` → plugin
  schedule; `resumed` → `cancel`; iOS group unchanged.
- `notification_rest_alarm_test.dart` (updated): Android `askOnce` /
  `status` without exact alarms → `allowed` / `on`; `openedApp` with the
  native flag; channels created once with pinned settings.
- `bootstrap` test: `opened` → `/workout`.
- `platform_config_test.dart`: section 6 cases.
- Kotlin has no unit-test harness here; kept small and covered by the
  manual test (owner's phone, Android 14+, "Alarms & reminders" off):
  90 s rest + lock → lock-screen countdown → "Rest over" at 0:00 (±1 s)
  with sound and vibration; +15 s then lock; back mid-rest (countdown
  gone, chime on screen); swipe the app away mid-rest; tap "Rest over"
  (cold and warm) → workout screen; pull the shade down in the app (no
  countdown appears).

## 8. Analytics

- `rest_alarm_service` `{started: bool}` per rest that leaves the screen
  (false = refused → fallback), no personal data.
- `rest_alarm_answered` / `rest_alarm_reminded` get `mode: 'service'` on
  Android from this version, since `on_time` / `status` change meaning.

## 9. Rollout

No flag: the fallback is today's behaviour. `docs/features/workout.md`,
`docs/security.md`, `docs/release.md` and `store/play_app_content.json`
updated in the same PR.

## 10. Review log (v1 → v2)

Design review: Dart cancelling at the rest's natural end (fixed in 4.4);
refusals only visible inside the service and `startForeground` needed on
every start (4.2, 4.1.5); start/stop moved to native `onStop`/`onResume`
(4.1); warm-start taps (4.4); swipe-away specified once (2, 5); channel
ownership (4.3); wake-lock reference counting and timer drift (4.2);
`FOREGROUND_SERVICE_IMMEDIATE` (4.2); plan B (3); analytics meaning (8).
Codebase review: minSdk 26; only one new permission; a changed rest is
an update, not stop + start; `askOnce` too; reuse the channel-wrapper
pattern; localized running text; `rest_timer` stays a dead channel id,
the method channel is `azm/rest_timer`.
