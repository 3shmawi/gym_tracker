// Test data with long literals and many setup calls reads better as is.
// ignore_for_file: cascade_invocations

import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:gym_tracker/features/gym_card/data/prefs_gym_card_cache.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../fakes.dart';

void main() {
  late SharedPreferences prefs;
  late FakeReminders reminders;
  late PrefsGymCardCache cache;
  final savedAt = DateTime.utc(2026, 12, 14, 12);

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    prefs = await SharedPreferences.getInstance();
    reminders = FakeReminders();
    cache = PrefsGymCardCache(prefs, reminders: reminders);
  });

  test('writes and reads a card with its time', () async {
    await cache.write('gym-1', sampleCard(), savedAt: savedAt);
    final saved = await cache.read('gym-1');
    expect(saved?.card, sampleCard());
    expect(saved?.savedAt, savedAt);
  });

  test('one card per gym', () async {
    await cache.write('gym-1', sampleCard(), savedAt: savedAt);
    await cache.write('gym-2', sampleCard(name: 'Other'), savedAt: savedAt);
    expect((await cache.read('gym-1'))?.card.name, 'Ahmed Samir');
    expect((await cache.read('gym-2'))?.card.name, 'Other');
  });

  test('nothing saved is null', () async {
    expect(await cache.read('gym-1'), isNull);
  });

  test('clear forgets one gym', () async {
    await cache.write('gym-1', sampleCard(), savedAt: savedAt);
    await cache.write('gym-2', sampleCard(), savedAt: savedAt);
    await cache.clear('gym-1');
    expect(await cache.read('gym-1'), isNull);
    expect(await cache.read('gym-2'), isNotNull);
  });

  test('clearAll forgets every card and cancels the reminders', () async {
    await cache.write('gym-1', sampleCard(), savedAt: savedAt);
    await cache.write('gym-2', sampleCard(), savedAt: savedAt);
    await prefs.setString('gym.workspace', 'solo');
    await cache.clearAll();
    expect(await cache.read('gym-1'), isNull);
    expect(await cache.read('gym-2'), isNull);
    expect(
      prefs.getKeys().where((k) => k.startsWith(PrefsGymCardCache.prefix)),
      isEmpty,
    );
    expect(prefs.getString('gym.workspace'), 'solo', reason: 'only cards');
    expect(reminders.calls, ['cancelAll']);
  });

  group('a gym id that is not a key', () {
    for (final bad in [
      '',
      'a/b',
      'a b',
      'a\n',
      'x' * 65,
      '../etc',
      'g${String.fromCharCode(0x202e)}',
    ]) {
      test(
        '"${bad.length > 10 ? bad.substring(0, 10) : bad}" is ignored',
        () async {
          await cache.write(bad, sampleCard(), savedAt: savedAt);
          expect(prefs.getKeys(), isEmpty);
          expect(await cache.read(bad), isNull);
          await cache.clear(bad);
        },
      );
    }
  });

  group('a damaged copy is no copy', () {
    Future<void> store(Object? value) async {
      const key = '${PrefsGymCardCache.prefix}gym-1';
      if (value is String) {
        await prefs.setString(key, value);
      } else if (value is int) {
        await prefs.setInt(key, value);
      }
    }

    final good = jsonEncode({
      'v': 1,
      'card': sampleCard().toJson(),
      'saved_at': savedAt.toIso8601String(),
    });

    final cases = <String, Object?>{
      'not json': 'hello',
      'json but a list': '[1,2]',
      'a number stored': 7,
      'old version': good.replaceFirst('"v":1', '"v":0'),
      'no card': jsonEncode({'v': 1, 'saved_at': savedAt.toIso8601String()}),
      'no time': jsonEncode({'v': 1, 'card': sampleCard().toJson()}),
      'time is not a time': jsonEncode({
        'v': 1,
        'card': sampleCard().toJson(),
        'saved_at': 'later',
      }),
      'card without barcode': jsonEncode({
        'v': 1,
        'card': {
          'customer': {'name': 'A'},
        },
        'saved_at': savedAt.toIso8601String(),
      }),
      'card of the wrong type': jsonEncode({
        'v': 1,
        'card': 'x',
        'saved_at': savedAt.toIso8601String(),
      }),
      'huge': '${good.substring(0, good.length - 1)}${' ' * 5000}}',
    };
    cases.forEach((label, value) {
      test(label, () async {
        await store(value);
        expect(await cache.read('gym-1'), isNull);
      });
    });

    test('the good one reads (control)', () async {
      await store(good);
      expect(await cache.read('gym-1'), isNotNull);
    });
  });

  test(
    'a copy with a hostile name is cleaned like the server answer',
    () async {
      await prefs.setString(
        '${PrefsGymCardCache.prefix}gym-1',
        jsonEncode({
          'v': 1,
          'card': {
            'customer': {
              'name': 'A${String.fromCharCode(0x202e)}B',
              'barcode': 'X1',
            },
          },
          'saved_at': savedAt.toIso8601String(),
        }),
      );
      expect((await cache.read('gym-1'))?.card.name, 'A B');
    },
  );

  test('without reminders, clearAll still works', () async {
    final plain = PrefsGymCardCache(prefs);
    await plain.write('gym-1', sampleCard(), savedAt: savedAt);
    await plain.clearAll();
    expect(await plain.read('gym-1'), isNull);
  });

  test('InMemoryGymCardCache behaves the same', () async {
    final memory = InMemoryGymCardCache();
    await memory.write('g', sampleCard(), savedAt: savedAt);
    expect((await memory.read('g'))?.card, sampleCard());
    await memory.clear('g');
    expect(await memory.read('g'), isNull);
    await memory.write('g', sampleCard(), savedAt: savedAt);
    await memory.clearAll();
    expect(await memory.read('g'), isNull);
  });
}
