import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/misc.dart'
    show AsyncNotifierProviderFamily, FutureProviderFamily, ProviderBase;
import 'package:gym_tracker/core/analytics/analytics.dart';
import 'package:gym_tracker/core/di/dependencies.dart';
import 'package:gym_tracker/core/network/app_failure.dart';
import 'package:gym_tracker/core/network/result.dart';
import 'package:gym_tracker/features/gym/domain/entities/coach_message.dart';
import 'package:gym_tracker/features/gym/domain/entities/membership.dart';
import 'package:gym_tracker/features/gym/domain/repositories/coach_messages_repository.dart';
import 'package:gym_tracker/features/gym/domain/usecases/message_usecases.dart';
import 'package:gym_tracker/features/gym/presentation/checkin_providers.dart';
import 'package:gym_tracker/features/gym/presentation/gym_providers.dart';
import 'package:gym_tracker/features/gym/presentation/message_analytics.dart';
import 'package:meta/meta.dart';

/// Override in tests:
/// `coachMessagesRepositoryProvider.overrideWithValue(fake)`.
final coachMessagesRepositoryProvider = Provider<CoachMessagesRepository>(
  (ref) => Dependencies.coachMessagesRepository,
);

/// What the phone keeps of the threads (newest messages, outbox).
final coachMessageStoreProvider = Provider<CoachMessageStore>(
  (ref) => Dependencies.coachMessageStore,
);

/// The coach's messages the person has not read yet, for the coach card's
/// badge. A failure is "no badge" (the card reads `.value`). Read again on the
/// real-time `messages` signal, on resume and when a thread was read.
final FutureProviderFamily<int, String> coachUnreadProvider = FutureProvider
    .autoDispose
    .family<int, String>((ref, membershipId) async {
      final result = await LoadUnread(
        ref.read(coachMessagesRepositoryProvider),
      )(membershipId);
      switch (result) {
        case Success(:final value):
          return value;
        case Failed(:final failure):
          throw failure;
      }
    });

/// Sends what waits in the outbox (see [DrainOutbox]). One run at a time: a
/// request that comes while one is running makes the run go round once more
/// and gets the same answer.
final messageSyncProvider = Provider<MessageSync>(MessageSync.new);

class MessageSync {
  new(this._ref);

  final Ref _ref;
  Future<DrainResult>? _current;
  var _again = false;

  /// Sends the pending messages, oldest first; the threads that got a message
  /// are read again when they are open.
  Future<DrainResult> drain() {
    final running = _current;
    if (running != null) {
      _again = true;
      return running;
    }
    return _current = _run().whenComplete(() => _current = null);
  }

  Future<DrainResult> _run() async {
    final sent = <String, int>{};
    final failed = <String, MessageProblem>{};
    var stopped = false;
    do {
      _again = false;
      final result = await DrainOutbox(
        _ref.read(coachMessagesRepositoryProvider),
        _ref.read(coachMessageStoreProvider),
      )();
      result.sent.forEach((id, n) => sent[id] = (sent[id] ?? 0) + n);
      failed.addAll(result.failed);
      stopped = result.stopped;
      if (stopped) break;
    } while (_again);
    for (final problem in failed.values) {
      unawaited(
        Analytics.capture('message_failed', MessageAnalytics.failed(problem)),
      );
    }
    for (final id in sent.keys) {
      if (!_ref.mounted) break;
      // A thread that is not open loads by itself when it opens.
      if (_alive(threadControllerProvider(id))) {
        unawaited(_ref.read(threadControllerProvider(id).notifier).refresh());
      }
    }
    return DrainResult(sent: sent, failed: failed, stopped: stopped);
  }

  // See live_updates.dart: the only way in this Riverpod to ask "is it open"
  // without building it.
  // ignore: deprecated_member_use
  bool _alive(ProviderBase<Object?> provider) => _ref.exists(provider);
}

/// Everything the thread screen shows.
@immutable
class ThreadData {
  const new({
    this.messages = const [],
    this.outbox = const [],
    this.canSend = true,
    this.muted = false,
    this.more = false,
    this.loadingOlder = false,
    this.fromCache = false,
    this.otherReadAt,
  });

  /// Newest first: what the server has (or what the phone kept of it).
  final List<CoachMessage> messages;

  /// Oldest first: what waits to be sent, or could not be.
  final List<OutboxMessage> outbox;

  /// The composer shows. Unknown offline: then it is "the membership is
  /// active", and the server decides when the message goes.
  final bool canSend;

  /// The coach paused messages from this client.
  final bool muted;

  /// Older messages exist (a page of them is one call away).
  final bool more;
  final bool loadingOlder;

