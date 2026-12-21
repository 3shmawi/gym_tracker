import 'package:gym_tracker/features/guide/domain/entities/guide_action.dart';

/// What the server said, unchecked (strings as they came).
class GuideReply {
  const new({required this.answer, this.action, this.exerciseId});

  final String answer;
  final String? action;
  final String? exerciseId;
}

/// An answer the app has checked: the action is one this person can open
/// and the exercise is one the library has.
class GuideAnswer {
  const new({required this.text, this.action, this.exerciseId});

  final String text;
  final GuideAction? action;
  final String? exerciseId;
}
