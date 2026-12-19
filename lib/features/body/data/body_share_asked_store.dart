import 'package:shared_preferences/shared_preferences.dart';

/// Remembers that the member was asked "Share your body measurements with
/// your coach?" for a gym membership, so the question comes once per
/// membership, whatever the answer. The key holds only the opaque membership
/// id (`body.share_asked.<membershipId>`): no name, no number.
abstract interface class BodyShareAskedStore {
  bool wasAsked(String membershipId);
  Future<void> markAsked(String membershipId);
}

class PrefsBodyShareAskedStore implements BodyShareAskedStore {
  new(this._prefs);

  final SharedPreferences _prefs;

  static const keyPrefix = 'body.share_asked.';

  @override
  bool wasAsked(String membershipId) =>
      _prefs.getBool('$keyPrefix$membershipId') ?? false;

  @override
  Future<void> markAsked(String membershipId) =>
      _prefs.setBool('$keyPrefix$membershipId', true);
}

/// Kept in memory (tests, and before the preferences are read).
class InMemoryBodyShareAskedStore implements BodyShareAskedStore {
  final Set<String> asked = {};

  @override
  bool wasAsked(String membershipId) => asked.contains(membershipId);

  @override
  Future<void> markAsked(String membershipId) async => asked.add(membershipId);
}
