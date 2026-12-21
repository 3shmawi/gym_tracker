import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:gym_tracker/core/network/app_failure.dart';
import 'package:gym_tracker/core/network/result.dart';
import 'package:gym_tracker/features/gym/data/repositories/in_memory_gym_media.dart';
import 'package:gym_tracker/features/gym/data/repositories/prefs_gym_media_store.dart';
import 'package:gym_tracker/features/gym/data/repositories/supabase_gym_media_repository.dart';
import 'package:gym_tracker/features/gym/domain/entities/gym_media.dart';
import 'package:gym_tracker/features/gym/domain/repositories/gym_media_repository.dart';
import 'package:gym_tracker/features/gym/domain/usecases/sync_gym_media.dart';
import 'package:gym_tracker/features/workout/domain/entities/workout_plan.dart';
import 'package:mocktail/mocktail.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

class _Client extends Mock implements SupabaseClient;

const gymId = 'd0000000-0000-4000-8000-00000000000a';

Map<String, Object?> row(String exercise, String publicId, int position) => {
  'exercise_id': exercise,
  'public_id': publicId,
  'position': position,
};

GymExercisePicture pic(String exercise, String publicId, int position) =>
    GymExercisePicture(
      exerciseId: exercise,
      publicId: publicId,
      position: position,
    );

class _Remote implements GymMediaRepository {
  new(this.answer);

  Result<GymMedia> answer;
  int calls = 0;

  @override
  Future<Result<GymMedia>> fetch(String gymId) async {
    calls++;
    return answer;
  }
}

