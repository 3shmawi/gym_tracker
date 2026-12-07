import 'package:gym_tracker/features/gym/domain/entities/gym_catalog.dart';
import 'package:gym_tracker/features/library/domain/entities/library_exercise.dart';
import 'package:gym_tracker/features/workout/domain/entities/workout_plan.dart';

/// A row of the picker's gym groups: a library exercise the gym moved into a
/// section, or an exercise the gym wrote.
sealed class PickerExercise {
  const new();

  String get id;
  LocalizedName get name;
}

class PickerLibraryExercise extends PickerExercise {
  const new(this.exercise);

  final LibraryExercise exercise;

  @override
  String get id => exercise.id;

  @override
  LocalizedName get name => exercise.name;
}

class PickerGymExercise extends PickerExercise {
  const new(this.exercise);

  final GymOwnExercise exercise;

  @override
  String get id => exercise.id;

  @override
  LocalizedName get name => exercise.name;
}

/// The exercises directly in a section ([title] null) or in one of its
/// sub-sections.
class PickerSubSection {
  const new({required this.title, required this.exercises});

  final LocalizedName? title;
  final List<PickerExercise> exercises;
}

/// A top-level gym section with what is in it.
class PickerSection {
  const new({required this.title, required this.subSections});

  final LocalizedName title;
  final List<PickerSubSection> subSections;
}

/// The gym's sections for the exercise picker, in the gym's order: each top
/// level section lists its own exercises first (the gym's, then library
/// exercises moved there), then its sub-sections in order. A library
/// exercise the gym hid is in none. Empty sections are left out, and so are
/// sub-sections of a missing parent (the database allows two levels).
List<PickerSection> arrangeGymPicker(
  GymCatalog catalog,
  List<LibraryExercise> library,
) {
  int bySection(GymSection a, GymSection b) {
    final c = a.position.compareTo(b.position);
    return c != 0 ? c : a.id.compareTo(b.id);
  }

  final hidden = catalog.hiddenIds;
  final moved = <String, List<LibraryExercise>>{};
  // The library's order inside a section, not the order of the rows.
  final placedTo = {
    for (final p in catalog.placements)
      if (!p.hidden && p.sectionId != null) p.exerciseId: p.sectionId!,
  };
  for (final e in library) {
    final section = placedTo[e.id];
    if (section != null && !hidden.contains(e.id)) {
      (moved[section] ??= []).add(e);
    }
  }
  final own = <String, List<GymOwnExercise>>{};
  for (final e in catalog.exercises) {
    (own[e.sectionId] ??= []).add(e);
  }
  for (final list in own.values) {
    list.sort((a, b) {
      final c = a.position.compareTo(b.position);
      return c != 0 ? c : a.id.compareTo(b.id);
    });
  }

  List<PickerExercise> itemsOf(String sectionId) => [
    for (final e in own[sectionId] ?? const <GymOwnExercise>[])
      PickerGymExercise(e),
    for (final e in moved[sectionId] ?? const <LibraryExercise>[])
      PickerLibraryExercise(e),
  ];

  final sections = [...catalog.sections]..sort(bySection);
  final result = <PickerSection>[];
  for (final top in sections.where((s) => s.parentId == null)) {
    final subs = <PickerSubSection>[];
    final direct = itemsOf(top.id);
    if (direct.isNotEmpty) {
      subs.add(PickerSubSection(title: null, exercises: direct));
    }
    for (final sub in sections.where((s) => s.parentId == top.id)) {
      final items = itemsOf(sub.id);
      if (items.isNotEmpty) {
        subs.add(PickerSubSection(title: sub.name, exercises: items));
      }
    }
    if (subs.isNotEmpty) {
      result.add(PickerSection(title: top.name, subSections: subs));
    }
  }
  return result;
}
