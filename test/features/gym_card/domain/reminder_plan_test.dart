import 'package:flutter_test/flutter_test.dart';
import 'package:gym_tracker/features/gym_card/domain/entities/gym_card.dart';
import 'package:gym_tracker/features/gym_card/domain/entities/reminder_plan.dart';

GymCard card({
  CardStatus status = CardStatus.active,
  DateTime? end,
  int? sessions,
}) => GymCard(
  barcode: 'B1',
  name: 'A',
  endDate: end,
  sessionsLeft: sessions,
  status: status,
);

void main() {
  final now = DateTime(2026, 12, 14, 9);

  group('ReminderPlan.of', () {
    test('three days before and the day before, at 10:00 local', () {
      final plans = ReminderPlan.of(card(end: DateTime(2026, 12, 20)), now);
      expect(plans, [
        ReminderPlan(
          kind: ReminderKind.endsInThreeDays,
          at: DateTime(2026, 12, 17, 10),
        ),
        ReminderPlan(
          kind: ReminderKind.endsTomorrow,
          at: DateTime(2026, 12, 19, 10),
        ),
      ]);
    });

    test('moments that have passed are not scheduled', () {
      // Ends on the 16th: "3 days" would be the 13th (past), "tomorrow" the
      // 15th at 10:00 (ahead).
      final plans = ReminderPlan.of(card(end: DateTime(2026, 12, 16)), now);
      expect([for (final p in plans) p.kind], [ReminderKind.endsTomorrow]);
    });

    test('10:00 of today is ahead only before 10:00', () {
      final end = DateTime(2026, 12, 15); // "tomorrow" = today 10:00
      expect(
        ReminderPlan.of(card(end: end), DateTime(2026, 12, 14, 9, 59)),
        hasLength(1),
      );
      expect(
        ReminderPlan.of(card(end: end), DateTime(2026, 12, 14, 10)),
        isEmpty,
      );
    });

    test('ends today or in the past: nothing', () {
      expect(ReminderPlan.of(card(end: DateTime(2026, 12, 14)), now), isEmpty);
      expect(ReminderPlan.of(card(end: DateTime(2026)), now), isEmpty);
    });

    test('works across a month and a year', () {
      final plans = ReminderPlan.of(card(end: DateTime(2027, 1, 2)), now);
      expect(plans.first.at, DateTime(2026, 12, 30, 10));
      expect(plans.last.at, DateTime(2027, 1, 1, 10));
    });

    test('a subscription that is not running has no reminders', () {
      for (final status in [
        CardStatus.expired,
        CardStatus.frozen,
        CardStatus.noSessions,
        CardStatus.none,
      ]) {
        expect(
          ReminderPlan.of(
            card(status: status, end: DateTime(2027, 1, 20), sessions: 2),
            now,
          ),
          isEmpty,
          reason: '$status',
        );
      }
    });

    test('one that has not started yet still reminds about its end', () {
      expect(
        ReminderPlan.of(
          card(status: CardStatus.notStarted, end: DateTime(2027, 3)),
          now,
        ),
        hasLength(2),
      );
    });

    test('no end date: no day reminders', () {
      expect(ReminderPlan.of(card(), now), isEmpty);
    });

    group('sessions', () {
      test('2 left: the next 10:00', () {
        final plans = ReminderPlan.of(card(sessions: 2), now);
        expect(plans, [
          ReminderPlan(
            kind: ReminderKind.sessionsLow,
            at: DateTime(2026, 12, 14, 10),
            sessionsLeft: 2,
          ),
        ]);
      });

      test('after 10:00 it is tomorrow at 10:00', () {
        final plans = ReminderPlan.of(
          card(sessions: 1),
          DateTime(2026, 12, 14, 18),
        );
        expect(plans.single.at, DateTime(2026, 12, 15, 10));
        expect(plans.single.sessionsLeft, 1);
      });

      test('the last day of a month rolls over', () {
        final plans = ReminderPlan.of(
          card(sessions: 2),
          DateTime(2026, 12, 31, 18),
        );
        expect(plans.single.at, DateTime(2027, 1, 1, 10));
      });

      test('3 or more, 0, or not counted: none', () {
        for (final sessions in [3, 20, 0, null]) {
          expect(
            ReminderPlan.of(card(sessions: sessions), now),
            isEmpty,
            reason: '$sessions',
          );
        }
      });

      test('together with the end date', () {
        final plans = ReminderPlan.of(
          card(end: DateTime(2026, 12, 20), sessions: 2),
          now,
        );
        expect(
          [for (final p in plans) p.kind],
          [
            ReminderKind.endsInThreeDays,
            ReminderKind.endsTomorrow,
            ReminderKind.sessionsLow,
          ],
        );
      });
    });

    test('the ids are fixed and different, away from the rest alarm', () {
      final ids = [for (final k in ReminderKind.values) k.notificationId];
      expect(ids.toSet(), hasLength(ids.length));
      expect(ids, everyElement(greaterThan(1000)));
    });
  });
}