void main() {
  shelfTests();
  group(GymExercisePicture, () {
    test('reads a valid row and its exercise key and frame', () {
      final p = GymExercisePicture.tryParse(
        row('flat_db_press', 'exercises/ek-0055-tension', 1),
      )!;
      expect(p.exerciseKey, 'ek-0055');
      expect(p.frame, 'tension');
      expect(
        GymExercisePicture.tryParse(
          row('ex-m3k9w2a1b-2', 'exercises/ek-0055-relaxation', 6),
        ),
        isNotNull,
      );
      // A gym's own exercise made in the dashboard.
      expect(
        GymExercisePicture.tryParse(
          row('gx_abc123', 'exercises/ek-0055-tension', 1),
        ),
        isNotNull,
      );
    });

    test('isCustomId: plan ids and gym exercise ids only', () {
      for (final id in [
        'ex-walk1',
        'ex-m3k9w2a1b-2',
        'gx_abc123',
        'gx_${'a' * 20}',
      ]) {
        expect(GymMedia.isCustomId(id), isTrue, reason: id);
      }
      for (final id in [
        'flat_db_press',
        'ex-',
        'gx_',
        'gx_abc',
        'gx_${'a' * 21}',
        'gx_ABC123',
        'gx_abc-123',
        'gx_abc123 ',
        'GX_abc123',
        'gx-abc123',
        'gx_abc123\n',
        "gx_x'; drop--",
        '',
      ]) {
        expect(GymMedia.isCustomId(id), isFalse, reason: id);
      }
    });

    final hostile = <String, Object?>{
      'not a map': 'x',
      'null': null,
      'missing position': {'exercise_id': 'a', 'public_id': 'exercises/ek-1'},
      'position as text': row('a', 'exercises/ek-1', 1)..['position'] = '1',
      'position 0': row('a', 'exercises/ek-1', 0),
      'position 7': row('a', 'exercises/ek-1', 7),
      'URL as public id': row('a', 'https://evil.example/x.png', 1),
      'path traversal id': row('a', 'exercises/../x', 1),
      'other folder': row('a', 'avatars/ek-1', 1),
      'upper-case exercise': row('Flat', 'exercises/ek-1', 1),
      'injection exercise': row("x'; drop table", 'exercises/ek-1', 1),
      'Cyrillic exercise': row('ех_press', 'exercises/ek-1', 1),
      'too long exercise': row('a' * 65, 'exercises/ek-1', 1),
      'empty plan id': row('ex-', 'exercises/ek-1', 1),
      'exercise as number': row('a', 'exercises/ek-1', 1)..['exercise_id'] = 5,
    };
    for (final MapEntry(key: name, value: json) in hostile.entries) {
      test('drops a bad row: $name', () {
        expect(GymExercisePicture.tryParse(json), isNull);
      });
    }

    test('a public id outside ek-<id>-<frame> has no key or frame', () {
      final p = pic('a', 'exercises/other-name', 1);
      expect(p.exerciseKey, isNull);
      expect(p.frame, isNull);
    });
  });

  group(GymMedia, () {
    test('orders by position and keeps the database limits', () {
      final media = GymMedia.fromPictures([
        pic('a', 'exercises/ek-3', 3),
        pic('a', 'exercises/ek-1', 1),
        pic('a', 'exercises/ek-1', 2), // same picture twice
        pic('a', 'exercises/ek-9', 1), // same position twice
        pic('a', 'exercises/ek-2', 2),
        pic('a', 'exercises/ek-4', 4),
        pic('a', 'exercises/ek-5', 5),
        pic('a', 'exercises/ek-6', 6),
        pic('b', 'exercises/ek-1', 1),
      ]);
      expect(media.picturesFor('a').map((p) => p.publicId), [
        for (var i = 1; i <= 6; i++) 'exercises/ek-$i',
      ]);
      expect(media.picturesFor('b'), hasLength(1));
      expect(media.picturesFor('unknown'), isEmpty);
    });

    test('never more than 1200 pictures in all', () {
      final media = GymMedia.fromPictures([
        for (var e = 0; e < 210; e++)
          for (var p = 1; p <= 6; p++) pic('e$e', 'exercises/ek-$p', p),
      ]);
      expect(media.allPictures, hasLength(GymMedia.maxRows));
    });

    test('round-trips through its JSON and drops what is malformed', () {
      final media = GymMedia.fromPictures([
        pic('a', 'exercises/ek-1-tension', 1),
        pic('a', 'exercises/ek-1-relaxation', 2),
      ]);
      expect(GymMedia.fromJson(media.toJson()), media);
      final json = media.toJson();
      (json['pictures']! as List).add({'exercise_id': '../x'});
      expect(GymMedia.fromJson(json), media);
      expect(
        GymMedia.fromJson(const {'v': 2, 'pictures': <Object>[]}),
        GymMedia.empty,
      );
      expect(GymMedia.fromJson('garbage'), GymMedia.empty);
      expect(
        GymMedia.fromJson(const {'v': 1, 'pictures': 'x'}),
        GymMedia.empty,
      );
    });
  });

  group(SupabaseGymMediaRepository, () {
    SupabaseGymMediaRepository repo(List<Object?> rows) =>
        SupabaseGymMediaRepository(
          _Client(),
          retries: 0,
          readRows: (_) async => rows,
          readVideoRows: (_) async => const [],
        );

    test('reads the rows, dropping any outside the rules', () async {
      final r = await repo([
        row('flat_db_press', 'exercises/ek-0055-tension', 1),
        row('flat_db_press', 'exercises/ek-0055-relaxation', 2),
        row('flat_db_press', 'https://evil.example/x.png', 3),
        'not a row',
      ]).fetch(gymId);
      final media = (r as Success<GymMedia>).value;
      expect(media.picturesFor('flat_db_press'), hasLength(2));
    });

    test('an empty table is empty media, not a failure', () async {
      final r = await repo(const []).fetch(gymId);
      expect((r as Success<GymMedia>).value.isEmpty, isTrue);
    });

    test('a crafted gym id never reaches the server', () async {
      var asked = false;
      final r = await SupabaseGymMediaRepository(
        _Client(),
        retries: 0,
        readRows: (_) async {
          asked = true;
          return const [];
        },
        readVideoRows: (_) async {
          asked = true;
          return const [];
        },
      ).fetch("x' or 1=1 --");
      expect(r, isA<Failed<GymMedia>>());
      expect(asked, isFalse);
    });

    test('a network error is a failure, never a throw', () async {
      final r = await SupabaseGymMediaRepository(
        _Client(),
        retries: 0,
        readRows: (_) async => throw const SocketLikeException(),
        readVideoRows: (_) async => const [],
      ).fetch(gymId);
      expect(r, isA<Failed<GymMedia>>());
    });
  });

  group('gym videos (0017)', () {
    Map<String, Object?> video(
      String exercise,
      Object? id, {
      Object? start,
      Object? end,
    }) => {
      'exercise_id': exercise,
      'video_id': id,
      'start_seconds': start,
      'end_seconds': end,
    };

    test('a good row, with and without start/end', () {
      final v = GymExerciseVideo.tryParse(
        video('flat_db_press', 'mCEIUZySRPY', start: 10, end: 70),
      )!;
      expect((v.video.id, v.video.start, v.video.end), ('mCEIUZySRPY', 10, 70));
      expect(
        GymExerciseVideo.tryParse(video('ex-m3k9w2a1b', 'amgXq2ThD0c')),
        isNotNull,
      );
    });

    test('rows outside the rules are dropped', () {
      for (final bad in [
        video('flat_db_press', 'https://youtu.be/mCEIUZySRPY'),
        video('flat_db_press', 'mCEIUZySRP'),
        video('flat_db_press', "x';drop--xx"),
        video('flat_db_press', 42),
        video('../plans', 'mCEIUZySRPY'),
        video('flat_db_press', 'mCEIUZySRPY', start: 90, end: 30),
        video('flat_db_press', 'mCEIUZySRPY', start: -1),
        video('flat_db_press', 'mCEIUZySRPY', end: 43201),
        video('flat_db_press', 'mCEIUZySRPY', start: '10'),
        'not a row',
      ]) {
        expect(GymExerciseVideo.tryParse(bad), isNull, reason: '$bad');
      }
    });

    test('the repository reads videos with the pictures', () async {
      final r = await SupabaseGymMediaRepository(
        _Client(),
        retries: 0,
        readRows: (_) async => const [],
        readVideoRows: (_) async => [
          video('flat_db_press', 'mCEIUZySRPY'),
          video('flat_db_press', 'amgXq2ThD0c'), // a second one: ignored
          video('pec_deck', 'bad'),
        ],
      ).fetch(gymId);
      final media = (r as Success<GymMedia>).value;
      expect(media.videoFor('flat_db_press')!.video.id, 'mCEIUZySRPY');
      expect(media.videoFor('pec_deck'), isNull);
    });

    test('before 0017 is live: no table means no videos', () {
      expect(SupabaseGymMediaRepository.missingTable('PGRST205'), isTrue);
      expect(SupabaseGymMediaRepository.missingTable('42P01'), isTrue);
      expect(SupabaseGymMediaRepository.missingTable('42501'), isFalse);
    });

    test('the phone copy keeps videos; a copy from before has none', () {
      final media = GymMedia.fromPictures(
        const [],
        videos: [
          GymExerciseVideo.tryParse(
            video('flat_db_press', 'mCEIUZySRPY', start: 5),
          )!,
        ],
      );
      final back = GymMedia.fromJson(media.toJson());
      expect(back, media);
      expect(back.videoFor('flat_db_press')!.video.start, 5);
      expect(
        GymMedia.fromJson(const {'v': 1, 'pictures': <Object>[]}).allVideos,
        isEmpty,
      );
      expect(
        GymMedia.fromJson(const {
          'v': 1,
          'pictures': <Object>[],
          'videos': 'junk',
        }).allVideos,
        isEmpty,
      );
    });
  });

  group(PrefsGymMediaStore, () {
    Future<PrefsGymMediaStore> store([Map<String, Object> v = const {}]) {
      SharedPreferences.setMockInitialValues(v);
      return SharedPreferences.getInstance().then(PrefsGymMediaStore.new);
    }

    final media = GymMedia.fromPictures([
      pic('flat_db_press', 'exercises/ek-0055-tension', 1),
    ]);

    test('saves, loads and clears a gym copy', () async {
      final s = await store();
      await s.save(gymId, media);
      expect((await s.load(gymId) as Success<GymMedia?>).value, media);
      await s.clear(gymId);
      expect((await s.load(gymId) as Success<GymMedia?>).value, isNull);
    });

    test('a broken copy loads as nothing or as what is valid', () async {
      var s = await store({PrefsGymMediaStore.key(gymId): '{not json'});
      expect((await s.load(gymId) as Success<GymMedia?>).value, isNull);
      s = await store({
        PrefsGymMediaStore.key(gymId): jsonEncode({
          'v': 1,
          'pictures': [
            row('flat_db_press', 'exercises/ek-0055-tension', 1),
            row('../x', 'exercises/ek-1', 1),
          ],
        }),
      });
      expect((await s.load(gymId) as Success<GymMedia?>).value, media);
    });

    test('a crafted gym id is never used as a key', () async {
      final s = await store();
      expect(await s.save('../../x', media), isA<Failed<void>>());
      expect((await s.load('a b') as Success<GymMedia?>).value, isNull);
    });
  });

  group(SyncGymMedia, () {
    final media = GymMedia.fromPictures([
      pic('flat_db_press', 'exercises/ek-0055-tension', 1),
    ]);

    test('the server wins and is kept for offline', () async {
      final store = InMemoryGymMediaStore();
      final r = await SyncGymMedia(_Remote(Success(media)), store)(gymId);
      expect(r.media, media);
      expect(r.changed, isTrue);
      expect((await store.load(gymId) as Success<GymMedia?>).value, media);
      final again = await SyncGymMedia(_Remote(Success(media)), store)(gymId);
      expect(again.changed, isFalse);
    });

    test('offline: the phone copy, no change, no error', () async {
      final store = InMemoryGymMediaStore();
      await store.save(gymId, media);
      final r = await SyncGymMedia(
        _Remote(const Failed(NetworkFailure())),
        store,
      )(gymId);
      expect(r.media, media);
      expect(r.changed, isFalse);
    });

    test('offline with nothing saved: empty (bundled pictures show)', () async {
      final r = await SyncGymMedia(
        _Remote(const Failed(TimeoutFailure())),
        InMemoryGymMediaStore(),
      )(gymId);
      expect(r.media.isEmpty, isTrue);
    });

    test('the captain removed every picture: the copy is cleared', () async {
      final store = InMemoryGymMediaStore();
      await store.save(gymId, media);
      final r = await SyncGymMedia(
        _Remote(const Success(GymMedia.empty)),
        store,
      )(gymId);
      expect(r.changed, isTrue);
      expect((await store.load(gymId) as Success<GymMedia?>).value, isNull);
    });
  });

  group('gym steps (0029)', () {
    Map<String, Object?> video(String exercise, String id) => {
      'exercise_id': exercise,
      'video_id': id,
      'start_seconds': null,
      'end_seconds': null,
    };

    Map<String, Object?> step(
      Object? exercise,
      Object? position, {
      Object? ar,
      Object? en,
    }) => {
      'exercise_id': exercise,
      'position': position,
      'text_ar': ar,
      'text_en': en,
    };

    test('a good row; text in one language shows in both', () {
      final s = GymExerciseStep.tryParse(
        step('flat_db_press', 1, ar: ' اسحب ', en: 'Pull'),
      )!;
      expect((s.name.ar, s.name.en), ('اسحب', 'Pull'));
      final onlyEn = GymExerciseStep.tryParse(
        step('ex-m3k9w2a1b', 8, en: 'Only English'),
      )!;
      expect(onlyEn.name.of('ar'), 'Only English');
      expect(onlyEn.name.of('en'), 'Only English');
      final onlyAr = GymExerciseStep.tryParse(
        step('a', 2, ar: 'عربي', en: ''),
      )!;
      expect(onlyAr.name.of('en'), 'عربي');
      expect(GymExerciseStep.tryParse(step('a', 1, en: 'x' * 300)), isNotNull);
    });

    test('rows outside the rules are dropped', () {
      for (final bad in <Object?>[
        step('a', 0, en: 'x'),
        step('a', 9, en: 'x'),
        step('a', '1', en: 'x'),
        step('a', 1.5, en: 'x'),
        step('A', 1, en: 'x'),
        step("x'; drop table", 1, en: 'x'),
        step(5, 1, en: 'x'),
        step('a', 1, en: 'x' * 301),
        step('a', 1, ar: 'ع' * 301),
        step('a', 1),
        step('a', 1, ar: '  ', en: ' '),
        step('a', 1, en: 5),
        step('a', 1, en: ['x']),
        step('a', 1, en: 'bad\u0000text'),
        step('a', 1, en: 'line\nbreak'),
        step('a', 1, ar: 'tab\there', en: 'ok'),
        'not a row',
        null,
      ]) {
        expect(GymExerciseStep.tryParse(bad), isNull, reason: '$bad');
      }
    });

    test('<script> is kept as plain text (never rendered as markup)', () {
      final s = GymExerciseStep.tryParse(
        step('a', 1, en: '<script>x</script>'),
      );
      expect(s!.name.en, '<script>x</script>');
    });

    GymExerciseStep st(String e, int p, String t) => GymExerciseStep(
      exerciseId: e,
      position: p,
      name: LocalizedName(ar: t, en: t),
    );

    test('ordered by position, one per position, at most 8 per exercise', () {
      final media = GymMedia.fromPictures(
        const [],
        steps: [
          st('a', 3, 'c'),
          st('a', 1, 'a'),
          st('a', 1, 'dup'),
          st('a', 2, 'b'),
          st('b', 1, 'other'),
        ],
      );
      expect(media.stepsFor('a')!.map((n) => n.en), ['a', 'b', 'c']);
      expect(media.stepsFor('b'), hasLength(1));
      expect(media.stepsFor('none'), isNull);
      expect(media.isEmpty, isFalse);
      final many = GymMedia.fromPictures(
        const [],
        steps: [for (var i = 1; i <= 8; i++) st('a', i, '$i')],
      );
      expect(many.stepsFor('a'), hasLength(8));
    });

    test('never more than 4000 steps in all', () {
      final media = GymMedia.fromPictures(
        const [],
        steps: [
          for (var e = 0; e < 600; e++)
            for (var p = 1; p <= 8; p++) st('e$e', p, 't'),
        ],
      );
      expect(media.allSteps, hasLength(GymMedia.maxStepRows));
    });

    test('equality and the phone copy include steps', () {
      final a = GymMedia.fromPictures(const [], steps: [st('a', 1, 'x')]);
      final b = GymMedia.fromPictures(const [], steps: [st('a', 1, 'y')]);
      expect(a == b, isFalse);
      expect(GymMedia.fromJson(a.toJson()), a);
      expect(GymMedia.fromJson(a.toJson()).hashCode, a.hashCode);
      expect(GymMedia.empty.stepsFor('a'), isNull);
    });

    test('the repository reads steps with the pictures and videos', () async {
      final r = await SupabaseGymMediaRepository(
        _Client(),
        retries: 0,
        readRows: (_) async => [row('a', 'exercises/ek-1', 1)],
        readVideoRows: (_) async => const [],
        readStepRows: (_) async => [
          step('a', 2, en: 'two'),
          step('a', 1, ar: 'واحد'),
          step('a', 0, en: 'bad'),
        ],
      ).fetch(gymId);
      final media = (r as Success<GymMedia>).value;
      expect(media.stepsFor('a')!.map((n) => n.en), ['واحد', 'two']);
      expect(media.picturesFor('a'), hasLength(1));
    });

    test('a failing steps read keeps pictures and videos', () async {
      for (final error in <Object>[
        const PostgrestException(message: 'x', code: 'PGRST205'),
        const PostgrestException(message: 'x', code: '42501'),
        StateError('boom'),
      ]) {
        final r = await SupabaseGymMediaRepository(
          _Client(),
          retries: 0,
          readRows: (_) async => [row('a', 'exercises/ek-1', 1)],
          readVideoRows: (_) async => [video('a', 'mCEIUZySRPY')],
          readStepRows: (_) => Future.error(error),
        ).fetch(gymId);
        final media = (r as Success<GymMedia>).value;
        expect(media.picturesFor('a'), hasLength(1));
        expect(media.videoFor('a'), isNotNull);
        expect(media.stepsFor('a'), isNull);
      }
    });
  });
}

