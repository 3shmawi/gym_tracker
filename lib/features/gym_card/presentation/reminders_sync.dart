import 'package:gym_tracker/features/gym_card/domain/entities/gym_card.dart';
import 'package:gym_tracker/features/gym_card/domain/entities/reminder_plan.dart';
import 'package:gym_tracker/features/gym_card/domain/repositories/gym_card_reminders.dart';
import 'package:gym_tracker/l10n/l10n.dart';

/// The words of each reminder, in the app's language. No name and no gym:
/// the text is read on a lock screen.
List<ReminderNotice> reminderNotices(
  List<ReminderPlan> plans,
  AppLocalizations l10n,
) => [
  for (final plan in plans)
    ReminderNotice(
      kind: plan.kind,
      at: plan.at,
      title: switch (plan.kind) {
        ReminderKind.endsInThreeDays => l10n.cardReminderEnds3,
        ReminderKind.endsTomorrow => l10n.cardReminderEndsTomorrow,
        ReminderKind.sessionsLow => l10n.cardReminderSessions(
          plan.sessionsLeft ?? 0,
        ),
      },
      body: l10n.cardReminderBody,
    ),
];

/// Replaces the reminders with the ones [card] asks for. Called each time
/// the card was refreshed from the server (not for the phone's old copy).
/// Never fails the screen: reminders are a convenience.
Future<void> syncGymCardReminders({
  required GymCardReminders reminders,
  required GymCard card,
  required AppLocalizations l10n,
  required DateTime now,
}) async {
  try {
    await reminders.replace(
      reminderNotices(ReminderPlan.of(card, now), l10n),
      channelName: l10n.cardReminderChannel,
    );
  } on Object {
    return;
  }
}
