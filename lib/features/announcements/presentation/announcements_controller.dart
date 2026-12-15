import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:gym_tracker/core/analytics/analytics.dart';
import 'package:gym_tracker/core/network/app_failure.dart';
import 'package:gym_tracker/core/network/result.dart';
import 'package:gym_tracker/features/announcements/domain/entities/announcement.dart';
import 'package:gym_tracker/features/announcements/domain/usecases/announcements_usecases.dart';
import 'package:gym_tracker/features/announcements/presentation/announcements_providers.dart';
import 'package:gym_tracker/features/gym_card/presentation/gym_card_providers.dart';

/// What the list shows: the items, and whether they are the ones kept in
/// memory because the server could not be reached.
class NewsLoad {
  const new({required this.items, this.fromMemory = false});

  final List<Announcement> items;
  final bool fromMemory;
}

/// The gym's news. Not kept: opening the screen asks again. Loading it marks
/// the newest item as seen and clears the dot on Profile.
final AsyncNotifierProvider<AnnouncementsController, NewsLoad>
announcementsControllerProvider =
    AsyncNotifierProvider.autoDispose<AnnouncementsController, NewsLoad>(
      AnnouncementsController.new,
      retry: (_, _) => null,
    );

class AnnouncementsController extends AsyncNotifier<NewsLoad> {
  @override
  Future<NewsLoad> build() async {
    final gym = ref.watch(cardGymProvider);
    if (gym == null) throw const NotFoundFailure();
    final result = await LoadAnnouncements(
      ref.read(announcementsRepositoryProvider),
      ref.read(announcementsSeenProvider),
      ref.read(announcementsMemoryProvider),
    )(gym.id);
    switch (result) {
      case Success(:final value):
        unawaited(
          Analytics.capture('announcements_viewed', {
            'count_bucket': announcementCountBucket(value.items.length),
          }),
        );
        // The dot on Profile asks the phone's mark again.
        ref.invalidate(unreadAnnouncementsProvider);
        return NewsLoad(items: value.items, fromMemory: value.fromMemory);
      case Failed(:final failure):
        throw failure;
    }
  }

  Future<void> refresh() async {
    ref.invalidateSelf();
    await future.then<void>((_) {}, onError: (_) {});
  }
}
