import 'dart:async';

import 'package:flame_audio/flame_audio.dart';
import 'package:gym_tracker/core/haptics/strong_vibration.dart';
import 'package:gym_tracker/core/monitoring/monitoring.dart';
import 'package:gym_tracker/features/move/data/datasources/flame_move_sounds.dart';
import 'package:gym_tracker/features/workout/domain/services/rest_chime.dart';

/// The "Rest over" chime (assets/audio/rest_over.wav, made by
/// scripts/move_sounds.py) through `flame_audio`, plus a strong vibration.
/// Mixes with music like the Move games sounds. If the sound can't load or
/// play, the vibration still comes.
class FlameRestChime implements RestChime {
  new({
    this.vibration = const StrongVibration(),
    Future<AudioPool> Function()? createPool,
  }) : _createPool =
           createPool ??
           (() => FlameAudio.createPool(
             file,
             maxPlayers: 1,
             audioContext: FlameMoveSounds.context,
           ));

  static const file = 'rest_over.wav';

  final StrongVibration vibration;
  final Future<AudioPool> Function() _createPool;

  AudioPool? _pool;
  Future<void>? _loading;
  bool _disposed = false;
  bool _reported = false;

  @override
  Future<void> load() => _loading ??= _load();

  Future<void> _load() async {
    try {
      final pool = await _createPool();
      if (_disposed) {
        unawaited(pool.dispose());
        return;
      }
      _pool = pool;
    } on Object catch (e, st) {
      _report(e, st);
    }
  }

  /// How long the first ring waits for the sound to load (it loads on the
  /// first ring, not at app start, so the audio session is left alone
  /// until a workout needs it).
  static const loadWait = Duration(seconds: 1);

  @override
  Future<void> ring() async {
    if (_disposed) return;
    final buzz = vibration.buzz();
    await load().timeout(loadWait, onTimeout: () {});
    final pool = _pool;
    if (pool != null && !_disposed) {
      unawaited(pool.start().then<void>((_) {}, onError: _report));
    }
    await buzz;
  }

  /// A sound that can't play is not worth more than one report.
  void _report(Object e, [StackTrace? st]) {
    if (_reported) return;
    _reported = true;
    unawaited(Monitoring.captureException(e, st ?? StackTrace.current));
  }

  @override
  Future<void> dispose() async {
    _disposed = true;
    final pool = _pool;
    _pool = null;
    await pool?.dispose();
  }
}