void shelfTests() {
  const shelf = 'gym-pictures/0b6f1a52-3c4d-4e8a-9f10-a1b2c3d4e5f6';
  group('shelf pictures (gym uploads)', () {
    test('tryParse accepts a shelf id; isShelf; no exercise key', () {
      final p = GymExercisePicture.tryParse(row('gx_abc123', shelf, 1))!;
      expect(p.isShelf, isTrue);
      expect(p.exerciseKey, isNull);
      expect(p.frame, isNull);
      final lib = GymExercisePicture.tryParse(
        row('a', 'exercises/ek-0055-tension', 1),
      )!;
      expect(lib.isShelf, isFalse);
      expect(lib.exerciseKey, 'ek-0055');
    });

    test('hostile shelf ids are dropped', () {
      for (final bad in [
        'gym-pictures/../x',
        'gym-pictures/0B6F1A52-3C4D-4E8A-9F10-A1B2C3D4E5F6',
        '$shelf.png',
        'https://evil.example/$shelf',
      ]) {
        expect(
          GymExercisePicture.tryParse(row('a', bad, 1)),
          isNull,
          reason: bad,
        );
      }
    });

    test('the offline copy keeps shelf ids (JSON round trip)', () {
      final media = GymMedia.fromPictures([
        pic('gx_abc123', shelf, 1),
        pic('gx_abc123', 'exercises/ek-0055-tension', 2),
      ]);
      final back = GymMedia.fromJson(jsonDecode(jsonEncode(media.toJson())));
      expect(back, media);
      expect(back.picturesFor('gx_abc123').map((p) => p.publicId), [
        shelf,
        'exercises/ek-0055-tension',
      ]);
    });

    test('a custom exercise with only a shelf picture has guide content', () {
      final media = GymMedia.fromPictures([pic('gx_abc123', shelf, 1)]);
      expect(GymMedia.isCustomId('gx_abc123'), isTrue);
      expect(media.hasGuideContent('gx_abc123'), isTrue);
    });

    test('the library-only pattern refuses shelf ids', () {
      expect(GymExercisePicture.publicIdPattern.hasMatch(shelf), isFalse);
      expect(GymExercisePicture.shelfIdPattern.hasMatch(shelf), isTrue);
    });
  });
}

class SocketLikeException implements Exception {
  const new();
}
