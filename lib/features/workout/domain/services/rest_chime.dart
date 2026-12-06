/// Rings on screen when a rest runs out: a sound and a strong vibration.
/// Needs no notification permission. The sound mixes with the member's
/// music (on iOS the silent switch mutes the sound, the vibration still
/// comes). Wired in `core/di/dependencies.dart`.
abstract interface class RestChime {
  /// Prepares the sound; safe to call more than once.
  Future<void> load();

  /// Rings now. Never throws.
  Future<void> ring();

  Future<void> dispose();
}

/// Does nothing: before start-up has run, and in tests that don't care.
class SilentRestChime implements RestChime {
  const new();

  @override
  Future<void> load() async {}

  @override
  Future<void> ring() async {}

  @override
  Future<void> dispose() async {}
}
