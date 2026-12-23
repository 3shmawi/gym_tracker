import 'package:flutter_test/flutter_test.dart';
import 'package:gym_tracker/features/gym/domain/entities/gym_catalog.dart';
import 'package:gym_tracker/features/gym/domain/usecases/arrange_gym_picker.dart';
import 'package:gym_tracker/features/library/data/exercise_catalog.dart';
import 'package:gym_tracker/features/library/domain/entities/library_exercise.dart';
import 'package:gym_tracker/features/workout/domain/entities/workout_plan.dart';

const _s1 = '11111111-1111-4111-8111-111111111111';
const _s2 = '22222222-2222-4222-8222-222222222222';
const _s3 = '33333333-3333-4333-8333-333333333333';
const _sub = '44444444-4444-4444-8444-444444444444';
const _full = '66666666-6666-4666-8666-666666666666';
const _sub2 = '55555555-5555-4555-8555-555555555555';

Map<String, Object?> sectionRow({
  String id = _s1,
  Object? parent,
  Object? ar = 'إحماء',
  Object? en = 'Warm-up',
  Object? position = 1,
}) => {
  'id': id,
  'parent_id': parent,
  'name_ar': ar,
  'name_en': en,
  'position': position,
};

Map<String, Object?> exerciseRow({
  Object? id = 'gx_abc123',
  Object? section = _s1,
  Object? ar = 'جري',
  Object? en = 'Jog',
  Object? sets = 3,
  Object? reps = 12,
  Object? rest = 90,
  Object? step = 2.5,
  Object? unit = 'kg',
  Object? position = 1,
  Object? archivedAt,
}) => {
  'id': id,
  'section_id': section,
  'name_ar': ar,
  'name_en': en,
  'sets': sets,
  'reps': reps,
  'rest_seconds': rest,
  'step': step,
  'unit': unit,
  'position': position,
  'archived_at': archivedAt,
};

Map<String, Object?> placementRow({
  Object? id = 'pec_deck',
  Object? section,
  Object? hidden = false,
}) => {'exercise_id': id, 'section_id': section, 'hidden': hidden};

GymSection section(String id, String en, int position, {String? parent}) =>
    GymSection(
      id: id,
      parentId: parent,
      name: LocalizedName(ar: en, en: en),
      position: position,
    );

GymOwnExercise own(String id, String section, int position) => GymOwnExercise(
  id: id,
  sectionId: section,
  name: LocalizedName(ar: id, en: id),
  sets: 3,
  reps: 12,
  restSeconds: 90,
  step: 2.5,
  unit: ExerciseUnit.kg,
  position: position,
);

LibraryExercise lib(String id) =>
    ExerciseCatalog.all.firstWhere((e) => e.id == id);

List<String> ids(PickerSubSection s) => [for (final e in s.exercises) e.id];

