import 'package:gym_tracker/features/announcements/domain/repositories/announcements_repository.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// [AnnouncementsSeen] in the app's private preferences:
/// `announcements_seen_<gymId>` holds the newest `created_at` seen (ISO text).
class PrefsAnnouncementsSeen implements AnnouncementsSeen {
  const new(this._prefs);

  final SharedPreferences _prefs;

  static const prefix = 'announcements_seen_';
  static final _id = RegExp(r'^[A-Za-z0-9_-]{1,64}$');

  static String? keyFor(String gymId) =>
      _id.hasMatch(gymId) ? '$prefix$gymId' : null;

  @override
  Future<DateTime?> read(String gymId) async {
    final key = keyFor(gymId);
    final raw = key == null ? null : _prefs.get(key);
    return raw is String && raw.length <= 40 ? DateTime.tryParse(raw) : null;
  }

  @override
  Future<void> write(String gymId, DateTime newest) async {
    final key = keyFor(gymId);
    if (key == null) return;
    await _prefs.setString(key, newest.toUtc().toIso8601String());
  }
}

/// Keeps the marks in memory (before the app starts, in tests).
class InMemoryAnnouncementsSeen implements AnnouncementsSeen {
  new();

  final Map<String, DateTime> _marks = {};

  @override
  Future<DateTime?> read(String gymId) async => _marks[gymId];

  @override
  Future<void> write(String gymId, DateTime newest) async {
    _marks[gymId] = newest;
  }
}