  /// What is shown came from the phone, the answer is still on its way.
  final bool fromCache;

  /// When the coach last read the thread.
  final DateTime? otherReadAt;

  bool get isEmpty => messages.isEmpty && outbox.isEmpty;

  ThreadData copyWith({
    List<CoachMessage>? messages,
    List<OutboxMessage>? outbox,
    bool? canSend,
    bool? muted,
    bool? more,
    bool? loadingOlder,
    bool? fromCache,
    DateTime? Function()? otherReadAt,
  }) => ThreadData(
    messages: messages ?? this.messages,
    outbox: outbox ?? this.outbox,
    canSend: canSend ?? this.canSend,
    muted: muted ?? this.muted,
    more: more ?? this.more,
    loadingOlder: loadingOlder ?? this.loadingOlder,
    fromCache: fromCache ?? this.fromCache,
    otherReadAt: otherReadAt == null ? this.otherReadAt : otherReadAt(),
  );

  @override
  String toString() =>
      'ThreadData(messages: ${messages.length}, outbox: ${outbox.length})';
}

/// The thread of one coach membership (the family argument). Shows what the
/// phone kept at once, then the server's newest page; sends through the outbox
/// (so offline works); a refresh keeps what is shown until the answer comes.
final AsyncNotifierProviderFamily<ThreadController, ThreadData, String>
threadControllerProvider = AsyncNotifierProvider.autoDispose
    .family<ThreadController, ThreadData, String>(
      ThreadController.new,
      retry: (_, _) => null,
    );

class ThreadController extends AsyncNotifier<ThreadData> {
  new(this.membershipId);

  final String membershipId;

  CoachMessagesRepository get _repo =>
      ref.read(coachMessagesRepositoryProvider);
  CoachMessageStore get _store => ref.read(coachMessageStoreProvider);
  LoadThread get _load => LoadThread(_repo, _store);

  /// Whether this phone still has the membership as active: the composer's
  /// answer while the server has not said.
  bool get _activeHere {
    final all = ref.read(gymControllerProvider).value?.memberships;
    for (final m in all ?? const <Membership>[]) {
      if (m.id == membershipId) return m.isActive;
    }
    return true;
  }

  Future<List<OutboxMessage>> _outbox() async {
    try {
      return await _store.outbox(membershipId: membershipId);
    } on Object {
      return const [];
    }
  }

  @override
  Future<ThreadData> build() async {
    final cached = await _load.cached(membershipId);
    final outbox = await _outbox();
    if (cached.isNotEmpty || outbox.isNotEmpty) {
      // Something to show at once; the server's page replaces it.
      unawaited(Future<void>.delayed(Duration.zero, _fromNetwork));
      return ThreadData(
        messages: cached,
        outbox: outbox,
        canSend: _activeHere,
        fromCache: true,
      );
    }
    final result = await _load(membershipId);
    switch (result) {
      case Success(:final value):
        unawaited(_afterLoad());
        return _merge(null, value, await _outbox());
      case Failed(:final failure):
        throw failure;
    }
  }

  Future<void>? _loading;
  var _loadAgain = false;

  /// One read of the newest page at a time: whatever is asked while one is in
  /// flight makes exactly one more after it, so an older answer never lands
  /// on top of a newer one and nothing asked for is lost.
  Future<void> _fromNetwork() {
    final running = _loading;
    if (running != null) {
      _loadAgain = true;
      return running;
    }
    return _loading = _loadUntilCurrent().whenComplete(() => _loading = null);
  }

  Future<void> _loadUntilCurrent() async {
    do {
      _loadAgain = false;
      await _loadNewest();
    } while (_loadAgain && ref.mounted);
  }

  Future<void> _loadNewest() async {
    if (!ref.mounted) return;
    final result = await _load(membershipId);
    if (!ref.mounted) return;
    final current = state.value;
    switch (result) {
      case Success(:final value):
        state = AsyncData(_merge(current, value, await _outbox()));
        unawaited(_afterLoad());
      case Failed():
        if (current != null) {
          state = AsyncData(current.copyWith(fromCache: false));
        }
    }
  }

  /// The newest page was read: tell the server, send what waits.
  Future<void> _afterLoad() async {
    if (!ref.mounted) return;
    unawaited(ref.read(messageSyncProvider).drain());
    final read = await _repo.markRead(membershipId);
    if (read is Success<void> && ref.mounted) {
      ref.invalidate(coachUnreadProvider(membershipId));
    }
  }

