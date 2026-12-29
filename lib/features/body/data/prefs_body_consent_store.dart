import 'package:gym_tracker/features/body/domain/repositories/body_consent_repositories.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// [BodyConsentStore] on the preferences (keys `body.consent_*`): times and
/// yes/no only, nothing about a person.
class PrefsBodyConsentStore implements BodyConsentStore {
  new(this._prefs);

  final SharedPreferences _prefs;

  static const bodyKey = 'body.consent_withdrawn_body';
  static const photosKey = 'body.consent_withdrawn_photos';
  static const filesKey = 'body.consent_files_to_remove';
  static const askedSaveKey = 'body.consent_asked_after_save';
  static const askedExistingKey = 'body.consent_asked_existing';

  DateTime? _time(String key) {
    final raw = _prefs.get(key);
    return raw is String ? DateTime.tryParse(raw) : null;
  }

  Future<void> _setTime(String key, DateTime? at) async {
    if (at == null) return;
    await _prefs.setString(key, at.toUtc().toIso8601String());
  }

  @override
  DateTime? get handledBodyWithdrawal => _time(bodyKey);

  @override
  DateTime? get handledPhotosWithdrawal => _time(photosKey);

  @override
  Future<void> setHandledWithdrawals({DateTime? body, DateTime? photos}) async {
    await _setTime(bodyKey, body);
    await _setTime(photosKey, photos);
  }

  @override
  bool get filesToRemove => _prefs.get(filesKey) == true;

  @override
  Future<void> setFilesToRemove({required bool value}) async {
    if (value) {
      await _prefs.setBool(filesKey, true);
    } else {
      await _prefs.remove(filesKey);
    }
  }

  @override
  bool get askedAfterSave => _prefs.get(askedSaveKey) == true;

  @override
  Future<void> setAskedAfterSave() => _prefs.setBool(askedSaveKey, true);

  @override
  DateTime? get askedExistingAt => _time(askedExistingKey);

  @override
  Future<void> setAskedExistingAt(DateTime at) =>
      _setTime(askedExistingKey, at);

  @override
  Future<void> clear() async {
    for (final key in const [
      bodyKey,
      photosKey,
      filesKey,
      askedSaveKey,
      askedExistingKey,
    ]) {
      await _prefs.remove(key);
    }
  }
}

/// Kept in memory (tests, and before the preferences are read).
class InMemoryBodyConsentStore implements BodyConsentStore {
  @override
  DateTime? handledBodyWithdrawal;

  @override
  DateTime? handledPhotosWithdrawal;

  @override
  Future<void> setHandledWithdrawals({DateTime? body, DateTime? photos}) async {
    handledBodyWithdrawal = body ?? handledBodyWithdrawal;
    handledPhotosWithdrawal = photos ?? handledPhotosWithdrawal;
  }

  @override
  bool filesToRemove = false;

  @override
  Future<void> setFilesToRemove({required bool value}) async =>
      filesToRemove = value;

  @override
  bool askedAfterSave = false;

  @override
  Future<void> setAskedAfterSave() async => askedAfterSave = true;

  @override
  DateTime? askedExistingAt;

  @override
  Future<void> setAskedExistingAt(DateTime at) async => askedExistingAt = at;

  @override
  Future<void> clear() async {
    handledBodyWithdrawal = null;
    handledPhotosWithdrawal = null;
    filesToRemove = false;
    askedAfterSave = false;
    askedExistingAt = null;
  }
}
