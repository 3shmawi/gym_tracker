import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:gym_tracker/features/gym_card/domain/entities/gym_card.dart';
import 'package:gym_tracker/features/gym_card/domain/entities/reminder_plan.dart';
import 'package:gym_tracker/features/gym_card/domain/repositories/gym_card_reminders.dart';
import 'package:gym_tracker/features/gym_card/presentation/reminders_sync.dart';
import 'package:gym_tracker/l10n/l10n.dart';

import '../../../helpers/pump_app.dart';
import '../fakes.dart';

class ThrowingReminders implements GymCardReminders {
  @override
  Future<void> replace(
    List<ReminderNotice> notices, {
    required String channelName,
  }) => throw StateError('plugin');

  @override
  Future<void> cancelAll() => throw StateError('plugin');
}

void main() {
  final ar = lookupAppLocalizations(const Locale('ar'));

  final plans = [
    ReminderPlan(
      kind: ReminderKind.endsInThreeDays,
      at: DateTime(2026, 12, 17, 10),
    ),
    ReminderPlan(
      kind: ReminderKind.endsTomorrow,
      at: DateTime(2026, 12, 19, 10),
    ),
    ReminderPlan(
      kind: ReminderKind.sessionsLow,
      at: DateTime(2026, 12, 14, 10),
      sessionsLeft: 2,
    ),
  ];

  test('the words, in English', () {
    final notices = reminderNotices(plans, l10nEn);
    expect(notices.map((n) => n.title), [
      'Your subscription ends in 3 days',
      'Your subscription ends tomorrow',
      '2 sessions left',
    ]);
    expect(notices.map((n) => n.body).toSet(), {l10nEn.cardReminderBody});
    expect(notices.map((n) => n.at), plans.map((p) => p.at));
    expect(notices.map((n) => n.kind), plans.map((p) => p.kind));
  });

  test('one session is singular', () {
    final notices = reminderNotices([
      ReminderPlan(
        kind: ReminderKind.sessionsLow,
        at: DateTime(2026, 12, 14, 10),
        sessionsLeft: 1,
      ),
    ], l10nEn);
    expect(notices.single.title, '1 session left');
  });

  test('the words, in Arabic', () {
    final notices = reminderNotices(plans, ar);
    expect(notices.map((n) => n.title), [
      ar.cardReminderEnds3,
      ar.cardReminderEndsTomorrow,
      ar.cardReminderSessions(2),
    ]);
    expect(notices.last.title, 'فاضل حصتين');
  });

  test('no name, barcode or gym on a lock screen', () {
    final card = sampleCard(endDate: DateTime(2026, 12, 20), sessionsLeft: 2);
    for (final notice in reminderNotices(
      ReminderPlan.of(card, sampleNow),
      l10nEn,
    )) {
      expect('${notice.title} ${notice.body}', isNot(contains(card.name)));
      expect('${notice.title} ${notice.body}', isNot(contains(card.barcode)));
    }
  });

  test('replaces the reminders with the ones the card asks for', () async {
    final reminders = FakeReminders();
    await syncGymCardReminders(
      reminders: reminders,
      card: sampleCard(endDate: DateTime(2026, 12, 20), sessionsLeft: 2),
      l10n: l10nEn,
      now: sampleNow,
    );
    expect(reminders.calls, ['replace']);
    expect(reminders.channel, l10nEn.cardReminderChannel);
    expect(reminders.scheduled.map((n) => n.kind), [
      ReminderKind.endsInThreeDays,
      ReminderKind.endsTomorrow,
      ReminderKind.sessionsLow,
    ]);
  });

  test('an ended subscription clears them', () async {
    final reminders = FakeReminders();
    await syncGymCardReminders(
      reminders: reminders,
      card: sampleCard(status: CardStatus.expired),
      l10n: l10nEn,
      now: sampleNow,
    );
    expect(reminders.calls, ['replace']);
    expect(reminders.scheduled, isEmpty);
  });

  test('a notification plugin that fails never fails the screen', () async {
    await syncGymCardReminders(
      reminders: ThrowingReminders(),
      card: sampleCard(),
      l10n: l10nEn,
      now: sampleNow,
    );
  });
}
