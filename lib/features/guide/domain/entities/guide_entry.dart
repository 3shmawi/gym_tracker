import 'package:gym_tracker/features/guide/domain/entities/guide_action.dart';

/// One searchable text of an [action] in one language.
class GuideEntry {
  const new({
    required this.action,
    required this.title,
    required this.steps,
    required this.keywords,
  });

  final GuideAction action;
  final String title;
  final String steps;

  /// Already split, trimmed and non-empty.
  final List<String> keywords;
}