  /// [page] (the newest) over what is shown: older messages loaded before stay
  /// when the page does not reach them.
  ThreadData _merge(
    ThreadData? old,
    ThreadPage page,
    List<OutboxMessage> outbox,
  ) {
    var messages = page.messages;
    var more = page.more;
    if (old != null && page.more && page.messages.isNotEmpty) {
      final oldest = page.messages.last;
      final tail = [
        for (final m in old.messages)
          if (_isOlder(m, oldest)) m,
      ];
      if (tail.isNotEmpty) {
        messages = [...page.messages, ...tail];
        more = old.more;
      }
    }
    return ThreadData(
      messages: messages,
      outbox: outbox,
      canSend: page.canSend,
      muted: page.muted,
      more: more,
      otherReadAt: page.otherReadAt,
    );
  }

  static bool _isOlder(CoachMessage a, CoachMessage b) {
    final byTime = a.createdAt.compareTo(b.createdAt);
    return byTime < 0 || (byTime == 0 && a.id.compareTo(b.id) < 0);
  }

  /// Reads the newest page again (a signal, coming back, a send that went
  /// through). A failure keeps what is shown.
  Future<void> refresh() async {
    if (state.value == null) {
      ref.invalidateSelf();
      return;
    }
    await _fromNetwork();
  }

  /// Older messages, one page: the keyset is the oldest one shown. A failure
  /// is returned for a toast; nothing shown changes.
  Future<AppFailure?> loadOlder() async {
    final data = state.value;
    if (data == null || !data.more || data.loadingOlder) return null;
    final oldest = data.messages.lastOrNull;
    if (oldest == null) return null;
    state = AsyncData(data.copyWith(loadingOlder: true));
    final result = await _load(
      membershipId,
      before: (at: oldest.createdAt, id: oldest.id),
    );
    if (!ref.mounted) return null;
    final latest = state.value ?? data;
    switch (result) {
      case Success(:final value):
        final known = {for (final m in latest.messages) m.id};
        state = AsyncData(
          latest.copyWith(
            messages: [
              ...latest.messages,
              for (final m in value.messages)
                if (!known.contains(m.id)) m,
            ],
            more: value.more,
            loadingOlder: false,
          ),
        );
        return null;
      case Failed(:final failure):
        state = AsyncData(latest.copyWith(loadingOlder: false));
        return failure;
    }
  }

  /// Puts [text] in the outbox and sends it. Null when it was taken (sent, or
  /// waiting to be); the failure when it was not (a text the server would
  /// refuse, a store that does not work).
  Future<AppFailure?> send(String text) async {
    final queued = await SendMessage(_store)(membershipId, text);
    switch (queued) {
      case Failed(:final failure):
        return failure;
      case Success():
        final online = ref.read(checkinOnlineProvider).value ?? true;
        unawaited(
          Analytics.capture(
            'message_sent',
            MessageAnalytics.sent(queued: !online),
          ),
        );
        await _reloadOutbox();
        // The drain also reads the thread again when something went through:
        // the sent message then shows from the server's page.
        await ref.read(messageSyncProvider).drain();
        await _reloadOutbox();
        return null;
    }
  }

  Future<void> _reloadOutbox() async {
    final outbox = await _outbox();
    final data = state.value;
    if (ref.mounted && data != null) {
      state = AsyncData(data.copyWith(outbox: outbox));
    }
  }

  /// A message that failed waits again, and goes.
  Future<void> retry(String clientId) async {
    try {
      await _store.markPending(clientId);
    } on Object {
      return;
    }
    await _reloadOutbox();
    await ref.read(messageSyncProvider).drain();
    await _reloadOutbox();
  }

  /// A message that could not be sent is dropped.
  Future<void> discard(String clientId) async {
    try {
      await _store.remove(clientId);
    } on Object {
      // Still there; the person can try again.
    }
    await _reloadOutbox();
  }

  /// Deletes one of the person's own messages. Null on success.
  Future<AppFailure?> delete(CoachMessage message) async {
    final result = await DeleteMyMessage(_repo)(message.id);
    switch (result) {
      case Success():
        unawaited(Analytics.capture('message_deleted'));
        await refresh();
        return null;
      case Failed(:final failure):
        return failure;
    }
  }

  /// Reports a coach's message. Null on success.
  Future<AppFailure?> report(
    CoachMessage message,
    ReportReason reason,
    String? note,
  ) async {
    final result = await ReportMessage(_repo)(message.id, reason, note: note);
    switch (result) {
      case Success():
        unawaited(
          Analytics.capture(
            'message_reported',
            MessageAnalytics.reported(reason),
          ),
        );
        return null;
      case Failed(:final failure):
        return failure;
    }
  }
}
