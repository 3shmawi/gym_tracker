import 'package:gym_tracker/features/workout/domain/services/rest_chime.dart';

/// Counts what the app asked of the on-screen chime.
class FakeRestChime implements RestChime {
  int loads = 0;
  int rings = 0;
  bool disposed = false;

  @override
  Future<void> load() async => loads++;

  @override
  Future<void> ring() async => rings++;

  @override
  Future<void> dispose() async => disposed = true;
}
