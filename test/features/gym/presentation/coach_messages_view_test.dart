import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:gym_tracker/core/network/app_failure.dart';
import 'package:gym_tracker/core/widgets/state_views.dart';
import 'package:gym_tracker/features/gym/domain/entities/coach_message.dart';
import 'package:gym_tracker/features/gym/presentation/coach_messages_view.dart';
import 'package:gym_tracker/features/gym/presentation/message_providers.dart';

import '../../../helpers/message_fakes.dart';
import '../../../helpers/pump_app.dart';
import '../../../helpers/ui_check.dart';

final now = DateTime.utc(2026, 12, 20, 12, 30);

class Calls {
  final List<String> log = [];
  final List<(String, ReportReason, String?)> reports = [];
  final List<String> sends = [];
  bool takeSend = true;
}

OutboxMessage waiting(String id, {String body = 'On my way'}) => OutboxMessage(
  clientId: id,
  membershipId: 'm1',
  body: body,
  createdAt: now.subtract(const Duration(minutes: 1)),
);

CoachMessagesView view(
  AsyncValue<ThreadData> data, {
  Calls? calls,
  bool ended = false,
  DateTime? readOnlyUntil,
  String coach = 'Sara Ali',
}) {
  final c = calls ?? Calls();
  return CoachMessagesView(
    coachName: coach,
    data: data,
    now: now,
    ended: ended,
    readOnlyUntil: readOnlyUntil,
    onSend: (text) async {
      c.sends.add(text);
      return c.takeSend;
    },
    onRetry: () => c.log.add('retry'),
    onRefresh: () async => c.log.add('refresh'),
    onLoadOlder: () => c.log.add('older'),
    onRetryMessage: (m) => c.log.add('retry:${m.clientId}'),
    onDiscardMessage: (m) => c.log.add('discard:${m.clientId}'),
    onDelete: (m) => c.log.add('delete:${m.id}'),
    onReport: (m, reason, note) {
      c.log.add('report:${m.id}');
      c.reports.add((m.id, reason, note));
    },
  );
}

/// A thread with both languages: the coach's, mine, a deleted one.
ThreadData busy({
  DateTime? otherReadAt,
  List<OutboxMessage> outbox = const [],
  bool more = false,
  bool loadingOlder = false,
  bool canSend = true,
}) => ThreadData(
  messages: [
    message('m5', body: 'Nice! Send me a video of the squat', minutesAgo: 1),
    message(
      'm4',
      body: 'تمام يا كابتن، بكرة إن شاء الله',
      mine: true,
      minutesAgo: 6,
    ),
    message('m3', body: 'Great week, keep it up', minutesAgo: 20),
    message('m2', minutesAgo: 40, deleted: true),
    message('m1', body: 'اتمرن النهاردة صدر وتراي', minutesAgo: 90),
  ],
  outbox: outbox,
  more: more,
  loadingOlder: loadingOlder,
  canSend: canSend,
  otherReadAt: otherReadAt,
);

Future<void> openSheetOn(WidgetTester tester, Finder bubble) async {
  await tester.longPress(bubble);
  await tester.pumpAndSettle();
}

