import 'package:gym_tracker/features/body/domain/entities/body_units.dart';
import 'package:gym_tracker/features/body/domain/repositories/body_repositories.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// [BodyUnitsStore] on the preferences (`body.units`); metric by default.
class PrefsBodyUnitsStore implements BodyUnitsStore {
  new(this._prefs);

  final SharedPreferences _prefs;

  static const key = 'body.units';

  @override
  BodyUnitSystem get system => _prefs.getString(key) == 'imperial'
      ? BodyUnitSystem.imperial
      : BodyUnitSystem.metric;

  @override
  Future<void> setSystem(BodyUnitSystem value) =>
      _prefs.setString(key, value.name);
}

/// Units kept in memory (tests, and before the preferences are read).
class InMemoryBodyUnitsStore implements BodyUnitsStore {
  new([this.system = BodyUnitSystem.metric]);

  @override
  BodyUnitSystem system;

  @override
  Future<void> setSystem(BodyUnitSystem value) async => system = value;
}
