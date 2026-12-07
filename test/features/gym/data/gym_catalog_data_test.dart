import 'package:flutter_test/flutter_test.dart';
import 'package:gym_tracker/core/network/result.dart';
import 'package:gym_tracker/features/gym/data/repositories/supabase_gym_catalog_repository.dart';
import 'package:gym_tracker/features/gym/data/repositories/unconfigured_gym_catalog_repository.dart';
import 'package:gym_tracker/features/gym/domain/entities/gym_catalog.dart';
import 'package:mocktail/mocktail.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../domain/gym_catalog_test.dart'
    show exerciseRow, placementRow, sectionRow;

class _Client extends Mock implements SupabaseClient;

const gymId = 'd0000000-0000-4000-8000-00000000000a';

SupabaseGymCatalogRepository repo(
  Future<List<Object?>> Function(String table, String gymId) read,
) => SupabaseGymCatalogRepository(_Client(), retries: 0, readRows: read);

void main() {
  group(SupabaseGymCatalogRepository, () {
    test('reads the three tables, dropping rows outside the rules', () async {
      final asked = <String>[];
      final r = await repo((table, id) async {
        asked.add('$table:$id');
        return switch (table) {
          'gym_exercise_sections' => [sectionRow(), 'junk'],
          'gym_exercises' => [exerciseRow(), exerciseRow(id: 'bad')],
          _ => [placementRow(hidden: true), placementRow()],
        };
      }).load(gymId);
      final catalog = (r as Success<GymCatalog>).value;
      expect(catalog.sections, hasLength(1));
      expect(catalog.exercises, hasLength(1));
      expect(catalog.placements, hasLength(1));
      expect(asked, [
        'gym_exercise_sections:$gymId',
        'gym_exercises:$gymId',
        'gym_exercise_placement:$gymId',
      ]);
    });

    test('empty tables are an empty catalog, not a failure', () async {
      final r = await repo((_, _) async => const []).load(gymId);
      expect((r as Success<GymCatalog>).value.isEmpty, isTrue);
    });

    test('a table that is not there yet is an empty catalog', () async {
      for (final code in ['PGRST205', '42P01']) {
        final r = await repo(
          (_, _) async => throw PostgrestException(message: 'x', code: code),
        ).load(gymId);
        expect((r as Success<GymCatalog>).value.isEmpty, isTrue, reason: code);
      }
    });

    test('any other error is a failure', () async {
      for (final error in <Object>[
        const PostgrestException(message: 'x', code: '42501'),
        StateError('boom'),
      ]) {
        final r = await repo((_, _) => Future<List<Object?>>.error(error))
            .load(gymId);
        expect(r, isA<Failed<GymCatalog>>(), reason: '$error');
      }
    });

    test('a crafted gym id never reaches the server', () async {
      var asked = false;
      final r = await repo((_, _) async {
        asked = true;
        return const [];
      }).load("x' or 1=1 --");
      expect(r, isA<Failed<GymCatalog>>());
      expect(asked, isFalse);
    });
  });

  test('unconfigured: a failure, so the picker is the library alone', () async {
    final r = await const UnconfiguredGymCatalogRepository().load(gymId);
    expect(r, isA<Failed<GymCatalog>>());
  });
}
