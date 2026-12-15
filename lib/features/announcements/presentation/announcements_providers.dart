import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:gym_tracker/core/di/dependencies.dart';
import 'package:gym_tracker/features/announcements/domain/entities/announcement.dart';
import 'package:gym_tracker/features/announcements/domain/repositories/announcements_repository.dart';
import 'package:gym_tracker/features/announcements/domain/usecases/announcements_usecases.dart';
import 'package:gym_tracker/features/gym_card/presentation/gym_card_providers.dart';

/// Override in tests:
/// `announcementsRepositoryProvider.overrideWithValue(fake)`.
final announcementsRepositoryProvider = Provider<AnnouncementsRepository>(
  (ref) => Dependencies.announcementsRepository,
);
final announcementsSeenProvider = Provider<AnnouncementsSeen>(
  (ref) => Dependencies.announcementsSeen,
);

/// The last list per gym, for this run of the app (shown when offline).
final announcementsMemoryProvider = Provider<AnnouncementsMemory>(
  (ref) => <String, List<Announcement>>{},
);

/// Whether the member's gym has news they have not opened yet: the dot on
/// the Profile row. Null gym (no trainee membership) or any error: no dot.
final FutureProvider<bool> unreadAnnouncementsProvider =
    FutureProvider.autoDispose<bool>((ref) async {
      final gym = ref.watch(cardGymProvider);
      if (gym == null) return false;
      try {
        return await UnreadAnnouncements(
          ref.read(announcementsRepositoryProvider),
          ref.read(announcementsSeenProvider),
          ref.read(announcementsMemoryProvider),
        )(gym.id);
      } on Object {
        return false;
      }
    });
