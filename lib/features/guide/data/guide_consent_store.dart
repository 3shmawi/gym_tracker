import 'package:shared_preferences/shared_preferences.dart';

/// Whether the person allowed questions to go to the AI guide (Google
/// Gemini). `null` = never asked: the consent sheet shows on the first Ask.
abstract interface class GuideConsentStore {
  bool? read();
  Future<void> write({required bool allowed});
}

class PrefsGuideConsentStore implements GuideConsentStore {
  new(this._prefs);

  final SharedPreferences _prefs;

  static const key = 'guide.ai_consent';

  @override
  bool? read() => _prefs.getBool(key);

  @override
  Future<void> write({required bool allowed}) => _prefs.setBool(key, allowed);
}

/// Kept in memory (tests, and before the preferences are read).
class InMemoryGuideConsentStore implements GuideConsentStore {
  new({this.value});

  bool? value;

  @override
  bool? read() => value;

  @override
  Future<void> write({required bool allowed}) async => value = allowed;
}
