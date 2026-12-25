import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/misc.dart' show ProviderBase;
import 'package:gym_tracker/core/di/dependencies.dart';
import 'package:gym_tracker/core/router/link_guard.dart';
import 'package:gym_tracker/features/announcements/presentation/announcements_controller.dart';
import 'package:gym_tracker/features/announcements/presentation/announcements_providers.dart';
import 'package:gym_tracker/features/body/presentation/body_sync.dart';
import 'package:gym_tracker/features/gym/domain/entities/gym_role.dart';
import 'package:gym_tracker/features/gym/domain/entities/gym_signal.dart';
import 'package:gym_tracker/features/gym/domain/repositories/signal_source.dart';
import 'package:gym_tracker/features/gym/presentation/checkin_providers.dart';
import 'package:gym_tracker/features/gym/presentation/coach_fee_providers.dart';
import 'package:gym_tracker/features/gym/presentation/coaching_providers.dart';
import 'package:gym_tracker/features/gym/presentation/gym_providers.dart';
import 'package:gym_tracker/features/gym/presentation/gym_sync.dart';
import 'package:gym_tracker/features/gym/presentation/message_providers.dart';
import 'package:gym_tracker/features/gym_card/presentation/card_controller.dart';
import 'package:gym_tracker/features/gym_card/presentation/gym_card_providers.dart';
import 'package:gym_tracker/features/gym_requests/presentation/requests_controller.dart';
import 'package:gym_tracker/features/nutrition/presentation/nutrition_sync.dart';

/// Override in tests: `signalSourceProvider.overrideWithValue(fake)`.
final signalSourceProvider = Provider<SignalSource>(
  (ref) => Dependencies.signalSource,
);

/// Several signals of one kind within this time make one refresh.
final liveRefreshDebounceProvider = Provider<Duration>(
  (ref) => const Duration(seconds: 1),
);

/// The same for messages, which should show at once: short, but it still
/// folds a burst into one refresh.
final liveMessagesDebounceProvider = Provider<Duration>(
  (ref) => const Duration(milliseconds: 100),
);

final liveRefreshProvider = Provider<LiveRefresh>((ref) {
  final refresh = LiveRefresh(
    ref,
    debounce: ref.watch(liveRefreshDebounceProvider),
    debounceByKind: {
      GymSignal.messages: ref.watch(liveMessagesDebounceProvider),
    },
  );
  ref.onDispose(refresh.dispose);
  return refresh;
});

/// What each signal refreshes (docs/designs/realtime.md). Every refresh is
/// silent: the screen keeps what it shows until the answer arrives, and a
/// failure keeps it. A screen that is not open is not built for it: the
/// next time it opens it loads anyway.
class LiveRefresh {
  new(this._ref, {required this.debounce, this.debounceByKind = const {}});

  final Ref _ref;
  final Duration debounce;

  /// The kinds that do not wait [debounce].
  final Map<GymSignal, Duration> debounceByKind;
  final _timers = <GymSignal, Timer>{};

  void dispose() {
    for (final timer in _timers.values) {
      timer.cancel();
    }
    _timers.clear();
  }

  /// A signal arrived: refresh once, [debounce] (or the kind's own in
  /// [debounceByKind]) after the last of its kind.
  void onSignal(GymSignal signal) {
    _timers[signal]?.cancel();
    _timers[signal] = Timer(debounceByKind[signal] ?? debounce, () {
      _timers.remove(signal);
      _run(signal);
    });
  }

  void _run(GymSignal signal) {
    if (!_ref.mounted) return;
    switch (signal) {
      case GymSignal.card:
        _card();
      case GymSignal.requests:
        _requests();
      case GymSignal.news:
        _news();
        // The dot on Profile.
        if (_alive(unreadAnnouncementsProvider)) {
          _ref.invalidate(unreadAnnouncementsProvider);
        }
      case GymSignal.plan:
        // Queued with the member's own edits: never over one being saved.
        unawaited(_ref.read(gymSyncProvider).syncPlan());
      case GymSignal.members:
        if (_ref.read(accountSessionProvider).isSignedIn) {
          unawaited(_ref.read(gymControllerProvider.notifier).refresh());
        }
      case GymSignal.body:
        unawaited(_ref.read(bodySyncProvider).run());
      case GymSignal.checkins:
        _checkins();
      case GymSignal.messages:
        _messages();
      case GymSignal.fees:
        _fees();
      case GymSignal.nutrition:
        unawaited(_ref.read(nutritionSyncProvider).run());
    }
  }

  /// The app came back to the front, or a screen came back on top: the
  /// gym screens that are open ask again.
  void refreshScreens() {
    if (!_ref.mounted) return;
    _card();
    _requests();
    _news();
    _checkins();
    _messages();
    _fees();
  }

  // `Ref.exists` is the only way in this Riverpod to ask "is it open" without
  // building it; its replacement (`provider.exist`) is not released yet.
  // ignore: deprecated_member_use
  bool _alive(ProviderBase<Object?> provider) => _ref.exists(provider);

  void _card() {
    if (_alive(gymCardControllerProvider)) {
      unawaited(_ref.read(gymCardControllerProvider.notifier).refresh());
    }
  }

  void _requests() {
    if (_alive(myRequestsControllerProvider)) {
      unawaited(_ref.read(myRequestsControllerProvider.notifier).refresh());
    }
    // Profile → My coaches (a coach accepted or declined a join request).
    if (_alive(coachRequestsControllerProvider)) {
      unawaited(_ref.read(coachRequestsControllerProvider.notifier).refresh());
    }
  }

