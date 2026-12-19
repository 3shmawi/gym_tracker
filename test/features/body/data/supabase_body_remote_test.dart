import 'package:flutter_test/flutter_test.dart';
import 'package:gym_tracker/core/network/app_failure.dart';
import 'package:gym_tracker/core/network/result.dart';
import 'package:gym_tracker/features/body/data/supabase_body_remote.dart';
import 'package:gym_tracker/features/body/domain/entities/body_entry.dart';
import 'package:gym_tracker/features/body/domain/entities/body_metric.dart';
import 'package:gym_tracker/features/body/domain/entities/body_share.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../helpers.dart';

Map<String, Object?> serverRow({
  int i = 1,
  int seq = 5,
  Object? weight = 81.5,
  Object? deletedAt,
  String source = 'self',
}) => {
  'id': uuid(i),
  'measured_at': '2026-12-01T07:00:00+00:00',
  'source': source,
  'kind': 'manual',
  'gym_id': source == 'gym' ? 'g1' : null,
  'weight_kg': weight,
  'body_fat_pct': null,
  'note': 'hello',
  'created_at': '2026-12-01T07:00:00.123456+00:00',
  'updated_at': '2026-12-01T07:00:00.123456+00:00',
  'deleted_at': deletedAt,
  'server_seq': seq,
};

