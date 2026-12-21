import 'package:gym_tracker/core/text/text_normalize.dart';
import 'package:gym_tracker/features/guide/domain/entities/guide_action.dart';
import 'package:gym_tracker/features/guide/domain/entities/guide_entry.dart';

/// Finds the guide actions that fit what the user typed. Typed text is
/// untrusted: it is normalized, cut to a sane length and only compared.
abstract final class SearchGuide {
  /// Characters of the query that count; the rest is ignored.
  static const maxQueryLength = 300;

  /// Most results shown.
  static const maxResults = 5;

  /// The [available] actions that fit [query], best first. Each query word
  /// scores 2 against an entry when it equals a word of its title or a
  /// keyword, 1 when it is a prefix (two letters or more) of one. [entries]
  /// holds one entry per action and language; their scores add up.
  static List<GuideAction> search(
    String query,
    List<GuideEntry> entries,
    Set<GuideAction> available,
  ) {
    final words = TextNormalize.normalize(
      String.fromCharCodes(query.runes.take(maxQueryLength)),
    ).split(' ').where((w) => w.isNotEmpty).toList();
    if (words.isEmpty) return const [];
    final scores = <GuideAction, int>{};
    for (final entry in entries) {
      if (!available.contains(entry.action)) continue;
      final terms = <String>{
        for (final t in [entry.title, ...entry.keywords])
          ...TextNormalize.normalize(t).split(' ').where((w) => w.isNotEmpty),
      };
      var score = 0;
      for (final word in words) {
        if (terms.contains(word)) {
          score += 2;
        } else if (word.runes.length >= 2 &&
            terms.any((t) => t.startsWith(word))) {
          score += 1;
        }
      }
      if (score > 0) scores[entry.action] = (scores[entry.action] ?? 0) + score;
    }
    final hits = scores.keys.toList()
      ..sort((a, b) {
        final byScore = scores[b]!.compareTo(scores[a]!);
        return byScore != 0 ? byScore : a.index.compareTo(b.index);
      });
    return hits.take(maxResults).toList();
  }
}
