# Rest over on Android: a foreground service while a rest runs

Status: draft for review (2026-12-07). Owner approval needed before code.

## 1. Problem

"Rest over" doesn't ring on Android with the app in the background or the
phone locked. Cause, from the app's own analytics (PostHog
`rest_alarm_answered`, 2026-11-23 → 2026-12-07): every real Android phone
(Samsung SM-A556B Android 16, OPPO, TECNO, HONOR, Infinix, Samsung A12)
answered `on_time: false`, i.e. "Alarms & reminders"
(`SCHEDULE_EXACT_ALARM`) is off. It is off by default for new installs on
Android 14+ ([Schedule exact alarms are denied by default](https://developer.android.com/about/versions/14/changes/schedule-exact-alarms)),
and members dismiss the "late" sheet. Without it the app schedules an
inexact alarm (`inexactAllowWhileIdle`), which Android delivers "within one
hour of the supplied trigger time" and can delay by at least 10 minutes on
Android 12+ ([Schedule alarms](https://developer.android.com/develop/background-work/services/alarms)).
A 90-second rest ringing 10+ minutes late looks like "nothing happened".

The plugin setup itself is correct (receiver, icon kept by `keep.xml`,
desugaring) — checked against flutter_local_notifications 23.0.4's README
on 2026-12-07.

## 2. Goal / non-goals

Goal: on Android, "Rest over" rings within ~1 s of the rest's end with the
app in the background or the phone locked, **with no special permission**
(no "Alarms & reminders"), for rests of 0–600 s (`PlanLimits.maxRest`).

Non-goals: iOS (unchanged: scheduled at rest start, time-sensitive); the
on-screen chime (unchanged); OEM task killers beyond what a foreground
service already survives (dontkillmyapp.com stays the answer); a rest
surviving a reboot or "Force stop".

## 3. Options considered (docs read 2026-12-07)

| Option | Verdict |
|---|---|
| Exact alarm via `SCHEDULE_EXACT_ALARM` (today) | Off for everyone we can see; a settings page, not a dialog. |
| `USE_EXACT_ALARM` (auto-granted) | Google Play allows it only when exact timing is the app's core function (alarm, timer, calendar). A gym tracker risks rejection. |
| FGS type `shortService` | No permission, but "about 3 minutes" and can't be extended from the background ([FGS timeouts](https://developer.android.com/develop/background-work/services/fgs/timeout)); rests go to 10 min. |
| FGS type `health` | Intended for "apps in the fitness category such as exercise trackers", but on Android 14+ needs a runtime permission it would only be asked for to run a timer (`ACTIVITY_RECOGNITION` "Physical activity", or body sensors) ([FGS types](https://developer.android.com/develop/background-work/services/fgs/service-types)). A second prompt to dismiss = the same failure. |
| **FGS type `specialUse`** (chosen) | `FOREGROUND_SERVICE_SPECIAL_USE` is a normal (install-time) permission, no runtime prompt, no timeout. The use case is reviewed in the Play Console (declaration + video). |

Open for the owner: `specialUse` (no prompt, Play review of the stated use)
vs `health` (the "official" fitness type, one extra "Physical activity"
prompt). This spec assumes `specialUse`.

## 4. Design

### 4.1 When the service runs

Same moment the alarm is scheduled today on Android: the rest is running
**and** the app leaves the screen (`RestAlarmSync._apply`, any lifecycle
state but `resumed`). Android allows starting a foreground service when
"your app transitions from a user-visible state, such as an activity"
([Restrictions on starting a FGS from the background](https://developer.android.com/develop/background-work/services/fgs/restrictions-bg-start));
the call goes out on `inactive` (onPause), while the activity is still
visible. Nothing shows while the member is in the app (no notification
over the workout screen), as today.

It stops when: the rest ends and "Rest over" is posted; the member comes
back (`resumed` → `cancel`); the rest changes (+15 s, skip, set logged /
edited / deleted → `cancel` then `schedule` again, which updates the running
service instead of restarting it); the workout ends or is discarded; the
app's task is removed (`onTimeout`/`onTaskRemoved` are not used to keep it:
see 4.4).

If the start is refused (`ForegroundServiceStartNotAllowedException`, or any
other error) the app falls back to today's path (exact alarm when allowed,
else inexact) and reports the error to monitoring. So the change can only
make things better.

### 4.2 Native side (`android/app/src/main/kotlin/com/mohager/azm/`)

`RestTimerService : Service`, declared:

```xml
<uses-permission android:name="android.permission.FOREGROUND_SERVICE"/>
<uses-permission android:name="android.permission.FOREGROUND_SERVICE_SPECIAL_USE"/>
<uses-permission android:name="android.permission.WAKE_LOCK"/>
<service android:name=".RestTimerService" android:exported="false"
         android:foregroundServiceType="specialUse">
  <property android:name="android.app.PROPERTY_SPECIAL_USE_FGS_SUBTYPE"
            android:value="Workout rest timer: counts down the rest the member started between sets and rings when it ends, while the phone is locked."/>
</service>
```

- Start (`ACTION_START`, extras: `endsAtEpochMs`, `title`, `body`,
  `channelName`): `startForeground(2, running, FOREGROUND_SERVICE_TYPE_SPECIAL_USE)`
  (`ServiceCompat.startForeground`, the type argument on API 29+).
  - "Running" notification, id 2, channel `rest_running` (importance LOW:
    no sound, no pop-up), ongoing, small icon `ic_stat_rest`, text "Rest ·
    <body>", a system-drawn countdown (`setUsesChronometer(true)`,
    `setChronometerCountDown(true)`, `setWhen(endsAt)`; API 24+ = our
    minSdk), tap → opens the app (4.3).
  - A `PARTIAL_WAKE_LOCK` with a timeout of `endsAt − now + 10 s` (never
    held longer than the rest), so the CPU doesn't sleep through the end.
  - `Handler.postAtTime` for `endsAt` (uptime clock, adjusted from wall
    clock once at start).
  - A second START while running replaces endsAt/text (no new
    `startForeground` call needed; the notification is updated).
- At `endsAt`: post "Rest over" — id 1 (`NotificationRestAlarm.notificationId`,
  so `cancel()` from Dart still clears it), channel `rest_over` (the same
  one flutter_local_notifications creates: importance max, alarm category,
  vibration pattern; created by the service too if missing, with the same
  settings), `title`/`body` as passed, `setCategory(CATEGORY_ALARM)`,
  `setAutoCancel(true)`, tap → opens the app (4.3). Then
  `stopForeground(STOP_FOREGROUND_REMOVE)`, `stopSelf()`, release the wake
  lock.
- `ACTION_STOP`: remove handler callback, release wake lock, stop. Idempotent.
- `onDestroy`: always releases the wake lock and the handler callback.
- No `START_STICKY` (`START_NOT_STICKY`): a killed rest isn't resumed.

Channel `rest_timer` (`azm/rest_timer`, set in `MainActivity`):
`start(map) → bool` (false + message when refused, never throws to Dart
beyond a `PlatformException` the Dart side catches), `stop() → void`,
`openedFromRest() → bool` (4.3).

### 4.3 Opening the app from the notifications

Both notifications open `MainActivity` (`PendingIntent.FLAG_IMMUTABLE`,
explicit component) with one boolean extra `azm.rest_over`. Today
`bootstrap.openWorkoutFromRestAlarm` routes to `/workout` when
`RestAlarm.openedApp()` is true (flutter_local_notifications launch
details). It becomes: plugin launch details **or** `openedFromRest()`
(reads and clears the extra in `MainActivity`; `onNewIntent` too, for a
warm start). No payload, no data from the intent beyond that boolean: a
notification still can't steer the app anywhere but `/workout`.

### 4.4 Dart side

- `lib/core/notifications/rest_timer_channel.dart` (new): `RestTimerChannel`
  wrapping `azm/rest_timer`; Android only (other platforms: `start` → false).
  Errors are caught and returned as false.
- `NotificationRestAlarm.schedule` on Android: `channel.start(...)`; true →
  done (no plugin alarm); false → today's `_notifications.schedule(...)`.
  `cancel()`: `channel.stop()` **and** `_notifications.cancel(1)` (whichever
  path ran). iOS unchanged.
- `RestAlarmStatus.late` / "Alarms & reminders": no longer needed for
  on-time rings. `status()` on Android answers `on` when notifications are
  allowed. The "late" sheet and `openOnTimeSettings` stay in code only as
  the fallback's prompt when the service could not start in the last rest
  (stored flag `rest_alarm.service_failed`), so members aren't asked for a
  settings page they no longer need.
- Manifest: `SCHEDULE_EXACT_ALARM` stays (the fallback uses it when the
  member already granted it). No new runtime permission.

### 4.5 Notifications permission

A foreground service runs even when notifications are denied (Android 13+),
but then neither the countdown nor "Rest over" shows. The "off" sheet
(notifications off) stays as it is. The service is only started when
`notificationsEnabled()` is true; otherwise nothing is started (as today
nothing useful is scheduled).

## 5. Edge cases

- Rest already over when the app leaves the screen: nothing starts (today's
  `wanted.at.isAfter(now)` check).
- Clock change during a rest: the handler uses the uptime clock, so the
  rest still lasts its length; the "Rest over" time may differ from the
  wall-clock end by the change (acceptable).
- Back in the app 1 s before the end: `resumed` stops the service; the
  on-screen chime rings at 0:00 as today. No double ring: the service only
  posts at `endsAt` and is stopped first.
- App swiped away from recents mid-rest: the service keeps running (not
  `stopWithTask`) and rings; tapping opens the app fresh → `/workout`.
- Force stop / reboot: nothing rings (documented non-goal).
- Deep Doze ignores wake locks ([Doze](https://developer.android.com/training/monitoring-device-state/doze-standby)),
  but it needs the phone stationary with the screen off for a long time;
  a rest (≤ 10 min) starts right after the member used the phone. Light
  Doze (Android 7+) defers jobs and network, not wake locks.
- OEMs that kill background apps (Xiaomi, Huawei…): a foreground service is
  the most that an app can do without asking for battery exemptions
  (which Play restricts).

## 6. Store, privacy, security

- Play Console → App content → Foreground service permissions: declare
  `specialUse`, description "Workout rest timer that rings when the rest
  between sets ends while the phone is locked", and a short screen
  recording (start a rest, lock the phone, countdown on the lock screen,
  "Rest over"). Added to `store/play_app_content.json` and
  `docs/release.md` → One-time setup (owner does this once, before the
  release with this change goes to review).
- No new data, nothing leaves the phone: privacy policy unchanged.
- Security tests (`test/security/platform_config_test.dart`): the service
  is `exported="false"`, type `specialUse` with the subtype property, only
  the three permissions above are new, the launcher stays the only
  exported activity, and the notification tap only reads the boolean extra.

## 7. Tests

- Dart unit: `RestTimerChannel` (method names, arguments, false on
  `PlatformException`/`MissingPluginException`, non-Android → false);
  `NotificationRestAlarm` (Android: service started → no plugin schedule;
  refused → plugin schedule; cancel stops both; status `on` without exact
  alarms; iOS unchanged); `openWorkoutFromRestAlarm` with `openedFromRest`.
- Existing `rest_alarm_sync_test` keeps passing (the interface doesn't
  change).
- `platform_config_test` cases above.
- Kotlin: no unit-test harness in the project; covered by the manual test
  below and kept small.
- Manual (owner's phone, Android 14+, "Alarms & reminders" off): start a
  90 s rest, lock the phone → countdown on the lock screen → "Rest over"
  with sound and vibration at 0:00 (±1 s); +15 s then lock; back in the app
  mid-rest (countdown disappears, chime rings on screen); swipe the app
  away mid-rest; tap "Rest over" → workout screen.

## 8. Analytics

`rest_alarm_service` `{started: bool}` once per rest that leaves the screen
(no personal data), so the fallback rate is visible in PostHog.

## 9. Rollout

Behind no flag: the fallback is today's behaviour. Feature doc
(`docs/features/workout.md`) and `docs/security.md` updated in the same PR.
