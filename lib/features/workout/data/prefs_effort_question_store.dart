import 'package:gym_tracker/features/workout/domain/repositories/effort_question_store.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// [EffortQuestionStore] on the preferences (`workout.ask_effort`); on by
/// default.
class PrefsEffortQuestionStore implements EffortQuestionStore {
  new(this._prefs);

  final SharedPreferences _prefs;

  static const key = 'workout.ask_effort';

  @override
  bool get ask => _prefs.get(key) != false;

  @override
  Future<void> setAsk({required bool value}) => _prefs.setBool(key, value);
}

/// Kept in memory (tests, and before the preferences are read).
class InMemoryEffortQuestionStore implements EffortQuestionStore {
  new({this.ask = true});

  @override
  bool ask;

  @override
  Future<void> setAsk({required bool value}) async => ask = value;
}
