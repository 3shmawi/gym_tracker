import 'package:gym_tracker/features/gym_card/domain/entities/gym_card.dart';

/// The last card the server sent for a gym, so the card shows without
/// internet. It holds a name and a barcode: it stays on the phone, is never
/// logged or sent anywhere, and is cleared on unlink, sign-out and account
/// deletion.
abstract interface class GymCardCache {
  /// The saved card and when it was saved; null when none (or unreadable).
  Future<({GymCard card, DateTime savedAt})?> read(String gymId);

  Future<void> write(String gymId, GymCard card, {required DateTime savedAt});

  /// Forgets one gym's card (unlink).
  Future<void> clear(String gymId);

  /// Forgets every card (sign-out, a session ended, account deleted).
  Future<void> clearAll();
}
