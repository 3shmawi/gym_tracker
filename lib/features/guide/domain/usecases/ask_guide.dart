import 'package:gym_tracker/core/network/app_failure.dart';
import 'package:gym_tracker/core/network/result.dart';
import 'package:gym_tracker/features/guide/domain/entities/guide_action.dart';
import 'package:gym_tracker/features/guide/domain/entities/guide_answer.dart';
import 'package:gym_tracker/features/guide/domain/repositories/guide_repository.dart';

/// Asks the AI guide one question and checks what comes back: an action the
/// person cannot open, or an exercise the library does not have, is dropped.
class AskGuide {
  const new(this._repository);

  final GuideRepository _repository;

  static const maxQuestion = 300;
  static const maxAnswer = 400;

  // C0/C1 controls, and the bidi marks and isolates.
  static final _hidden = RegExp(
    '[\u0000-\u001F\u007F-\u009F\u061C\u200E\u200F\u202A-\u202E\u2066-\u2069]',
  );

  /// The question as it is sent: trimmed, no control or bidi characters,
  /// at most [maxQuestion] characters. Empty means nothing to send.
  static String cleanQuestion(String q) => _clean(q, maxQuestion);

  static String _clean(String text, int max) {
    final trimmed = text.replaceAll(_hidden, '').trim();
    final runes = trimmed.runes.toList();
    if (runes.length <= max) return trimmed;
    return String.fromCharCodes(runes.take(max)).trim();
  }

  Future<Result<GuideAnswer>> call({
    required String q,
    required String lang,
    required String screen,
    required Set<GuideAction> available,
    required Set<String> exerciseIds,
  }) async {
    final question = cleanQuestion(q);
    if (question.isEmpty) {
      return const Failed(GuideFailure(GuideProblem.failed));
    }
    final names = [
      for (final a in GuideAction.values)
        if (available.contains(a)) a.name,
    ];
    final result = await _repository.ask(
      q: question,
      lang: lang,
      screen: screen,
      actions: names,
    );
    return switch (result) {
      Failed(:final failure) => Failed(failure),
      Success(:final value) => _check(value, available, exerciseIds),
    };
  }

  Result<GuideAnswer> _check(
    GuideReply reply,
    Set<GuideAction> available,
    Set<String> exerciseIds,
  ) {
    final text = _clean(reply.answer, maxAnswer);
    if (text.isEmpty) return const Failed(GuideFailure(GuideProblem.failed));
    final named = reply.action;
    final candidate = named == null
        ? null
        : GuideAction.values.asNameMap()[named];
    final action = candidate != null && available.contains(candidate)
        ? candidate
        : null;
    final id = reply.exerciseId;
    final exerciseId =
        action == GuideAction.howToExercise &&
            id != null &&
            exerciseIds.contains(id)
        ? id
        : null;
    return Success(
      GuideAnswer(text: text, action: action, exerciseId: exerciseId),
    );
  }
}
