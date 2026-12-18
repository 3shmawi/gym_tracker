import 'package:gym_tracker/features/gym/domain/entities/gym_signal.dart';

/// "Something changed" signals from the server (Supabase Realtime), for the
/// signed-in person and the gyms they are in. Only a hint to read again:
/// nothing depends on it, so every method here swallows its failures.
abstract interface class SignalSource {
  /// The signals as they arrive. A broadcast stream; never errors.
  Stream<GymSignal> get signals;

  /// Listens for the person's own signals and for the news of each gym in
  /// [gymIds] (ids that are not UUIDs are ignored). Replaces what was
  /// joined before; the same ids again change nothing. Never throws: when
  /// the server refuses or can't be reached, no signals come.
  Future<void> join({required Set<String> gymIds});

  /// Stops listening (background, sign-out). Never throws.
  Future<void> leave();
}

/// No server (widget tests, no Supabase values): no signals.
class NoSignalSource implements SignalSource {
  const new();

  @override
  Stream<GymSignal> get signals => const Stream.empty();

  @override
  Future<void> join({required Set<String> gymIds}) async {}

  @override
  Future<void> leave() async {}
}
