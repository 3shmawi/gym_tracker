import 'dart:async';

import 'package:flutter/foundation.dart'
    show TargetPlatform, defaultTargetPlatform;
import 'package:flutter/widgets.dart' show AppLifecycleState;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:gym_tracker/core/analytics/analytics.dart';
import 'package:gym_tracker/core/di/dependencies.dart';
import 'package:gym_tracker/core/monitoring/monitoring.dart';
import 'package:gym_tracker/core/notifications/rest_timer_channel.dart';
import 'package:gym_tracker/core/theme/app_colors.dart';
import 'package:gym_tracker/features/workout/domain/services/rest_alarm.dart';
import 'package:gym_tracker/features/workout/domain/services/rest_chime.dart';
import 'package:gym_tracker/features/workout/presentation/next_workout_controller.dart';

/// Override in tests: `restAlarmProvider.overrideWithValue(fake)`.
final restAlarmProvider = Provider<RestAlarm>((ref) => Dependencies.restAlarm);

/// Override in tests: `restChimeProvider.overrideWithValue(fake)`.
final restChimeProvider = Provider<RestChime>((ref) {
  // Loads its sound at the first ring, not here (app start).
  final chime = Dependencies.restChime();
  ref.onDispose(() => unawaited(chime.dispose()));
  return chime;
});

/// What the first rest of a workout tells the member.
enum RestAlertPrompt {
  /// Nothing to say.
  none,

  /// Notifications are off: offer to turn them on.
  off,

  /// Android: "Alarms & reminders" is off, the alarm may be an hour late.
  late,
}

/// One for the whole app (`RestAlarmHost`): the rest follows the member
/// to any screen (the workout pill), so the alarm does too.
final restAlarmSyncProvider = Provider<RestAlarmSync>((ref) {
  // Android only, and only once start-up wired the real channel (widget
  // tests keep the plugin path).
  final timer = Dependencies.restTimer;
  final sync = RestAlarmSync(
    ref.watch(restAlarmProvider),
    ref.watch(restChimeProvider),
    now: ref.watch(clockProvider),
    scheduleInFront: defaultTargetPlatform == TargetPlatform.iOS,
    timer:
        defaultTargetPlatform == TargetPlatform.android && timer is! NoRestTimer
        ? timer
        : null,
  );
  ref.onDispose(() => unawaited(sync.close()));
  return sync;
});

/// Keeps the "Rest over" notification in step with the workout in
/// progress, from any screen: scheduled only while a rest is running
/// **and** the app is not in front (locked, in the background, app
/// switcher), removed as soon as the member is back, the rest changes
/// (+15 s, skip, a set logged, edited or deleted) or the workout is
/// finished or discarded. Leaving the workout screen keeps it (2026-11-10:
/// the workout pill shows the rest everywhere).
///
/// In front, the screen counts down itself, so nothing is scheduled; when
/// the rest runs out on screen (not skipped) it rings right away
/// ([RestChime.ring]: sound and strong vibration, no permission needed):
/// a vibration alone is easy to miss at the gym (field test 2026-11-03).
///
/// Android (a `RestTimer` set, docs/designs/rest_timer_service.md): the rest is
/// only *armed* natively while in front; `MainActivity` starts a foreground
/// service when the app leaves the screen, and that service posts "Rest
/// over". The plugin alarm is just the fallback when Android refuses the
/// service, and a rest that ends in the background never calls `cancel`
/// (the service is posting at that moment).
class RestAlarmSync {
  new(
    this._alarm,
    this._chime, {
    required DateTime Function() now,
    this.scheduleInFront = false,
    RestTimer? timer,
  }) : _clock = now,
       _timer = timer {
    _refusedSub = timer?.refused.listen((_) => _onRefused());
  }

  /// iOS: the notice is scheduled as soon as the rest starts, even with the
  /// app on screen. iOS suspends an app right after it leaves the screen,
  /// before the Dart → plugin call to schedule could reach the system
  /// (field test 2026-12-06: nothing rang with the phone locked). On screen
  /// the notice is silent and hidden (`LocalNotifications`), so the chime
  /// alone rings. Android keeps scheduling only in the background: its
  /// process isn't suspended, and a scheduled notice would pop up over the
  /// app.
  final bool scheduleInFront;

