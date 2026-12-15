import 'dart:async';

import 'package:flutter/foundation.dart' show immutable;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:gym_tracker/core/analytics/analytics.dart';
import 'package:gym_tracker/core/di/dependencies.dart';
import 'package:gym_tracker/core/feature_flags/feature_flags.dart';
import 'package:gym_tracker/core/push/push_service.dart';
import 'package:gym_tracker/features/gym/presentation/gym_providers.dart';

/// Whether the news list offers "Get gym news as notifications"
/// (`Flags.gymPush`). Starts from the answer kept on the phone (no flicker),
/// then asks PostHog once and remembers what it said. Off when the flag
/// service has no value.
final gymPushEnabledProvider = NotifierProvider<GymPushFlag, bool>(
  GymPushFlag.new,
);

class GymPushFlag extends Notifier<bool> {
  @override
  bool build() {
    unawaited(_refresh());
    return Dependencies.flagCache.read(Flags.gymPush) ?? false;
  }

  Future<void> _refresh() async {
    final bool enabled;
    try {
      enabled = await FeatureFlags.isEnabled(Flags.gymPush);
    } on Object {
      return; // Keep the last known answer.
    }
    if (!ref.mounted) return;
    await Dependencies.flagCache.write(Flags.gymPush, value: enabled);
    if (ref.mounted && state != enabled) state = enabled;
  }
}

/// What the person was told after the last try.
enum NewsPushNotice { denied, failed }

@immutable
class NewsPushState {
  const new({this.enabled, this.busy = false, this.notice});

  /// Null until the phone has been asked.
  final bool? enabled;
  final bool busy;
  final NewsPushNotice? notice;

  NewsPushState copyWith({
    bool? enabled,
    bool? busy,
    NewsPushNotice? notice,
    bool clearNotice = false,
  }) => NewsPushState(
    enabled: enabled ?? this.enabled,
    busy: busy ?? this.busy,
    notice: clearNotice ? null : notice ?? this.notice,
  );
}

/// The offer on the news list and the "Notifications on" line. Hidden (the
/// view shows nothing) when push is not available in this build or on this
/// phone, and the offer needs the flag; an already-on phone always gets the
/// way to turn it off.
final NotifierProvider<NewsPushController, NewsPushState>
newsPushControllerProvider =
    NotifierProvider.autoDispose<NewsPushController, NewsPushState>(
      NewsPushController.new,
    );

class NewsPushController extends Notifier<NewsPushState> {
  PushService get _service => ref.read(pushServiceProvider);

  @override
  NewsPushState build() {
    unawaited(_load());
    return const NewsPushState();
  }

  Future<void> _load() async {
    final bool on;
    try {
      on = await _service.isEnabled();
    } on Object {
      return;
    }
    if (ref.mounted) state = state.copyWith(enabled: on);
  }

  /// Turns notifications on; [lang] is `en` or `ar`.
  Future<void> enable({required String lang}) async {
    if (state.busy) return;
    state = state.copyWith(busy: true, clearNotice: true);
    PushEnableResult result;
    try {
      result = await _service.enable(lang: lang);
    } on Object {
      result = PushEnableResult.failed;
    }
    if (!ref.mounted) return;
    switch (result) {
      case PushEnableResult.enabled:
        unawaited(Analytics.capture('push_enabled'));
        state = const NewsPushState(enabled: true);
      case PushEnableResult.denied:
        unawaited(
          Analytics.capture('push_enable_failed', {'reason': 'denied'}),
        );
        state = const NewsPushState(
          enabled: false,
          notice: NewsPushNotice.denied,
        );
      case PushEnableResult.unavailable:
      case PushEnableResult.failed:
        unawaited(
          Analytics.capture('push_enable_failed', {'reason': 'failed'}),
        );
        state = const NewsPushState(
          enabled: false,
          notice: NewsPushNotice.failed,
        );
    }
  }

  Future<void> disable() async {
    if (state.busy) return;
    state = state.copyWith(busy: true, clearNotice: true);
    try {
      await _service.disable();
    } on Object {
      // The phone unregisters first; the server drops a dead id by itself.
    }
    if (!ref.mounted) return;
    unawaited(Analytics.capture('push_disabled'));
    state = const NewsPushState(enabled: false);
  }
}
