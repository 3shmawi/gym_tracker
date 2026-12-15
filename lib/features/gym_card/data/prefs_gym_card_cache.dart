import 'dart:convert';

import 'package:gym_tracker/features/gym_card/domain/entities/gym_card.dart';
import 'package:gym_tracker/features/gym_card/domain/repositories/gym_card_cache.dart';
import 'package:gym_tracker/features/gym_card/domain/repositories/gym_card_reminders.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// [GymCardCache] in the app's private preferences. It holds a name and a
/// barcode, so it is only ever read to draw the card: never logged, never
/// sent to analytics or monitoring, and cleared on unlink, sign-out, a
/// session the server ended and account deletion (`PrefsGymLocalRepository`
/// calls [clearAll]).
///
/// The reminders made from the copy go with it: [clearAll] cancels them too.
class PrefsGymCardCache implements GymCardCache {
  const new(this._prefs, {this.reminders});

  final SharedPreferences _prefs;
  final GymCardReminders? reminders;

  static const prefix = 'gym_card.card.';
  static const _version = 1;

  /// Gym ids are UUIDs from the server; anything else is not a key.
  static final _id = RegExp(r'^[A-Za-z0-9_-]{1,64}$');

  static String? keyFor(String gymId) =>
      _id.hasMatch(gymId) ? '$prefix$gymId' : null;

  @override
  Future<({GymCard card, DateTime savedAt})?> read(String gymId) async {
    final key = keyFor(gymId);
    final raw = key == null ? null : _prefs.get(key);
    if (raw is! String || raw.length > 4096) return null;
    try {
      final json = jsonDecode(raw);
      if (json is! Map<String, Object?> || json['v'] != _version) return null;
      final card = json['card'];
      final saved = json['saved_at'];
      if (card is! Map<String, Object?> || saved is! String) return null;
      final savedAt = DateTime.tryParse(saved);
      if (savedAt == null) return null;
      return (card: GymCard.fromJson(card), savedAt: savedAt);
    } on FormatException {
      return null;
      // A cast failure in our own parser is data, not a bug.
      // ignore: avoid_catching_errors
    } on TypeError {
      return null;
    }
  }

  @override
  Future<void> write(
    String gymId,
    GymCard card, {
    required DateTime savedAt,
  }) async {
    final key = keyFor(gymId);
    if (key == null) return;
    await _prefs.setString(
      key,
      jsonEncode({
        'v': _version,
        'card': card.toJson(),
        'saved_at': savedAt.toUtc().toIso8601String(),
      }),
    );
  }

  @override
  Future<void> clear(String gymId) async {
    final key = keyFor(gymId);
    if (key != null) await _prefs.remove(key);
  }

  @override
  Future<void> clearAll() async {
    for (final key in _prefs.getKeys().where((k) => k.startsWith(prefix))) {
      await _prefs.remove(key);
    }
    await reminders?.cancelAll();
  }
}

/// Until `Dependencies.init`, and in tests.
class InMemoryGymCardCache implements GymCardCache {
  final Map<String, ({GymCard card, DateTime savedAt})> _cards = {};

  @override
  Future<({GymCard card, DateTime savedAt})?> read(String gymId) async =>
      _cards[gymId];

  @override
  Future<void> write(
    String gymId,
    GymCard card, {
    required DateTime savedAt,
  }) async => _cards[gymId] = (card: card, savedAt: savedAt);

  @override
  Future<void> clear(String gymId) async => _cards.remove(gymId);

  @override
  Future<void> clearAll() async => _cards.clear();
}