  final RestAlarm _alarm;
  final RestChime _chime;
  final DateTime Function() _clock;
  final RestTimer? _timer;
  StreamSubscription<void>? _refusedSub;

  bool _inBackground = false;

  /// Android: the activity is no longer visible (`hidden` / `paused`), so
  /// native has started, or tried to start, the service. `inactive` alone
  /// (shade, split screen, a dialog) starts nothing.
  bool _stopped = false;
  RestAlarmNotice? _wanted;

  /// Android: the rest native holds, and whether the channels were made.
  RestAlarmNotice? _armed;
  bool _channelsReady = false;

  /// Android: the rest the plugin alarm covers after a refusal.
  RestAlarmNotice? _fallback;
  DateTime? _reportedFor;

  /// What was last sent to the platform. Starts unknown: a notification
  /// from before the app was killed may still be waiting, so the first
  /// update always cancels or replaces it.
  Object? _scheduled = _unknown;
  static const _unknown = Object();
  bool _closed = false;

  /// Platform calls run one after another, in the order asked.
  Future<void> _queue = Future.value();

  /// Completes when every call asked so far has run (for tests).
  Future<void> get idle => _queue;

  /// The rest the screen shows now; null when not resting.
  void rest(RestAlarmNotice? notice) {
    final before = _wanted;
    _wanted = notice;
    if (notice == null && before != null && !_closed && !_inBackground) {
      // The screen ends a rest at 0:00 (it ticks every 250 ms). Skipped
      // early: not over yet. Over long ago: it rang in the background.
      final over = _clock().difference(before.at);
      if (!over.isNegative && over <= ringWindow) {
        _run(_chime.ring);
      }
    }
    _syncTimer();
    _apply();
  }

  /// The rest ran out while the app is in front but not on the workout
  /// screen (the pill shows it): ring now, the same sound as on screen.
  void ringInFront(RestAlarmNotice notice) {
    if (_closed || _inBackground) return;
    _run(_chime.ring);
  }

  /// How soon after the rest's end the screen must notice it to ring.
  static const ringWindow = Duration(seconds: 2);

  /// Any state but `resumed` counts as not in front: `inactive` comes
  /// first on iOS when the phone is locked or the app switcher opens, so
  /// the notification is scheduled before the app is suspended.
  void lifecycle(AppLifecycleState state) {
    _inBackground = state != AppLifecycleState.resumed;
    _stopped =
        state == AppLifecycleState.hidden ||
        state == AppLifecycleState.paused ||
        state == AppLifecycleState.detached;
    if (_timer != null && _inBackground && _scheduled == null) {
      // The service may post "Rest over": coming back must clear it.
      _scheduled = _unknown;
    }
    _syncTimer();
    _reportLeaving();
    _apply();
  }

  /// The screen is gone (closed or finished): nothing may ring.
  Future<void> close() {
    _closed = true;
    _wanted = null;
    _scheduled = _unknown;
    final timer = _timer;
    if (timer != null) {
      _armed = null;
      _run(timer.disarm);
      unawaited(_refusedSub?.cancel());
    }
    _apply();
    return _queue;
  }

  /// Android, in front only (the service never runs then): tells native
  /// which rest is running, or that none is.
  void _syncTimer() {
    final timer = _timer;
    final wanted = _wanted;
    if (timer == null || _closed || _stopped || wanted == _armed) return;
    _armed = wanted;
    if (wanted == null) {
      _run(timer.disarm);
      return;
    }
    final prepare = !_channelsReady;
    _channelsReady = true;
    _run(() async {
      if (prepare) await _alarm.prepareChannels(wanted);
      await timer.arm(
        endsAt: wanted.at,
        title: wanted.title,
        body: wanted.body,
        runningText: wanted.runningText,
        color: AppColors.notificationAccent.toARGB32(),
      );
    });
  }

  /// Once per rest that leaves the screen: native starts the service
  /// right then (a refusal is counted when it arrives).
  void _reportLeaving() {
    final wanted = _wanted;
    if (_timer == null ||
        _closed ||
        !_stopped ||
        wanted == null ||
        !wanted.at.isAfter(_clock()) ||
        _reportedFor == wanted.at) {
      return;
    }
    _reportedFor = wanted.at;
    unawaited(Analytics.capture('rest_alarm_service', {'started': true}));
  }

