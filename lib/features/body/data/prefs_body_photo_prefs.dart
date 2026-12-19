import 'package:gym_tracker/features/body/domain/repositories/body_repositories.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// [BodyPhotoPrefs] on the preferences (`body.photos_backup`); off by
/// default: photos stay on the phone until the member says otherwise.
class PrefsBodyPhotoPrefs implements BodyPhotoPrefs {
  new(this._prefs);

  final SharedPreferences _prefs;

  static const key = 'body.photos_backup';

  @override
  bool get backupOn => _prefs.getBool(key) ?? false;

  @override
  Future<void> setBackupOn({required bool value}) => _prefs.setBool(key, value);
}

/// Photo prefs kept in memory (tests, and before the preferences are read).
class InMemoryBodyPhotoPrefs implements BodyPhotoPrefs {
  new({this.backupOn = false});

  @override
  bool backupOn;

  @override
  Future<void> setBackupOn({required bool value}) async => backupOn = value;
}
