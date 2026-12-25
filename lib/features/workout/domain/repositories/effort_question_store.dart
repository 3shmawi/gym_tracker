/// Whether the workout asks how many reps were left after each set; kept on
/// the phone.
abstract interface class EffortQuestionStore {
  bool get ask;
  Future<void> setAsk({required bool value});
}
