import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:gym_tracker/features/announcements/presentation/announcements_providers.dart';
import 'package:gym_tracker/features/gym/domain/entities/membership.dart';
import 'package:gym_tracker/features/gym/presentation/account_unread.dart';
import 'package:gym_tracker/features/gym/presentation/coaching_providers.dart';
import 'package:gym_tracker/features/gym/presentation/message_providers.dart';
import 'package:gym_tracker/features/gym_card/presentation/gym_card_providers.dart';

import '../../../helpers/gym_fakes.dart';

class _Flag extends OnlineCoachingFlag {
  new({required this.on});

  final bool on;

  @override
  bool build() => on;
}

void main() {
  const gym = CardGym(id: 'g1', name: 'Iron House', membershipId: 'm1');

  Future<bool> read({
    CardGym? cardGym,
    bool news = false,
    bool flag = false,
    Membership? coach,
    int unread = 0,
  }) async {
    final container = ProviderContainer(
      overrides: [
        cardGymProvider.overrideWithValue(cardGym),
        unreadAnnouncementsProvider.overrideWith((ref) async => news),
        onlineCoachingEnabledProvider.overrideWith(() => _Flag(on: flag)),
        activeCoachMembershipProvider.overrideWithValue(coach),
        coachUnreadProvider.overrideWith((ref, id) async => unread),
      ],
    );
    addTearDown(container.dispose);
    await container.read(unreadAnnouncementsProvider.future);
    if (coach != null) {
      await container.read(coachUnreadProvider(coach.id).future);
    }
    final unreadNow = container.read(accountUnreadProvider);
    return unreadNow;
  }

  test('unread gym news: true', () async {
    expect(await read(cardGym: gym, news: true), isTrue);
  });

  test('news unread but no gym: false', () async {
    expect(await read(news: true), isFalse);
  });

  test('unread coach messages with online coaching on: true', () async {
    expect(await read(flag: true, coach: member(), unread: 2), isTrue);
  });

  test('both off: false', () async {
    expect(await read(cardGym: gym, flag: true, coach: member()), isFalse);
  });

  test('flag off with coach unread: false', () async {
    expect(await read(coach: member(), unread: 2), isFalse);
  });
}
