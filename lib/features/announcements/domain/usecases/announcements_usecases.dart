import 'package:gym_tracker/core/network/result.dart';
import 'package:gym_tracker/features/announcements/domain/entities/announcement.dart';
import 'package:gym_tracker/features/announcements/domain/repositories/announcements_repository.dart';

/// The last list per gym kept for this run of the app: shown when the server
/// can't be reached (nothing is written to disk).
typedef AnnouncementsMemory = Map<String, List<Announcement>>;

/// Opens the list: asks the server, falls back to the list kept in memory
/// when offline, and marks the newest item as seen.
class LoadAnnouncements {
  const new(this._repository, this._seen, this._memory);

  final AnnouncementsRepository _repository;
  final AnnouncementsSeen _seen;
  final AnnouncementsMemory _memory;

  Future<Result<({List<Announcement> items, bool fromMemory})>> call(
    String gymId,
  ) async {
    final result = await _repository.fetch(gymId);
    switch (result) {
      case Success(:final value):
        _memory[gymId] = value;
        await _markSeen(gymId, value);
        return Success((items: value, fromMemory: false));
      case Failed(:final failure):
        final kept = _memory[gymId];
        if (kept == null) return Failed(failure);
        return Success((items: kept, fromMemory: true));
    }
  }

  Future<void> _markSeen(String gymId, List<Announcement> items) async {
    if (items.isEmpty) return;
    try {
      await _seen.write(gymId, items.first.createdAt);
    } on Object {
      // The dot may come back; nothing else is lost.
    }
  }
}

/// Whether the gym has news newer than what the member last opened. Any news
/// counts when the member never opened the list. Errors mean "no dot".
class UnreadAnnouncements {
  const new(this._repository, this._seen, this._memory);

  final AnnouncementsRepository _repository;
  final AnnouncementsSeen _seen;
  final AnnouncementsMemory _memory;

  Future<bool> call(String gymId) async {
    final result = await _repository.fetch(gymId);
    if (result case Success(:final value)) {
      _memory[gymId] = value;
      if (value.isEmpty) return false;
      final seen = await _seen.read(gymId);
      return seen == null || value.first.createdAt.isAfter(seen);
    }
    return false;
  }
}
