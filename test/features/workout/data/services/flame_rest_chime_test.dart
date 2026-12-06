import 'package:flame_audio/flame_audio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:gym_tracker/core/haptics/strong_vibration.dart';
import 'package:gym_tracker/features/workout/data/services/flame_rest_chime.dart';
import 'package:mocktail/mocktail.dart';

void main() {
  test('rings (vibrates) even when the sound failed to load', () async {
    var buzzed = 0;
    TestWidgetsFlutterBinding.ensureInitialized();
    final chime = FlameRestChime(
      vibration: _CountingVibration(() => buzzed++),
      createPool: () => Future.error('no audio here'),
    );
    await chime.load();
    await chime.load(); // memoized: one attempt
    await chime.ring();
    expect(buzzed, 1);
  });

  test(
    'loads the sound at the first ring only, then plays it each time',
    () async {
      TestWidgetsFlutterBinding.ensureInitialized();
      final pool = _MockPool();
      when(pool.start).thenAnswer((_) async => () async {});
      var created = 0;
      var buzzed = 0;
      final chime = FlameRestChime(
        vibration: _CountingVibration(() => buzzed++),
        createPool: () async {
          created++;
          return pool;
        },
      );
      expect(created, 0); // nothing at app start
      await chime.ring();
      await chime.ring();
      expect(created, 1);
      verify(pool.start).called(2);
      expect(buzzed, 2);
    },
  );

  test('after dispose it stays quiet', () async {
    var buzzed = 0;
    TestWidgetsFlutterBinding.ensureInitialized();
    final chime = FlameRestChime(
      vibration: _CountingVibration(() => buzzed++),
      createPool: () => Future.error('no audio here'),
    );
    await chime.dispose();
    await chime.ring();
    expect(buzzed, 0);
  });
}

class _CountingVibration implements StrongVibration {
  new(this.onBuzz);

  final void Function() onBuzz;

  @override
  Future<void> buzz() async => onBuzz();

  @override
  Future<void> Function(Duration) get wait => Future<void>.delayed;
}

class _MockPool extends Mock implements AudioPool;
