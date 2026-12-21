import 'package:gym_tracker/core/text/text_normalize.dart';
import 'package:gym_tracker/features/library/domain/entities/library_exercise.dart';
import 'package:gym_tracker/features/workout/domain/entities/workout_plan.dart';

/// Finds library exercises by what the member types, the muscle and the
/// equipment. Typed text is untrusted: it is cleaned, cut to a sane length
/// and only ever compared, never run or stored.
class SearchExercises {
  const new();

  /// Characters of the query that count; the rest is ignored.
  static const maxQueryLength = 60;

  /// [text] in a form that matches across spellings (see
  /// [TextNormalize.normalize]).
  static String normalize(String text) => TextNormalize.normalize(text);

  /// The words of [query] that count, normalized.
  static List<String> words(String query) =>
      normalize(String.fromCharCodes(query.runes.take(maxQueryLength)))
          .split(' ')
          .where((w) => w.isNotEmpty)
          .toList();

  /// The items of [all] whose name fits [query] (every word in one of the
  /// two names), names that start with it first. Nothing for an empty query.
  List<T> byName<T>(
    List<T> all,
    LocalizedName Function(T item) nameOf, {
    required String query,
  }) {
    final words = SearchExercises.words(query);
    if (words.isEmpty) return const [];
    final starts = <T>[];
    final rest = <T>[];
    for (final item in all) {
      final name = nameOf(item);
      final names = [normalize(name.en), normalize(name.ar)];
      if (!words.every(names.join(' ').contains)) continue;
      (names.any((n) => n.startsWith(words.first)) ? starts : rest).add(item);
    }
    return [...starts, ...rest];
  }

  /// The exercises of [all] that fit, in the library's order with names that
  /// start with the query first. Every word of the query must appear in one
  /// of the two names.
  List<LibraryExercise> call(
    List<LibraryExercise> all, {
    String query = '',
    MuscleGroup? muscle,
    Equipment? equipment,
  }) {
    final words = SearchExercises.words(query);
    final hits = <(LibraryExercise, bool)>[];
    for (final e in all) {
      if (muscle != null && e.muscle != muscle) continue;
      if (equipment != null && !e.equipment.contains(equipment)) continue;
      final names = [normalize(e.name.en), normalize(e.name.ar)];
      final haystack = names.join(' ');
      if (!words.every(haystack.contains)) continue;
      final starts =
          words.isNotEmpty && names.any((n) => n.startsWith(words.first));
      hits.add((e, starts));
    }
    return [
      for (final (e, starts) in hits)
        if (starts) e,
      for (final (e, starts) in hits)
        if (!starts) e,
    ];
  }
}
