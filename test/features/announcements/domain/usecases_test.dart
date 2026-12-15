import 'package:flutter_test/flutter_test.dart';
import 'package:gym_tracker/core/network/app_failure.dart';
import 'package:gym_tracker/core/network/result.dart';
import 'package:gym_tracker/features/announcements/data/prefs_announcements_seen.dart';
import 'package:gym_tracker/features/announcements/domain/entities/announcement.dart';
import 'package:gym_tracker/features/announcements/domain/usecases/announcements_usecases.dart';

import '../fakes.dart';

void main() {
  late FakeAnnouncementsRepository server;
  late InMemoryAnnouncementsSeen seen;
  late AnnouncementsMemory memory;

  setUp(() {
    server = FakeAnnouncementsRepository();
    seen = InMemoryAnnouncementsSeen();
    memory = {};
  });

  group('LoadAnnouncements', () {
    test('returns the list and marks the newest as seen', () async {
      final newest = news('b', at: DateTime.utc(2026, 12, 14, 9));
      final older = news('a', at: DateTime.utc(2026, 12));
      server.result = Success([newest, older]);
      final result = await LoadAnnouncements(server, seen, memory)('g1');
      final value =
          (result as Success<({List<Announcement> items, bool fromMemory})>)
              .value;
      expect(value.items, [newest, older]);
      expect(value.fromMemory, isFalse);
      expect(await seen.read('g1'), newest.createdAt);
      expect(memory['g1'], [newest, older]);
    });

    test('an empty list marks nothing', () async {
      await LoadAnnouncements(server, seen, memory)('g1');
      expect(await seen.read('g1'), isNull);
    });

    test('a seen store that fails does not fail the load', () async {
      server.result = Success([news('a')]);
      final result = await LoadAnnouncements(
        server,
        FakeSeen(failWrites: true),
        memory,
      )('g1');
      expect(result, isA<Success<Object?>>());
    });

    test('offline: the list kept in memory, else the failure', () async {
      server.result = newsOffline;
      final none = await LoadAnnouncements(server, seen, memory)('g1');
      expect(none, isA<Failed<Object?>>());
      memory['g1'] = [news('a')];
      final kept = await LoadAnnouncements(server, seen, memory)('g1');
      final value =
          (kept as Success<({List<Announcement> items, bool fromMemory})>)
              .value;
      expect(value.fromMemory, isTrue);
      expect(value.items, hasLength(1));
      // A gym's memory is not another gym's.
      final other = await LoadAnnouncements(server, seen, memory)('g2');
      expect(other, isA<Failed<Object?>>());
      expect((other as Failed).failure, isA<NetworkFailure>());
    });
  });

  group('UnreadAnnouncements', () {
    test('news and nothing seen yet: unread', () async {
      server.result = Success([news('a')]);
      expect(await UnreadAnnouncements(server, seen, memory)('g1'), isTrue);
    });

    test('newest newer than the mark: unread', () async {
      server.result = Success([news('a', at: DateTime.utc(2026, 12, 14))]);
      await seen.write('g1', DateTime.utc(2026, 12, 10));
      expect(await UnreadAnnouncements(server, seen, memory)('g1'), isTrue);
    });

    test('newest equal to the mark: read', () async {
      server.result = Success([news('a', at: DateTime.utc(2026, 12, 14))]);
      await seen.write('g1', DateTime.utc(2026, 12, 14));
      expect(await UnreadAnnouncements(server, seen, memory)('g1'), isFalse);
    });

    test('no news, or the server failing: no dot', () async {
      expect(await UnreadAnnouncements(server, seen, memory)('g1'), isFalse);
      server.result = newsOffline;
      expect(await UnreadAnnouncements(server, seen, memory)('g1'), isFalse);
    });
  });
}