void main() {
  group('GymSection.tryParse', () {
    test('reads a good row, and a sub-section', () {
      final s = GymSection.tryParse(sectionRow())!;
      expect(s.id, _s1);
      expect(s.parentId, isNull);
      expect(s.name.en, 'Warm-up');
      expect(
        GymSection.tryParse(sectionRow(id: _sub, parent: _s1))!.parentId,
        _s1,
      );
    });

    test('a one-language name fills the other', () {
      final s = GymSection.tryParse(sectionRow(ar: '', en: 'Cardio'))!;
      expect(s.name.ar, 'Cardio');
      final t = GymSection.tryParse(sectionRow(ar: 'كارديو', en: ' '))!;
      expect(t.name.en, 'كارديو');
    });

    test('drops rows outside the rules', () {
      final bad = <String, Object?>{
        'not a map': 'x',
        'null': null,
        'id not a uuid': sectionRow(id: 'abc'),
        'id injection': sectionRow(id: "x'; drop table--"),
        'parent not a uuid': sectionRow(parent: 'abc'),
        'parent is itself': sectionRow(parent: _s1),
        'parent as number': sectionRow(parent: 3),
        'name as number': sectionRow(en: 5),
        'no names': sectionRow(ar: '', en: ''),
        '41 characters': sectionRow(en: 'a' * 41),
        'position 0': sectionRow(position: 0),
        'position 1001': sectionRow(position: 1001),
        'position text': sectionRow(position: '1'),
      };
      for (final e in bad.entries) {
        expect(GymSection.tryParse(e.value), isNull, reason: e.key);
      }
      expect(GymSection.tryParse(sectionRow(en: 'a' * 40)), isNotNull);
    });

    test('keeps a script tag as plain text', () {
      final s = GymSection.tryParse(sectionRow(en: '<script>x</script>'))!;
      expect(s.name.en, '<script>x</script>');
    });
  });

  group('GymOwnExercise.tryParse', () {
    test('reads a good row and builds the plan exercise', () {
      final e = GymOwnExercise.tryParse(
        exerciseRow(sets: 4, reps: 8, rest: 120, step: 5, unit: 'plate'),
      )!;
      final x = e.toExercise();
      expect(x.id, 'gx_abc123');
      expect(x.name.en, 'Jog');
      expect(x.targetSets, 4);
      expect(x.targetReps, 8);
      expect(x.restSeconds, 120);
      expect(x.weightStep, 5.0);
      expect(x.unit, ExerciseUnit.plate);
    });

    test('a step that is a whole number or a decimal both read', () {
      expect(GymOwnExercise.tryParse(exerciseRow(step: 1))!.step, 1.0);
      expect(GymOwnExercise.tryParse(exerciseRow(step: 1.25))!.step, 1.25);
    });

    test('an archived exercise is dropped', () {
      expect(
        GymOwnExercise.tryParse(exerciseRow(archivedAt: '2026-12-01')),
        isNull,
      );
    });

    test('drops rows outside the rules', () {
      final bad = <String, Object?>{
        'not a map': [1],
        'null': null,
        'id of the library': exerciseRow(id: 'pec_deck'),
        'id with dash': exerciseRow(id: 'gx-abc123'),
        'id too short': exerciseRow(id: 'gx_abc'),
        'id too long': exerciseRow(id: 'gx_${'a' * 21}'),
        'id upper case': exerciseRow(id: 'gx_ABC123'),
        'id injection': exerciseRow(id: "gx_x'; drop--"),
        'id as number': exerciseRow(id: 7),
        'section not a uuid': exerciseRow(section: 'abc'),
        'section null': exerciseRow(section: null),
        'name as number': exerciseRow(en: 1),
        'no names': exerciseRow(ar: ' ', en: ''),
        '41 characters ar': exerciseRow(ar: 'ب' * 41),
        '41 characters en': exerciseRow(en: 'a' * 41),
        'unknown unit': exerciseRow(unit: 'lb'),
        'unit as number': exerciseRow(unit: 1),
        'sets 0': exerciseRow(sets: 0),
        'sets 11': exerciseRow(sets: 11),
        'sets text': exerciseRow(sets: '3'),
        'reps 0': exerciseRow(reps: 0),
        'reps 101': exerciseRow(reps: 101),
        'rest -15': exerciseRow(rest: -15),
        'rest 601': exerciseRow(rest: 601),
        'rest not a 15 s step': exerciseRow(rest: 100),
        'step 0': exerciseRow(step: 0),
        'step 51': exerciseRow(step: 51),
        'step text': exerciseRow(step: '2.5'),
        'position 0': exerciseRow(position: 0),
        'position 10001': exerciseRow(position: 10001),
      };
      for (final e in bad.entries) {
        expect(GymOwnExercise.tryParse(e.value), isNull, reason: e.key);
      }
    });

    test('keeps hostile names as plain text', () {
      final e = GymOwnExercise.tryParse(
        exerciseRow(en: '<script>alert(1)</script>', ar: "'; DROP TABLE x"),
      )!;
      expect(e.name.en, '<script>alert(1)</script>');
    });

    test('each of the four units reads', () {
      for (final u in ExerciseUnit.values) {
        if (u == ExerciseUnit.cardio) continue;
        expect(GymOwnExercise.tryParse(exerciseRow(unit: u.name))!.unit, u);
      }
    });

    test('a cardio row is skipped like an unknown unit', () {
      expect(GymOwnExercise.tryParse(exerciseRow(unit: 'cardio')), isNull);
    });
  });

  group('GymPlacement.tryParse', () {
    test('reads moved, hidden and both', () {
      expect(
        GymPlacement.tryParse(placementRow(section: _s1)),
        const GymPlacement(
          exerciseId: 'pec_deck',
          sectionId: _s1,
          hidden: false,
        ),
      );
      expect(GymPlacement.tryParse(placementRow(hidden: true))!.hidden, isTrue);
      expect(
        GymPlacement.tryParse(placementRow(id: 'ex-m3k9w2a1', section: _s1)),
        isNotNull,
      );
    });

    test('drops rows outside the rules', () {
      final bad = <String, Object?>{
        'not a map': 'x',
        'null': null,
        'neither moved nor hidden': placementRow(),
        'gym exercise id': placementRow(id: 'gx_abc123', hidden: true),
        'id injection': placementRow(id: "a'; --", hidden: true),
        'id upper case': placementRow(id: 'Pec', hidden: true),
        'id as number': placementRow(id: 1, hidden: true),
        'section not a uuid': placementRow(section: 'abc'),
        'hidden as text': placementRow(section: _s1, hidden: 'false'),
        'hidden null': placementRow(section: _s1, hidden: null),
      };
      for (final e in bad.entries) {
        expect(GymPlacement.tryParse(e.value), isNull, reason: e.key);
      }
    });
  });

  group('GymCatalog.fromRows', () {
    test('drops bad rows and keeps the good', () {
      final c = GymCatalog.fromRows(
        sections: [
          sectionRow(),
          'junk',
          sectionRow(id: 'bad'),
        ],
        exercises: [
          exerciseRow(),
          exerciseRow(id: 'bad'),
          null,
        ],
        placements: [placementRow(hidden: true), placementRow()],
      );
      expect(c.sections, hasLength(1));
      expect(c.exercises, hasLength(1));
      expect(c.placements, hasLength(1));
      expect(c.hiddenIds, {'pec_deck'});
      expect(c.isEmpty, isFalse);
      expect(GymCatalog.empty.isEmpty, isTrue);
    });
  });

  group('arrangeGymPicker', () {
    final library = [
      lib('pec_deck'),
      lib('flat_db_press'),
      lib('wide_lat_pulldown'),
    ];

    test('an empty catalog arranges nothing', () {
      expect(arrangeGymPicker(GymCatalog.empty, library), isEmpty);
    });

    test('sections in position order, direct items before sub-sections', () {
      final catalog = GymCatalog(
        sections: [
          section(_s2, 'Cardio', 2),
          section(_sub2, 'Treadmill', 2, parent: _s1),
          section(_s1, 'Warm-up', 1),
          section(_sub, 'Bands', 1, parent: _s1),
        ],
        exercises: [
          own('gx_cardio1', _s2, 1),
          own('gx_treadm2', _sub2, 1),
          own('gx_bands01', _sub, 1),
          own('gx_second1', _s1, 2),
          own('gx_first01', _s1, 1),
        ],
        placements: const [],
      );
      final out = arrangeGymPicker(catalog, library);
      expect([for (final s in out) s.title.en], ['Warm-up', 'Cardio']);
      final warm = out.first.subSections;
      expect([for (final s in warm) s.title?.en], [null, 'Bands', 'Treadmill']);
      expect(ids(warm[0]), ['gx_first01', 'gx_second1']);
      expect(ids(warm[1]), ['gx_bands01']);
      expect(ids(warm[2]), ['gx_treadm2']);
      expect(ids(out.last.subSections.single), ['gx_cardio1']);
    });

    test('library exercises moved to a section come after the gym ones', () {
      final catalog = GymCatalog(
        sections: [section(_s1, 'Favourites', 1)],
        exercises: [own('gx_mine001', _s1, 1)],
        placements: const [
          GymPlacement(exerciseId: 'pec_deck', sectionId: _s1, hidden: false),
          GymPlacement(
            exerciseId: 'flat_db_press',
            sectionId: _s1,
            hidden: false,
          ),
        ],
      );
      final items = arrangeGymPicker(
        catalog,
        library,
      ).single.subSections.single;
      // The library's own order, not the order of the placements.
      expect(ids(items), [
        'gx_mine001',
        ...library
            .map((e) => e.id)
            .where((id) => id == 'pec_deck' || id == 'flat_db_press'),
      ]);
      expect(items.exercises[1], isA<PickerLibraryExercise>());
      expect(items.exercises[0], isA<PickerGymExercise>());
    });

    test('a hidden library exercise is in no section', () {
      final catalog = GymCatalog(
        sections: [section(_s1, 'Favourites', 1)],
        exercises: [own('gx_mine001', _s1, 1)],
        placements: const [
          GymPlacement(exerciseId: 'pec_deck', sectionId: _s1, hidden: true),
        ],
      );
      final items = arrangeGymPicker(
        catalog,
        library,
      ).single.subSections.single;
      expect(ids(items), ['gx_mine001']);
    });

    test('empty sections and sections of a missing parent are left out', () {
      final catalog = GymCatalog(
        sections: [
          section(_s1, 'Empty', 1),
          section(_s2, 'Only an empty sub', 2),
          section(_sub, 'Sub', 1, parent: _s2),
          section(_sub2, 'Orphan', 1, parent: _s3),
          section(_full, 'Full', 3),
        ],
        exercises: [
          own('gx_orphan1', _sub2, 1),
          own('gx_full001', _full, 1),
          own('gx_nowhere', '77777777-7777-4777-8777-777777777777', 1),
        ],
        placements: const [],
      );
      final out = arrangeGymPicker(catalog, library);
      expect([for (final s in out) s.title.en], ['Full']);
    });

    test('a placement to a section that is not there keeps it out', () {
      final catalog = GymCatalog(
        sections: [section(_s1, 'Empty', 1)],
        exercises: const [],
        placements: const [
          GymPlacement(exerciseId: 'pec_deck', sectionId: _s2, hidden: false),
        ],
      );
      expect(arrangeGymPicker(catalog, library), isEmpty);
    });
  });
}