  /// Android refused the service while the app is away: the plugin alarm
  /// takes this rest (exact when allowed, else inexact).
  void _onRefused() {
    final wanted = _wanted;
    if (_closed ||
        !_inBackground ||
        wanted == null ||
        !wanted.at.isAfter(_clock())) {
      return;
    }
    _fallback = wanted;
    unawaited(Analytics.capture('rest_alarm_service', {'started': false}));
    _apply();
  }

  void _applyService() {
    if (_inBackground && !_closed) {
      // Away: only a refusal schedules; the rest ending cancels nothing.
      final fallback = _fallback;
      if (fallback == null || fallback == _scheduled) return;
      _scheduled = fallback;
      _run(() => _alarm.schedule(fallback));
      return;
    }
    _fallback = null;
    if (_scheduled == null) return;
    _scheduled = null;
    _run(_alarm.cancel);
  }

  void _apply() {
    if (_timer != null) return _applyService();
    final wanted = _wanted;
    final target =
        !_closed &&
            (_inBackground || scheduleInFront) &&
            wanted != null &&
            wanted.at.isAfter(_clock())
        ? wanted
        : null;
    if (target == _scheduled) return;
    _scheduled = target;
    _run(() => target == null ? _alarm.cancel() : _alarm.schedule(target));
  }

  /// The workout (by its start time) the member was last told about.
  DateTime? _promptedFor;

  /// The member's first rest of a workout. The very first time ever it asks
  /// the system for permission (a "no" is not nagged again in the same
  /// workout); at the first rest of every later workout it checks the phone
  /// live and says what is wrong, if anything: notifications off, or
  /// (Android) "Alarms & reminders" off.
  Future<RestAlertPrompt> firstRest({
    required DateTime workoutStartedAt,
  }) async {
    try {
      final access = await _alarm.askOnce();
      if (access != RestAlarmAccess.alreadyAsked) {
        unawaited(
          Analytics.capture('rest_alarm_answered', {
            'allowed': access != RestAlarmAccess.denied,
            'on_time': access == RestAlarmAccess.allowed,
            if (_timer != null) 'mode': 'service',
          }),
        );
        _promptedFor = workoutStartedAt;
        return access == RestAlarmAccess.needsOnTime
            ? RestAlertPrompt.late
            : RestAlertPrompt.none;
      }
      if (_promptedFor == workoutStartedAt) return RestAlertPrompt.none;
      final status = await _alarm.status();
      if (status == RestAlarmStatus.on) return RestAlertPrompt.none;
      _promptedFor = workoutStartedAt;
      unawaited(
        Analytics.capture('rest_alarm_reminded', {
          'status': status.name,
          if (_timer != null) 'mode': 'service',
        }),
      );
      return status == RestAlarmStatus.off
          ? RestAlertPrompt.off
          : RestAlertPrompt.late;
    } on Object catch (error, stackTrace) {
      unawaited(Monitoring.captureException(error, stackTrace));
      return RestAlertPrompt.none;
    }
  }

  /// The member said yes to the "off" sheet: system prompt, or the app's
  /// notification settings. Returns the status afterwards.
  Future<RestAlarmStatus> turnOn() async {
    try {
      final status = await _alarm.turnOn();
      unawaited(
        Analytics.capture('rest_alarm_turn_on', {'status': status.name}),
      );
      return status;
    } on Object catch (error, stackTrace) {
      unawaited(Monitoring.captureException(error, stackTrace));
      return RestAlarmStatus.off;
    }
  }

  /// Opens "Alarms & reminders" (Android); failures are reported only.
  Future<void> openOnTimeSettings() async {
    try {
      await _alarm.openOnTimeSettings();
    } on Object catch (error, stackTrace) {
      unawaited(Monitoring.captureException(error, stackTrace));
    }
  }

  /// Notifications never break the workout: failures are reported only.
  void _run(Future<void> Function() call) {
    _queue = _queue.then((_) async {
      try {
        await call();
      } on Object catch (error, stackTrace) {
        await Monitoring.captureException(error, stackTrace);
      }
    });
  }
}