  /// A coach replied, or the window moved: the coach card's row and the
  /// check-in screen of the coach space the person is in read again.
  void _checkins() {
    // The memberships are read only when the person already has them open.
    if (!_alive(gymControllerProvider)) return;
    final coach = _ref.read(activeCoachMembershipProvider);
    if (coach == null) return;
    final state = checkinStateControllerProvider(coach.id);
    if (_alive(state)) unawaited(_ref.read(state.notifier).refresh());
    final page = checkinPageControllerProvider(coach.id);
    if (_alive(page)) unawaited(_ref.read(page.notifier).refresh());
  }

  /// The coach wrote or deleted a message: the thread that is open reads its
  /// newest page again (and tells the server it was read), and the unread
  /// badge of the coach card is asked again. The outbox is sent when the app
  /// comes back.
  void _messages() {
    if (!_alive(gymControllerProvider)) return;
    final memberships =
        _ref.read(gymControllerProvider).value?.memberships ?? const [];
    for (final m in memberships) {
      if (!m.gym.isCoach || m.role != GymRole.trainee) continue;
      final thread = threadControllerProvider(m.id);
      if (_alive(thread)) unawaited(_ref.read(thread.notifier).refresh());
      final unread = coachUnreadProvider(m.id);
      if (_alive(unread)) _ref.invalidate(unread);
    }
  }

  /// The coach recorded a date: the line on the coach card reads again.
  void _fees() {
    if (!_alive(gymControllerProvider)) return;
    final memberships =
        _ref.read(gymControllerProvider).value?.memberships ?? const [];
    for (final m in memberships) {
      if (!m.gym.isCoach || m.role != GymRole.trainee) continue;
      final fee = coachFeeProvider(m.id);
      if (_alive(fee)) _ref.invalidate(fee);
    }
  }

  void _news() {
    if (_alive(announcementsControllerProvider)) {
      unawaited(_ref.read(announcementsControllerProvider.notifier).refresh());
    }
  }
}

/// Listens to the server's signals while the app is in front and someone is
/// signed in; leaves in the background and on sign-out.
class LiveUpdates {
  new(this._source, LiveRefresh refresh) {
    _subscription = _source.signals.listen(refresh.onSignal);
  }

  final SignalSource _source;
  late final StreamSubscription<GymSignal> _subscription;

  bool _joined = false;
  Set<String> _gyms = const {};

  /// Joins when someone is signed in and the app is [foreground], leaves
  /// when not, and joins again when the gyms change. The same state twice
  /// does nothing.
  void update({
    required bool signedIn,
    required bool foreground,
    required Set<String> gymIds,
  }) {
    if (!signedIn || !foreground) {
      if (_joined) {
        _joined = false;
        _gyms = const {};
        unawaited(_source.leave());
      }
      return;
    }
    if (_joined && _gyms.length == gymIds.length && _gyms.containsAll(gymIds)) {
      return;
    }
    _joined = true;
    _gyms = Set.of(gymIds);
    unawaited(_source.join(gymIds: _gyms));
  }

  void dispose() {
    unawaited(_subscription.cancel());
    if (_joined) unawaited(_source.leave());
    _joined = false;
  }
}

final liveUpdatesProvider = Provider<LiveUpdates>((ref) {
  final updates = LiveUpdates(
    ref.watch(signalSourceProvider),
    ref.watch(liveRefreshProvider),
  );
  ref.onDispose(updates.dispose);
  return updates;
});

/// The gyms whose news signals matter: where the member trains now and
/// where their card is (the same one unless they are in several). Sorted and
/// joined so the provider only changes when the gyms do.
final liveGymKeyProvider = Provider<String>((ref) {
  final ids = <String>{
    ?ref.watch(activeMembershipProvider)?.gym.id,
    ?ref.watch(cardGymProvider)?.id,
  }.toList()..sort();
  return ids.join(',');
});

/// Starts [LiveUpdates] with the app's state: signed in, in front, the gyms.
/// Also refreshes the open gym screens when the app comes back.
class LiveUpdatesHost extends ConsumerStatefulWidget {
  const new({required this.child, super.key});

  final Widget child;

  @override
  ConsumerState<LiveUpdatesHost> createState() => _LiveUpdatesHostState();
}

class _LiveUpdatesHostState extends ConsumerState<LiveUpdatesHost>
    with WidgetsBindingObserver, IgnoresLinks {
  var _foreground = true;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    final state = WidgetsBinding.instance.lifecycleState;
    _foreground = state == null || _isForeground(state);
    WidgetsBinding.instance.addPostFrameCallback((_) => _apply());
  }

  static bool _isForeground(AppLifecycleState state) =>
      state == AppLifecycleState.resumed || state == AppLifecycleState.inactive;

  void _apply() {
    if (!mounted) return;
    final key = ref.read(liveGymKeyProvider);
    ref
        .read(liveUpdatesProvider)
        .update(
          signedIn: ref.read(accountSessionProvider).isSignedIn,
          foreground: _foreground,
          gymIds: key.isEmpty ? const {} : key.split(',').toSet(),
        );
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    final wasForeground = _foreground;
    _foreground = _isForeground(state);
    _apply();
    if (_foreground && !wasForeground) {
      ref.read(liveRefreshProvider).refreshScreens();
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    ref
      ..listen(accountSessionProvider.select((s) => s.isSignedIn), (_, _) {
        _apply();
      })
      ..listen(liveGymKeyProvider, (_, _) => _apply());
    return widget.child;
  }
}