void main() {
  group('the thread', () {
    testWidgets('mine at the end, the coach at the start, each with a time', (
      tester,
    ) async {
      await tester.pumpApp(view(AsyncData(busy())));
      final mine = tester.getRect(find.text('تمام يا كابتن، بكرة إن شاء الله'));
      final theirs = tester.getRect(find.text('Great week, keep it up'));
      expect(mine.right, greaterThan(theirs.right));
      expect(mine.left, greaterThan(theirs.left));
      expect(find.text('Great week, keep it up'), findsOneWidget);
      expect(find.byKey(const Key('message_m3')), findsOneWidget);
      expect(find.textContaining(RegExp(r'\d:\d\d')), findsWidgets);
    });

    testWidgets('mine at the start edge in Arabic too: the sides mirror', (
      tester,
    ) async {
      await tester.pumpApp(view(AsyncData(busy())), locale: const Locale('ar'));
      final mine = tester.getRect(find.text('تمام يا كابتن، بكرة إن شاء الله'));
      final theirs = tester.getRect(find.text('Great week, keep it up'));
      expect(mine.left, lessThan(theirs.left));
      expect(mine.right, lessThan(theirs.right));
    });

    testWidgets('each text has the direction of its own first letter', (
      tester,
    ) async {
      await tester.pumpApp(view(AsyncData(busy())));
      TextDirection? dir(String text) =>
          tester.widget<Text>(find.text(text)).textDirection;
      expect(dir('Great week, keep it up'), TextDirection.ltr);
      expect(dir('تمام يا كابتن، بكرة إن شاء الله'), TextDirection.rtl);
      expect(dir('اتمرن النهاردة صدر وتراي'), TextDirection.rtl);
    });

    testWidgets('a deleted message says so', (tester) async {
      await tester.pumpApp(view(AsyncData(busy())));
      expect(find.text(l10nEn.messagesDeleted), findsOneWidget);
    });

    testWidgets('Seen sits under my newest message once the coach read it', (
      tester,
    ) async {
      await tester.pumpApp(
        view(
          AsyncData(
            busy(otherReadAt: now.subtract(const Duration(minutes: 2))),
          ),
        ),
      );
      expect(find.text(l10nEn.messagesSeen), findsOneWidget);
      final seen = tester.getRect(find.byKey(const Key('messages_seen')));
      final bubble = tester.getRect(find.byKey(const Key('message_m4')));
      expect(seen.top, greaterThan(bubble.top));
      expect(seen.bottom, lessThanOrEqualTo(bubble.bottom + 1));
    });

    testWidgets('not seen while the coach read it before I wrote', (
      tester,
    ) async {
      await tester.pumpApp(
        view(
          AsyncData(busy(otherReadAt: now.subtract(const Duration(hours: 1)))),
        ),
      );
      expect(find.text(l10nEn.messagesSeen), findsNothing);
      await tester.pumpApp(view(AsyncData(busy())));
      expect(find.text(l10nEn.messagesSeen), findsNothing);
    });

    testWidgets('a link is only text: nothing to tap, nothing to select', (
      tester,
    ) async {
      const url = 'Look: https://evil.example.com/login now';
      await tester.pumpApp(
        view(AsyncData(ThreadData(messages: [message('l1', body: url)]))),
      );
      final text = tester.widget<Text>(find.text(url));
      expect(text.textSpan, isNull);
      expect(find.byType(SelectableText), findsNothing);
      expect(
        find.descendant(
          of: find.byKey(const Key('message_l1')),
          matching: find.byType(InkWell),
        ),
        findsNothing,
      );
    });

    testWidgets('empty: say hi to your coach', (tester) async {
      await tester.pumpApp(view(const AsyncData(ThreadData())));
      expect(find.text(l10nEn.messagesEmpty), findsOneWidget);
      expect(find.byKey(const Key('messages_composer')), findsOneWidget);
    });

    testWidgets('the title is Coach <name>', (tester) async {
      await tester.pumpApp(view(AsyncData(busy())));
      expect(find.text('Coach Sara Ali'), findsOneWidget);
    });
  });

  group('waiting and failed messages', () {
    testWidgets('a waiting one has a clock, a failed one says tap to retry', (
      tester,
    ) async {
      final calls = Calls();
      await tester.pumpApp(
        view(
          AsyncData(
            busy(
              outbox: [
                waiting('w1'),
                waiting('w2', body: 'second').copyWith(
                  state: OutboxState.failed,
                  problem: MessageProblem.muted,
                ),
              ],
            ),
          ),
          calls: calls,
        ),
      );
      expect(find.byKey(const Key('messages_pending')), findsOneWidget);
      expect(find.text(l10nEn.messagesNotSent), findsOneWidget);
      // The newest at the bottom: the failed one (the later in the outbox).
      final w1 = tester.getRect(find.byKey(const Key('outbox_w1')));
      final w2 = tester.getRect(find.byKey(const Key('outbox_w2')));
      expect(w2.top, greaterThan(w1.top));
      await tester.tap(find.text('second'));
      await tester.pumpAndSettle();
      expect(calls.log, ['retry:w2']);
    });

    testWidgets('tapping a waiting one does nothing', (tester) async {
      final calls = Calls();
      await tester.pumpApp(
        view(AsyncData(busy(outbox: [waiting('w1')])), calls: calls),
      );
      await tester.tap(find.text('On my way'));
      await tester.pumpAndSettle();
      expect(calls.log, isEmpty);
    });

    testWidgets('a long press on a failed one offers to remove it', (
      tester,
    ) async {
      final calls = Calls();
      await tester.pumpApp(
        view(
          AsyncData(
            busy(
              outbox: [
                waiting('w2').copyWith(
                  state: OutboxState.failed,
                  problem: MessageProblem.invalid,
                ),
              ],
            ),
          ),
          calls: calls,
        ),
      );
      await openSheetOn(tester, find.text('On my way'));
      expect(find.text(l10nEn.messagesDeleteTitle), findsOneWidget);
      await tester.tap(find.byKey(const Key('message_delete_confirm')));
      await tester.pumpAndSettle();
      expect(calls.log, ['discard:w2']);
    });
  });

  group('delete', () {
    testWidgets('long press on my recent message: confirm, then delete', (
      tester,
    ) async {
      final calls = Calls();
      await tester.pumpApp(view(AsyncData(busy()), calls: calls));
      await openSheetOn(tester, find.byKey(const Key('message_m4')));
      expect(find.text(l10nEn.messagesDeleteTitle), findsOneWidget);
      await tester.tap(find.byKey(const Key('message_delete_confirm')));
      await tester.pumpAndSettle();
      expect(calls.log, ['delete:m4']);
    });

    testWidgets('keeping it deletes nothing', (tester) async {
      final calls = Calls();
      await tester.pumpApp(view(AsyncData(busy()), calls: calls));
      await openSheetOn(tester, find.byKey(const Key('message_m4')));
      await tester.tap(find.byKey(const Key('message_delete_keep')));
      await tester.pumpAndSettle();
      expect(calls.log, isEmpty);
    });

    testWidgets('after 24 hours there is nothing to delete', (tester) async {
      final calls = Calls();
      await tester.pumpApp(
        view(
          AsyncData(
            ThreadData(
              messages: [message('old', mine: true, minutesAgo: 25 * 60)],
            ),
          ),
          calls: calls,
        ),
      );
      await openSheetOn(tester, find.byKey(const Key('message_old')));
      expect(find.text(l10nEn.messagesDeleteTitle), findsNothing);
      expect(calls.log, isEmpty);
    });

    testWidgets('a deleted message has no actions', (tester) async {
      await tester.pumpApp(view(AsyncData(busy())));
      await openSheetOn(tester, find.byKey(const Key('message_m2')));
      expect(find.text(l10nEn.messagesDeleteTitle), findsNothing);
      expect(find.text(l10nEn.messagesReportTitle), findsNothing);
    });
  });

  group('report', () {
    testWidgets('five reasons, an optional note, Send', (tester) async {
      final calls = Calls();
      await tester.pumpApp(view(AsyncData(busy()), calls: calls));
      await openSheetOn(tester, find.byKey(const Key('message_m3')));
      expect(find.text(l10nEn.messagesReportTitle), findsOneWidget);
      for (final r in ReportReason.values) {
        expect(find.byKey(Key('report_reason_${r.name}')), findsOneWidget);
      }
      expect(find.text(l10nEn.messagesReportSpam), findsOneWidget);
      expect(find.text(l10nEn.messagesReportDanger), findsOneWidget);
      await tester.tap(find.byKey(const Key('report_reason_danger')));
      await tester.pumpAndSettle();
      await tester.enterText(
        find.byKey(const Key('report_note')).last,
        '  bad advice ',
      );
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('report_send')));
      await tester.pumpAndSettle();
      expect(calls.reports.single, ('m3', ReportReason.danger, 'bad advice'));
    });

    testWidgets('Send waits for a reason; the note can stay empty', (
      tester,
    ) async {
      final calls = Calls();
      await tester.pumpApp(view(AsyncData(busy()), calls: calls));
      await openSheetOn(tester, find.byKey(const Key('message_m5')));
      await tester.tap(find.byKey(const Key('report_send')));
      await tester.pumpAndSettle();
      expect(calls.reports, isEmpty, reason: 'no reason yet');
      await tester.tap(find.byKey(const Key('report_reason_spam')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('report_send')));
      await tester.pumpAndSettle();
      expect(calls.reports.single, ('m5', ReportReason.spam, null));
    });

    testWidgets('a note of 501 characters or with a bidi control is refused', (
      tester,
    ) async {
      final calls = Calls();
      await tester.pumpApp(view(AsyncData(busy()), calls: calls));
      await openSheetOn(tester, find.byKey(const Key('message_m5')));
      await tester.tap(find.byKey(const Key('report_reason_abuse')));
      for (final bad in ['a' * 501, 'x\u202ey']) {
        await tester.enterText(
          find.descendant(
            of: find.byKey(const Key('report_note')),
            matching: find.byType(TextField),
          ),
          bad,
        );
        await tester.pumpAndSettle();
        expect(find.text(l10nEn.messagesReportNoteInvalid), findsOneWidget);
        await tester.tap(find.byKey(const Key('report_send')));
        await tester.pumpAndSettle();
        expect(calls.reports, isEmpty);
      }
    });

    testWidgets('my own message has no report action', (tester) async {
      await tester.pumpApp(view(AsyncData(busy())));
      await openSheetOn(tester, find.byKey(const Key('message_m4')));
      expect(find.text(l10nEn.messagesReportTitle), findsNothing);
    });
  });

  group('older messages', () {
    testWidgets('a button at the top asks for them, nothing when no more', (
      tester,
    ) async {
      final calls = Calls();
      await tester.pumpApp(view(AsyncData(busy(more: true)), calls: calls));
      await tester.scrollUntilVisible(
        find.byKey(const Key('messages_load_older')),
        300,
        scrollable: find.byType(Scrollable).first,
      );
      await tester.tap(find.byKey(const Key('messages_load_older')));
      expect(calls.log, ['older']);
      await tester.pumpApp(view(AsyncData(busy())));
      expect(find.byKey(const Key('messages_load_older')), findsNothing);
    });

    testWidgets('while loading there is a spinner instead of the button', (
      tester,
    ) async {
      await tester.pumpApp(
        view(AsyncData(busy(more: true, loadingOlder: true))),
      );
      await tester.scrollUntilVisible(
        find.bySemanticsLabel(l10nEn.loading),
        300,
        scrollable: find.byType(Scrollable).first,
      );
      expect(find.byKey(const Key('messages_load_older')), findsNothing);
    });
  });

  group('the composer', () {
    Future<void> type(WidgetTester tester, String text) async {
      await tester.enterText(find.byKey(const Key('messages_composer')), text);
      await tester.pumpAndSettle();
    }

    testWidgets('Send is off while empty, on when there is text', (
      tester,
    ) async {
      final calls = Calls();
      await tester.pumpApp(view(AsyncData(busy()), calls: calls));
      await tester.tap(find.byKey(const Key('messages_send')));
      await tester.pumpAndSettle();
      expect(calls.sends, isEmpty);
      await type(tester, '   ');
      await tester.tap(find.byKey(const Key('messages_send')));
      expect(calls.sends, isEmpty);
      await type(tester, '  Done!  ');
      await tester.tap(find.byKey(const Key('messages_send')));
      await tester.pumpAndSettle();
      expect(calls.sends, ['Done!']);
      expect(
        tester
            .widget<TextField>(find.byKey(const Key('messages_composer')))
            .controller!
            .text,
        isEmpty,
        reason: 'taken: the field is cleared',
      );
    });

    testWidgets('a text that was not taken stays in the field', (tester) async {
      final calls = Calls()..takeSend = false;
      await tester.pumpApp(view(AsyncData(busy()), calls: calls));
      await type(tester, 'Keep me');
      await tester.tap(find.byKey(const Key('messages_send')));
      await tester.pumpAndSettle();
      expect(
        tester
            .widget<TextField>(find.byKey(const Key('messages_composer')))
            .controller!
            .text,
        'Keep me',
      );
    });

    testWidgets('the counter shows only near the end', (tester) async {
      await tester.pumpApp(view(AsyncData(busy())));
      await type(tester, 'a' * 1799);
      expect(find.byKey(const Key('messages_counter')), findsNothing);
      await type(tester, 'a' * 1800);
      expect(find.text('1800/2000'), findsOneWidget);
    });

    testWidgets('too long or with forbidden characters: explained, no send', (
      tester,
    ) async {
      final calls = Calls();
      await tester.pumpApp(view(AsyncData(busy()), calls: calls));
      for (final bad in ['a' * 2001, 'a\u202eb', 'a\u0007b']) {
        await type(tester, bad);
        expect(find.byKey(const Key('messages_text_invalid')), findsOneWidget);
        await tester.tap(find.byKey(const Key('messages_send')));
        await tester.pumpAndSettle();
        expect(calls.sends, isEmpty);
      }
    });

    testWidgets('a typed Arabic text takes the Arabic direction', (
      tester,
    ) async {
      await tester.pumpApp(view(AsyncData(busy())));
      await type(tester, 'تمام');
      expect(
        tester
            .widget<TextField>(find.byKey(const Key('messages_composer')))
            .textDirection,
        TextDirection.rtl,
      );
    });
  });

  group('no composer', () {
    testWidgets('the coach paused messages', (tester) async {
      await tester.pumpApp(view(AsyncData(busy(canSend: false))));
      expect(find.byKey(const Key('messages_composer')), findsNothing);
      expect(find.text(l10nEn.messagesMutedBanner), findsOneWidget);
    });

    testWidgets('left: read until the date', (tester) async {
      await tester.pumpApp(
        view(
          AsyncData(busy(canSend: false)),
          ended: true,
          readOnlyUntil: DateTime.utc(2027, 1, 9),
        ),
      );
      expect(find.byKey(const Key('messages_composer')), findsNothing);
      expect(
        find.text(l10nEn.messagesEndedBanner('Jan 9, 2027')),
        findsOneWidget,
      );
      expect(find.text(l10nEn.messagesMutedBanner), findsNothing);
    });

    testWidgets('left, end date not known: the banner without a date', (
      tester,
    ) async {
      await tester.pumpApp(view(AsyncData(busy(canSend: false)), ended: true));
      expect(find.text(l10nEn.messagesEndedBannerNoDate), findsOneWidget);
    });

    testWidgets(
      'long press and read-only: a coach message can still be reported',
      (tester) async {
        await tester.pumpApp(
          view(AsyncData(busy(canSend: false)), ended: true),
        );
        await openSheetOn(tester, find.byKey(const Key('message_m3')));
        expect(find.text(l10nEn.messagesReportTitle), findsOneWidget);
      },
    );
  });

  group('states', () {
    testWidgets('loading', (tester) async {
      await tester.pumpApp(view(const AsyncLoading()));
      expect(find.byKey(const Key('messages_composer')), findsNothing);
      expect(find.bySemanticsLabel(l10nEn.loading), findsWidgets);
    });

    testWidgets('error: the message and a retry', (tester) async {
      final calls = Calls();
      await tester.pumpApp(
        view(
          const AsyncError<ThreadData>(NetworkFailure(), StackTrace.empty),
          calls: calls,
        ),
      );
      expect(find.text(l10nEn.retry), findsOneWidget);
      await tester.tap(find.text(l10nEn.retry));
      expect(calls.log, ['retry']);
    });

    testWidgets('an error with something to show keeps the thread', (
      tester,
    ) async {
      await tester.pumpApp(
        view(
          // The thread was there before the refresh failed.
          const AsyncError<ThreadData>(NetworkFailure(), StackTrace.empty)
          // ignore: invalid_use_of_internal_member, riverpod has no other way
          .copyWithPrevious(AsyncData(busy())),
        ),
      );
      expect(find.text('Great week, keep it up'), findsOneWidget);
    });

    testWidgets('the messages failures have words', (tester) async {
      for (final p in MessageProblem.values) {
        expect(MessageFailure(p).message(l10nEn), isNotEmpty, reason: p.name);
      }
    });
  });

  testWidgets('accessible: labels, targets, contrast', (tester) async {
    await tester.pumpApp(
      view(
        AsyncData(
          busy(
            otherReadAt: now,
            outbox: [
              waiting('w1'),
              waiting('w2').copyWith(
                state: OutboxState.failed,
                problem: MessageProblem.muted,
              ),
            ],
          ),
        ),
      ),
    );
    await tester.expectAccessible();
  });

  screensUiTests({
    'coach_messages_empty': () => view(const AsyncData(ThreadData())),
    'coach_messages_thread': () => view(
      AsyncData(
        busy(
          otherReadAt: now,
          outbox: [
            waiting('w1'),
            waiting('w2', body: 'يلا نبدأ').copyWith(
              state: OutboxState.failed,
              problem: MessageProblem.muted,
            ),
          ],
          more: true,
        ),
      ),
    ),
    'coach_messages_muted': () => view(AsyncData(busy(canSend: false))),
    'coach_messages_read_only': () => view(
      AsyncData(busy(canSend: false)),
      ended: true,
      readOnlyUntil: DateTime.utc(2027, 1, 9),
    ),
    'coach_messages_error': () =>
        view(const AsyncError<ThreadData>(NetworkFailure(), StackTrace.empty)),
  });
}
