import 'package:gym_tracker/core/network/result.dart';
import 'package:gym_tracker/features/announcements/domain/entities/announcement.dart';

/// The news a member can read in one gym, newest first.
abstract interface class AnnouncementsRepository {
  Future<Result<List<Announcement>>> fetch(String gymId);
}

/// The newest announcement the member has seen, per gym (the unread dot).
abstract interface class AnnouncementsSeen {
  Future<DateTime?> read(String gymId);
  Future<void> write(String gymId, DateTime newest);
}