void main() {
  group('toItem', () {
    test('a live entry sends only what it has, with ISO UTC times', () {
      final e = entry(
        1,
        values: {BodyMetric.weight: 81.647, BodyMetric.visceralFat: 7},
        note: 'x',
      );
      final item = SupabaseBodyRemote.toItem(e);
      expect(item, {
        'id': uuid(1),
        'measured_at': '2026-12-02T00:00:00.000Z',
        'kind': 'manual',
        'weight_kg': 81.647,
        'visceral_fat': 7,
        'note': 'x',
        'created_at': '2026-12-02T00:00:00.000Z',
        'updated_at': '2026-12-02T00:00:00.000Z',
      });
      expect(item['visceral_fat'], isA<int>());
    });

    test('a delete is only the id', () {
      final e = BodyEntry(
        id: uuid(1),
        measuredAt: DateTime.utc(2026),
        values: const {},
        createdAt: DateTime.utc(2026),
        updatedAt: DateTime.utc(2026),
        deleted: true,
      );
      expect(SupabaseBodyRemote.toItem(e), {'id': uuid(1), 'deleted': true});
    });
  });

  group('parseRow / parsePage', () {
    test('a good row is an entry in UTC', () {
      final r = SupabaseBodyRemote.parseRow(serverRow(weight: '81.500'))!;
      expect(r.seq, 5);
      expect(r.entry!.values[BodyMetric.weight], 81.5);
      expect(r.entry!.measuredAt, DateTime.utc(2026, 12, 1, 7));
      expect(r.entry!.note, 'hello');
      expect(r.entry!.gymId, isNull);
      expect(
        SupabaseBodyRemote.parseRow(serverRow(source: 'gym'))!.entry!.gymId,
        'g1',
      );
    });

    test('a tombstone has no entry', () {
      final r = SupabaseBodyRemote.parseRow(
        serverRow(deletedAt: '2026-12-02T00:00:00+00:00', weight: null),
      )!;
      expect(r.deleted, isTrue);
    });

    test('unreadable rows are null', () {
      expect(SupabaseBodyRemote.parseRow(serverRow(weight: 5)), isNull);
      expect(SupabaseBodyRemote.parseRow(serverRow(weight: 'abc')), isNull);
      expect(SupabaseBodyRemote.parseRow(serverRow(weight: null)), isNull);
      expect(SupabaseBodyRemote.parseRow(serverRow(source: 'x')), isNull);
      expect(
        SupabaseBodyRemote.parseRow({...serverRow(), 'id': 'nope'}),
        isNull,
      );
    });

    test('a page counts skipped rows and still moves the position', () {
      final page = SupabaseBodyRemote.parsePage([
        serverRow(),
        serverRow(i: 2, seq: 9, weight: 5),
      ], 3);
      expect(page.rows, hasLength(1));
      expect(page.skipped, 1);
      expect(page.received, 2);
      expect(page.lastSeq, 9);
      expect(SupabaseBodyRemote.parsePage(const [], 3).lastSeq, 3);
      expect(
        () => SupabaseBodyRemote.parsePage([
          {...serverRow(), 'server_seq': null},
        ], 0),
        throwsFormatException,
      );
    });
  });

  group('remote calls', () {
    late List<(String, Map<String, Object?>?)> calls;
    Object? answer;
    Exception? thrown;

    SupabaseBodyRemote remote({
      String? user = 'u1',
      String? person = 'p1',
      List<Map<String, Object?>> rows = const [],
      List<Map<String, Object?>> shares = const [],
    }) => SupabaseBodyRemote(
      SupabaseClient('http://localhost', 'anon'),
      retries: 0,
      userId: () => user,
      readPerson: (_) async => person,
      call: (name, params) async {
        calls.add((name, params));
        if (thrown != null) throw thrown!;
        return answer;
      },
      readRows: (p, after, limit) async {
        expect(p, 'p1', reason: 'only the caller own rows');
        return rows;
      },
      readShares: (p) async {
        expect(p, 'p1');
        return shares;
      },
    );

    setUp(() {
      calls = [];
      answer = null;
      thrown = null;
    });

    test('saveEntries sends the items and reads the answer', () async {
      answer = {
        'stored': [uuid(1)],
        'deleted': [uuid(2)],
        'refused': [
          {'id': uuid(3), 'reason': 'gym_entry'},
        ],
      };
      final saved = ok(await remote().saveEntries([entry(1)]));
      expect(calls.single.$1, 'save_body_entries');
      expect(
        (calls.single.$2!['p_items']! as List<Object?>).single,
        isA<Map<String, Object?>>(),
      );
      expect(saved.stored, {uuid(1)});
      expect(saved.deleted, {uuid(2)});
      expect(saved.refused, {uuid(3): 'gym_entry'});
    });

    test(
      'forbidden and not_shared are Unauthorized, invalid items Validation',
      () async {
        thrown = const PostgrestException(message: 'forbidden', code: '42501');
        expect(
          (await remote().saveEntries([entry(1)]) as Failed).failure,
          isA<UnauthorizedFailure>(),
        );
        thrown = const PostgrestException(message: 'not_shared', code: 'P0001');
        expect(
          (await remote().saveEntries([entry(1)]) as Failed).failure,
          isA<UnauthorizedFailure>(),
        );
        thrown = const PostgrestException(
          message: 'invalid_body_items',
          code: '22023',
        );
        expect(
          (await remote().saveEntries([entry(1)]) as Failed).failure,
          isA<ValidationFailure>(),
        );
      },
    );

    test('too many items and a bad answer are refused', () async {
      final many = [for (var i = 0; i < 101; i++) entry(i)];
      expect(
        (await remote().saveEntries(many) as Failed).failure,
        isA<ValidationFailure>(),
      );
      answer = 'nonsense';
      expect(
        (await remote().saveEntries([entry(1)]) as Failed).failure,
        isA<ValidationFailure>(),
      );
    });

    test('no person or signed out: Unauthorized', () async {
      expect(
        (await remote(person: null).myShares() as Failed).failure,
        isA<UnauthorizedFailure>(),
      );
      expect(
        (await remote(user: null).pull(0) as Failed).failure,
        isA<UnauthorizedFailure>(),
      );
    });

    test('myShares and pull read the callers rows', () async {
      final shares = ok(
        await remote(
          shares: [
            {'membership_id': 'm1', 'photos': true},
            {'membership_id': 'm2', 'photos': false},
          ],
        ).myShares(),
      );
      expect(shares, const [
        BodyShare(membershipId: 'm1', photos: true),
        BodyShare(membershipId: 'm2', photos: false),
      ]);
      final page = ok(await remote(rows: [serverRow()]).pull(0));
      expect(page.rows.single.id, uuid(1));
    });

    test('setShare and deleteAll call the RPCs', () async {
      ok(await remote().setShare('m1', on: true, photos: false));
      expect(calls.single.$1, 'set_body_share');
      expect(calls.single.$2, {
        'p_membership_id': 'm1',
        'p_on': true,
        'p_photos': false,
      });
      ok(await remote().deleteAll());
      expect(calls.last.$1, 'delete_my_body_data');
    });
  });

  test('the unconfigured remote is local only', () async {
    const r = UnconfiguredBodyRemote();
    expect((await r.myShares() as Failed).failure, isA<UnauthorizedFailure>());
  });
}
