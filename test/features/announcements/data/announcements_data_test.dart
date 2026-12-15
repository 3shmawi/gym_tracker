import 'package:flutter_test/flutter_test.dart';
import 'package:gym_tracker/core/network/app_failure.dart';
import 'package:gym_tracker/core/network/result.dart';
import 'package:gym_tracker/features/announcements/data/prefs_announcements_seen.dart';
import 'package:gym_tracker/features/announcements/data/supabase_announcements_repository.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

final _client = SupabaseClient('http://localhost', 'anon');

SupabaseAnnouncementsRepository repo(
  Object? Function(String, Map<String, Object?>) answer,
  List<(String, Map<String, Object?>)> calls,
) => SupabaseAnnouncementsRepository(
  _client,
  retries: 0,
  rpc: (function, params) async {
    calls.add((function, params));
    return answer(function, params);
  },
);

void main() {
  group('SupabaseAnnouncementsRepository', () {
    test('asks my_announcements for the gym and parses the items', () async {
      final calls = <(String, Map<String, Object?>)>[];
      final result = await repo(
        (_, _) => {
          'items': [
            {
              'id': 'a',
              'title': 'T',
              'body': 'B',
              'created_at': '2026-12-14T09:00:00+00:00',
            },
            {'id': 5}, // odd item: dropped, the rest stays
          ],
        },
        calls,
      ).fetch('g1');
      expect(calls.single.$1, 'my_announcements');
      expect(calls.single.$2, {'p_gym_id': 'g1'});
      final items = (result as Success<List<dynamic>>).value;
      expect(items, hasLength(1));
    });

    test('an answer of the wrong shape is a failure, not a crash', () async {
      for (final bad in <Object?>[
        null,
        'x',
        <Object?>[],
        {'items': 'no'},
      ]) {
        final result = await repo((_, _) => bad, []).fetch('g1');
        expect(result, isA<Failed<Object?>>(), reason: '$bad');
      }
    });

    test('a thrown error becomes a failure', () async {
      final result = await repo((_, _) => throw StateError('x'), []).fetch('g');
      expect(result, isA<Failed<Object?>>());
    });
  });

  test('the unconfigured repository is offline', () async {
    final result = await const UnconfiguredAnnouncementsRepository().fetch('g');
    expect((result as Failed).failure, isA<NetworkFailure>());
  });

  group('PrefsAnnouncementsSeen', () {
    late SharedPreferences prefs;
    late PrefsAnnouncementsSeen seen;

    setUp(() async {
      SharedPreferences.setMockInitialValues({});
      prefs = await SharedPreferences.getInstance();
      seen = PrefsAnnouncementsSeen(prefs);
    });

    test('keeps the newest created_at per gym', () async {
      final at = DateTime.utc(2026, 12, 14, 9, 30);
      expect(await seen.read('g1'), isNull);
      await seen.write('g1', at);
      expect(prefs.getString('announcements_seen_g1'), at.toIso8601String());
      expect(await seen.read('g1'), at);
      expect(await seen.read('g2'), isNull);
    });

    test('a bad gym id is not a key; bad stored values read as null', () async {
      await seen.write('../evil key', DateTime.utc(2026));
      expect(prefs.getKeys(), isEmpty);
      expect(await seen.read('../evil key'), isNull);
      await prefs.setString('announcements_seen_g1', 'not a date');
      expect(await seen.read('g1'), isNull);
      await prefs.setInt('announcements_seen_g1', 4);
      expect(await seen.read('g1'), isNull);
    });
  });
}
