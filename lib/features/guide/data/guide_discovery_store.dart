import 'package:shared_preferences/shared_preferences.dart';

/// How many times the app was started and whether the help sheet was ever
/// opened: the "new" dot on the help buttons shows for the first
/// [GuideDiscoveryStore.dotLaunches] starts, until the sheet is opened.
abstract interface class GuideDiscoveryStore {
  /// The dot shows for this many app starts.
  static const dotLaunches = 3;

  int get launches;
  bool get seen;

  /// Counts one cold start.
  Future<void> countLaunch();

  /// The help sheet was opened: no more dot.
  Future<void> markSeen();
}

class PrefsGuideDiscoveryStore implements GuideDiscoveryStore {
  new(this._prefs);

  final SharedPreferences _prefs;

  static const launchesKey = 'guide.discovery_launches';
  static const seenKey = 'guide.discovery_seen';

  @override
  int get launches => _prefs.getInt(launchesKey) ?? 0;

  @override
  bool get seen => _prefs.getBool(seenKey) ?? false;

  @override
  Future<void> countLaunch() async {
    // Stop counting once past the limit: nothing to write on every start.
    if (launches > GuideDiscoveryStore.dotLaunches) return;
    await _prefs.setInt(launchesKey, launches + 1);
  }

  @override
  Future<void> markSeen() => _prefs.setBool(seenKey, true);
}

/// Kept in memory (tests, and before the preferences are read).
class InMemoryGuideDiscoveryStore implements GuideDiscoveryStore {
  new({this.launches = 0, this.seen = false});

  @override
  int launches;

  @override
  bool seen;

  @override
  Future<void> countLaunch() async => launches++;

  @override
  Future<void> markSeen() async => seen = true;
}
