import 'dart:async';

import 'package:gym_tracker/core/network/app_failure.dart';
import 'package:gym_tracker/core/network/result.dart';
import 'package:gym_tracker/features/announcements/data/prefs_announcements_seen.dart';
import 'package:gym_tracker/features/announcements/domain/entities/announcement.dart';
import 'package:gym_tracker/features/announcements/domain/repositories/announcements_repository.dart';

/// The "now" of the screenshots.
final DateTime sampleNow = DateTime(2026, 12, 14, 18);

Announcement news(
  String id, {
  String title = 'Closed on Friday',
  String body = 'The gym is closed on Friday for cleaning.',
  DateTime? at,
}) => Announcement(
  id: id,
  title: title,
  body: body,
  createdAt: at ?? DateTime.utc(2026, 12, 14, 9),
);

/// A server that answers from a script and remembers what it was asked.
class FakeAnnouncementsRepository implements AnnouncementsRepository {
  new({this.result = const Success(<Announcement>[])});

  Result<List<Announcement>> result;
  final List<String> fetched = [];
  Completer<void>? hold;

  @override
  Future<Result<List<Announcement>>> fetch(String gymId) async {
    fetched.add(gymId);
    await hold?.future;
    return result;
  }
}

/// A seen store that can also fail.
class FakeSeen extends InMemoryAnnouncementsSeen {
  new({this.failWrites = false});

  final bool failWrites;

  @override
  Future<void> write(String gymId, DateTime newest) {
    if (failWrites) throw StateError('disk full');
    return super.write(gymId, newest);
  }
}

const newsOffline = Failed<List<Announcement>>(NetworkFailure());
