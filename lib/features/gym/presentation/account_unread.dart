import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:gym_tracker/features/announcements/presentation/announcements_providers.dart';
import 'package:gym_tracker/features/gym/presentation/coaching_providers.dart';
import 'package:gym_tracker/features/gym/presentation/message_providers.dart';
import 'package:gym_tracker/features/gym_card/presentation/gym_card_providers.dart';

/// True while My account has something new: unread gym news (an active
/// trainee) or unread coach messages (online coaching on, in a coach's
/// space). Drives the dot on the home menu's "My account" row. The same
/// conditions as `ProfilePage`.
final Provider<bool> accountUnreadProvider = Provider<bool>((ref) {
  final newsUnread =
      ref.watch(cardGymProvider) != null &&
      (ref.watch(unreadAnnouncementsProvider).value ?? false);
  if (newsUnread) return true;
  if (!ref.watch(onlineCoachingEnabledProvider)) return false;
  final coach = ref.watch(activeCoachMembershipProvider);
  if (coach == null) return false;
  return (ref.watch(coachUnreadProvider(coach.id)).value ?? 0) > 0;
});
