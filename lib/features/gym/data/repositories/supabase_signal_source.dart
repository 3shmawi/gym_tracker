import 'dart:async';

import 'package:gym_tracker/core/monitoring/monitoring.dart';
import 'package:gym_tracker/features/gym/domain/entities/gym_signal.dart';
import 'package:gym_tracker/features/gym/domain/repositories/signal_source.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

/// One joined channel. The seam for tests; [SupabaseSignalSource.on] wraps
/// Supabase Realtime.
abstract interface class SignalChannel {
  /// Starts listening. [onMessage] gets each broadcast as the client
  /// delivers it (`{type, event, payload}`); [onFailure] is called when the
  /// join is refused or times out.
  void listen(
    void Function(Map<String, Object?> message) onMessage,
    void Function() onFailure,
  );

  Future<void> close();
}

/// Opens a (private) channel for [topic].
typedef SignalChannelOpener = SignalChannel Function(String topic);

/// [SignalSource] on Supabase Realtime Broadcast from the database
/// (docs/designs/realtime.md): private channels `person:<person id>` and
/// `members:<gym id>`, event `changed`, payload `{kind}` only. The server
/// decides who may listen (RLS on `realtime.messages`).
///
/// Nothing here throws, and nothing from a message or a token is logged. A
/// channel the server keeps refusing is closed after [maxFailures] tries
/// (the next join tries again).
class SupabaseSignalSource implements SignalSource {
  new({required this.open, required this.personId, this.maxFailures = 3});

  /// Listens through [client]; the person id is read from `people` (own row
  /// by RLS) once per signed-in user.
  factory on(SupabaseClient client) {
    String? user;
    String? person;
    return SupabaseSignalSource(
      open: (topic) => _RealtimeChannel(client, topic),
      personId: () async {
        final uid = client.auth.currentUser?.id;
        if (uid == null) return null;
        if (uid == user && person != null) return person;
        final row = await client
            .from('people')
            .select('id')
            .eq('auth_user_id', uid)
            .maybeSingle();
        final id = row?['id'];
        user = uid;
        return person = id is String ? id : null;
      },
    );
  }

  static final _uuid = RegExp(
    r'^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$',
  );

  final SignalChannelOpener open;
  final Future<String?> Function() personId;
  final int maxFailures;

  final _controller = StreamController<GymSignal>.broadcast();
  final _channels = <String, SignalChannel>{};
  final _failures = <String, int>{};

  /// Joins and leaves run one after the other.
  Future<void> _queue = Future<void>.value();

  @override
  Stream<GymSignal> get signals => _controller.stream;

  /// The signal in a broadcast message `{event, payload: {kind}}`, or null
  /// for anything else (not a map, no kind, an unknown or oversized kind).
  static GymSignal? parse(Object? message) {
    if (message is! Map) return null;
    final payload = message['payload'];
    if (payload is! Map) return null;
    return GymSignal.fromKind(payload['kind']);
  }

  @override
  Future<void> join({required Set<String> gymIds}) =>
      _enqueue(() => _join(gymIds));

  @override
  Future<void> leave() => _enqueue(_closeAll);

  Future<void> _enqueue(Future<void> Function() job) {
    return _queue = _queue.then((_) => _guarded(job));
  }

  Future<void> _guarded(Future<void> Function() job) async {
    try {
      await job();
    } on Object catch (error, stackTrace) {
      // No ids, no tokens: only the error goes to monitoring.
      unawaited(Monitoring.captureException(error, stackTrace));
    }
  }

  Future<void> _join(Set<String> gymIds) async {
    final person = await personId();
    // No person: nobody is signed in, so there is nothing to listen to.
    if (person == null || !_uuid.hasMatch(person)) {
      await _closeAll();
      return;
    }
    final topics = <String>{
      'person:$person',
      for (final id in gymIds)
        if (_uuid.hasMatch(id)) 'members:$id',
    };
    // Only what changed: the same topics again is a no-op.
    for (final gone
        in _channels.keys.where((t) => !topics.contains(t)).toList()) {
      await _close(gone);
    }
    for (final topic in topics) {
      if (_channels.containsKey(topic)) continue;
      _failures[topic] = 0;
      final channel = open(topic);
      _channels[topic] = channel;
      channel.listen(_onMessage, () => _onFailure(topic, channel));
    }
  }

  void _onMessage(Map<String, Object?> message) {
    final signal = parse(message);
    if (signal != null && !_controller.isClosed) _controller.add(signal);
  }

  void _onFailure(String topic, SignalChannel channel) {
    final count = _failures[topic] = (_failures[topic] ?? 0) + 1;
    if (count >= maxFailures && identical(_channels[topic], channel)) {
      unawaited(_enqueue(() => _close(topic)));
    }
  }

  Future<void> _close(String topic) async {
    final channel = _channels.remove(topic);
    _failures.remove(topic);
    if (channel == null) return;
    try {
      await channel.close();
    } on Object catch (error, stackTrace) {
      unawaited(Monitoring.captureException(error, stackTrace));
    }
  }

  Future<void> _closeAll() async {
    for (final topic in _channels.keys.toList()) {
      await _close(topic);
    }
  }
}

/// A private Supabase Realtime channel. The client keeps its token current
/// (it sends a refreshed one to the open channels) and joins again after a
/// dropped connection.
class _RealtimeChannel implements SignalChannel {
  new(this._client, String topic)
    : _channel = _client.channel(
        topic,
        opts: const RealtimeChannelConfig(private: true),
      );

  final SupabaseClient _client;
  final RealtimeChannel _channel;

  @override
  void listen(
    void Function(Map<String, Object?> message) onMessage,
    void Function() onFailure,
  ) {
    _channel
        .onBroadcast(
          event: 'changed',
          callback: (message) => onMessage(Map<String, Object?>.of(message)),
        )
        .subscribe((status, _) {
          if (status == RealtimeSubscribeStatus.channelError ||
              status == RealtimeSubscribeStatus.timedOut) {
            onFailure();
          }
        });
  }

  @override
  Future<void> close() async {
    await _client.removeChannel(_channel);
  }
}
