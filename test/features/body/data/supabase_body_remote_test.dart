import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:gym_tracker/core/network/app_failure.dart';
import 'package:gym_tracker/core/network/result.dart';
import 'package:gym_tracker/features/body/data/supabase_body_remote.dart';
import 'package:gym_tracker/features/body/domain/entities/body_entry.dart';
import 'package:gym_tracker/features/body/domain/entities/body_metric.dart';
import 'package:gym_tracker/features/body/domain/entities/body_photo.dart';
import 'package:gym_tracker/features/body/domain/entities/body_share.dart';
import 'package:gym_tracker/features/body/domain/repositories/body_repositories.dart';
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

    // The storage side: what was uploaded / removed / listed.
    late Map<String, Uint8List> uploaded;
    late List<List<String>> removed;
    late List<String> folder;
    Exception? storageThrows;

    SupabaseBodyRemote remote({
      String? user = 'u1',
      String? person = 'p1',
      List<Map<String, Object?>> rows = const [],
      List<Map<String, Object?>> shares = const [],
      List<Map<String, Object?>> photoRows = const [],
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
      readPhotoRows: (p, after, limit) async {
        expect(p, 'p1', reason: 'only the caller own rows');
        return photoRows;
      },
      putFile: (path, bytes) async {
        if (storageThrows != null) throw storageThrows!;
        uploaded[path] = bytes;
      },
      removeFiles: (paths) async {
        if (storageThrows != null) throw storageThrows!;
        removed.add(paths);
        folder.removeWhere((n) => paths.contains('p1/$n'));
      },
      getFile: (path) async {
        if (storageThrows != null) throw storageThrows!;
        return uploaded[path]!;
      },
      listFiles: (f, offset) async {
        expect(f, 'p1', reason: 'only the callers own folder');
        if (storageThrows != null) throw storageThrows!;
        return folder.take(100).toList();
      },
    );

    setUp(() {
      uploaded = {};
      removed = [];
      folder = [];
      storageThrows = null;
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

    group('photos', () {
      final photo = BodyPhoto(
        id: uuid(7),
        entryId: uuid(1),
        pose: BodyPose.side,
        createdAt: DateTime.utc(2026, 12, 3, 8),
      );

      test(
        'savePhotoRows sends rows and deletes to save_body_photos',
        () async {
          answer = {
            'stored': [uuid(7)],
            'deleted': [uuid(8)],
            'refused': [
              {'id': uuid(9), 'reason': 'too_many_body_photos'},
            ],
          };
          final saved = ok(
            await remote().savePhotoRows([
              BodyPhotoItem.of(photo),
              BodyPhotoItem.delete(uuid(8)),
            ]),
          );
          expect(calls.single.$1, 'save_body_photos');
          expect(calls.single.$2!['p_items'], [
            {
              'id': uuid(7),
              'entry_id': uuid(1),
              'pose': 'side',
              'created_at': '2026-12-03T08:00:00.000Z',
            },
            {'id': uuid(8), 'deleted': true},
          ]);
          expect(saved.stored, {uuid(7)});
          expect(saved.deleted, {uuid(8)});
          expect(saved.refused, {uuid(9): 'too_many_body_photos'});
        },
      );

      test('more than 100 items are refused before any call', () async {
        final many = [
          for (var i = 0; i < 101; i++) BodyPhotoItem.delete(uuid(i + 1)),
        ];
        expect(
          (await remote().savePhotoRows(many) as Failed).failure,
          isA<ValidationFailure>(),
        );
        expect(calls, isEmpty);
      });

      test(
        'upload goes to the callers folder, named by the photo id',
        () async {
          ok(await remote().uploadPhoto(uuid(7), Uint8List.fromList([1, 2])));
          expect(uploaded.keys.single, 'p1/${uuid(7)}.jpg');
        },
      );

      test('a duplicate upload (answer lost) counts as done', () async {
        storageThrows = const StorageException(
          'exists',
          statusCode: '409',
          error: 'Duplicate',
        );
        ok(await remote().uploadPhoto(uuid(7), Uint8List(1)));
      });

      test('a storage error never carries its message, URL or path', () async {
        // What storage_client builds when the connection drops: the text of
        // the http error, with the full URL in it.
        const leaky =
            'ClientException with SocketException: Connection reset, '
            'uri=https://x.supabase.co/storage/v1/object/body-photos/p1/a.jpg '
            'token=secret';
        for (final (status, kind) in <(String, TypeMatcher<Object>)>[
          ('ClientException', isA<NetworkFailure>()),
          ('TimeoutException', isA<TimeoutFailure>()),
          ('500', isA<ServerFailure>()),
          ('403', isA<UnauthorizedFailure>()),
          ('400', isA<UnknownFailure>()),
        ]) {
          storageThrows = StorageException(
            leaky,
            statusCode: status,
            error: leaky,
          );
          final r = remote();
          for (final failed in [
            await r.uploadPhoto(uuid(7), Uint8List(1)),
            await r.deletePhotoFile(uuid(7)),
            await r.downloadPhoto(uuid(7)),
            await r.removeAllPhotoFiles(),
          ]) {
            final failure = (failed as Failed).failure;
            expect(failure, kind, reason: status);
            final cause = failure.cause;
            expect(cause, isA<BodyStorageError>(), reason: status);
            for (final text in ['$failure', '$cause']) {
              expect(text, isNot(contains('supabase.co')));
              expect(text, isNot(contains('p1/')));
              expect(text, isNot(contains('secret')));
            }
          }
        }
      });

      test('storageFailure: only the kind and status remain', () {
        expect(
          SupabaseBodyRemote.storageFailure('SocketException'),
          isA<NetworkFailure>(),
        );
        expect(
          SupabaseBodyRemote.storageFailure(null),
          isA<BodyStorageError>(),
        );
        expect(
          '${BodyStorageError('x' * 500)}'.length,
          lessThan(70),
          reason: 'a long status is cut',
        );
      });

      test('a name that is not a UUID never becomes a path', () async {
        final r = remote();
        for (final bad in [
          '../x',
          'p2/${uuid(1)}',
          '',
          'a b',
          '${uuid(1)}.jpg',
        ]) {
          expect(
            (await r.uploadPhoto(bad, Uint8List(1)) as Failed).failure,
            isA<ValidationFailure>(),
          );
          expect(
            (await r.deletePhotoFile(bad) as Failed).failure,
            isA<ValidationFailure>(),
          );
          expect(
            (await r.downloadPhoto(bad) as Failed).failure,
            isA<ValidationFailure>(),
          );
        }
        expect(uploaded, isEmpty);
        expect(removed, isEmpty);
      });

      test('deletePhotoFile removes through the Storage API only', () async {
        ok(await remote().deletePhotoFile(uuid(7)));
        expect(removed.single, ['p1/${uuid(7)}.jpg']);
        expect(calls, isEmpty, reason: 'no RPC and no SQL for a file');
      });

      test('downloadPhoto reads the callers file; 404 is null', () async {
        uploaded['p1/${uuid(7)}.jpg'] = Uint8List.fromList([9, 8]);
        expect(ok(await remote().downloadPhoto(uuid(7))), [9, 8]);
        storageThrows = const StorageException('gone', statusCode: '404');
        expect(ok(await remote().downloadPhoto(uuid(7))), isNull);
      });

      test('pullPhotos reads live rows and tombstones', () async {
        final page = ok(
          await remote(
            photoRows: [
              {
                'id': uuid(7),
                'entry_id': uuid(1),
                'pose': 'front',
                'created_at': '2026-12-03T08:00:00.5+00:00',
                'deleted_at': null,
                'server_seq': 11,
              },
              {
                'id': uuid(8),
                'entry_id': uuid(1),
                'pose': 'back',
                'created_at': '2026-12-03T08:00:00+00:00',
                'deleted_at': '2026-12-04T00:00:00+00:00',
                'server_seq': 12,
              },
              {
                'id': uuid(9),
                'entry_id': 'nope',
                'pose': 'front',
                'created_at': '2026-12-03T08:00:00+00:00',
                'deleted_at': null,
                'server_seq': 13,
              },
            ],
          ).pullPhotos(10),
        );
        expect(page.received, 3);
        expect(page.lastSeq, 13, reason: 'unreadable rows move the cursor too');
        expect(page.rows, hasLength(2));
        expect(page.rows.first.pose, BodyPose.front);
        expect(page.rows.first.entryId, uuid(1));
        expect(page.rows.last.deleted, isTrue);
      });

      test(
        'removeAllPhotoFiles lists the folder and removes in pages',
        () async {
          folder = [for (var i = 1; i <= 230; i++) '${uuid(i)}.jpg'];
          ok(await remote().removeAllPhotoFiles());
          expect(removed.map((p) => p.length), [100, 100, 30]);
          expect(removed.expand((p) => p), everyElement(startsWith('p1/')));
          expect(folder, isEmpty);
        },
      );

      test('removeAllPhotoFiles skips names that are not our files', () async {
        folder = ['.emptyFolderPlaceholder', '../evil.jpg', '${uuid(1)}.jpg'];
        ok(await remote().removeAllPhotoFiles());
        expect(removed.single, ['p1/${uuid(1)}.jpg']);
      });

      test('deleteAll removes the files BEFORE the RPC, and stops if that '
          'fails', () async {
        folder = ['${uuid(1)}.jpg'];
        final order = <String>[];
        final r = SupabaseBodyRemote(
          SupabaseClient('http://localhost', 'anon'),
          retries: 0,
          userId: () => 'u1',
          readPerson: (_) async => 'p1',
          listFiles: (f, o) async => folder,
          removeFiles: (paths) async {
            order.add('files');
            folder = [];
          },
          call: (name, params) async {
            order.add(name);
            return null;
          },
        );
        ok(await r.deleteAll());
        expect(order, ['files', 'delete_my_body_data']);

        // A failing file removal leaves the account's data as it was.
        calls.clear();
        folder = ['${uuid(1)}.jpg'];
        storageThrows = const StorageException('down', statusCode: '500');
        final failed = await remote().deleteAll();
        expect(failed, isA<Failed<void>>());
        expect(calls, isEmpty, reason: 'the RPC must not run');
      });

      test(
        'no person or signed out: Unauthorized for every photo call',
        () async {
          final r = remote(person: null);
          expect(
            (await r.uploadPhoto(uuid(7), Uint8List(1)) as Failed).failure,
            isA<UnauthorizedFailure>(),
          );
          expect(
            (await r.removeAllPhotoFiles() as Failed).failure,
            isA<UnauthorizedFailure>(),
          );
          expect(
            (await remote(user: null).pullPhotos(0) as Failed).failure,
            isA<UnauthorizedFailure>(),
          );
        },
      );
    });
  });

  test('the unconfigured remote is local only', () async {
    const r = UnconfiguredBodyRemote();
    expect((await r.myShares() as Failed).failure, isA<UnauthorizedFailure>());
  });
}
