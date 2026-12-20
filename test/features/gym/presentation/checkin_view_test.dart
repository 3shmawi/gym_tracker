import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:gym_tracker/core/network/app_failure.dart';
import 'package:gym_tracker/core/ui/app_ui.dart';
import 'package:gym_tracker/features/body/domain/entities/body_entry.dart';
import 'package:gym_tracker/features/body/domain/entities/body_metric.dart';
import 'package:gym_tracker/features/body/domain/entities/body_photo.dart';
import 'package:gym_tracker/features/gym/domain/entities/checkin.dart';
import 'package:gym_tracker/features/gym/presentation/checkin_providers.dart';
import 'package:gym_tracker/features/gym/presentation/checkin_view.dart';
import 'package:gym_tracker/features/gym/presentation/widgets/checkin_widgets.dart';

import '../../../helpers/gym_fakes.dart';
import '../../../helpers/pump_app.dart';
import '../../../helpers/ui_check.dart';

/// Inside the window of [openCheckinState] (Fri 18 Dec – Sun 20 Dec).
final inWindow = DateTime.utc(2026, 12, 19, 12);

/// A 1×1 PNG: enough for `Image.memory` to decode.
final Uint8List photoBytes = base64Decode(
  'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mNk+M9QDw'
  'ADhgGAWjR9awAAAABJRU5ErkJggg==',
);

const _p1 = 'aaaaaaaa-1111-4111-8111-aaaaaaaaaaaa';
const _p2 = 'bbbbbbbb-2222-4222-8222-bbbbbbbbbbbb';
const _p3 = 'cccccccc-3333-4333-8333-cccccccccccc';

final List<BodyPhoto> photos = [
  for (final (id, pose) in [
    (_p1, BodyPose.front),
    (_p2, BodyPose.side),
    (_p3, BodyPose.back),
  ])
    BodyPhoto(
      id: id,
      entryId: measurement.id,
      pose: pose,
      createdAt: DateTime.utc(2026, 12, 17, 8),
    ),
];

final measurement = BodyEntry(
  id: '11111111-2222-4333-8444-555555555555',
  measuredAt: DateTime.utc(2026, 12, 17, 8),
  values: const {BodyMetric.weight: 81.4, BodyMetric.bodyFat: 22.4},
  createdAt: DateTime.utc(2026, 12, 17, 8),
  updatedAt: DateTime.utc(2026, 12, 17, 8),
);

CheckinPageData data({
  CheckinState? state,
  List<Checkin> past = const [],
  CheckinForm form = const CheckinForm(),
  BodyEntry? entry,
  List<BodyPhoto> photos = const [],
  CheckinSubmit submit = const CheckinIdle(),
}) => CheckinPageData(
  state: state ?? openCheckinState(),
  past: past,
  form: form,
  entry: entry,
  photos: photos,
  submit: submit,
);

class Calls {
  final List<String> log = [];
}

CheckinView view(
  AsyncValue<CheckinPageData> value, {
  DateTime? now,
  bool offline = false,
  Calls? calls,
  bool withAdd = true,
  String coach = 'Sara Ali',
}) {
  final c = calls ?? Calls();
  return CheckinView(
    coachName: coach,
    data: value,
    now: now ?? inWindow,
    offline: offline,
    onMood: (v) => c.log.add('mood:$v'),
    onEnergy: (v) => c.log.add('energy:$v'),
    onSleep: (v) => c.log.add('sleep:$v'),
    onHunger: (v) => c.log.add('hunger:$v'),
    onAdherence: (v) => c.log.add('plan:$v'),
    onNotes: (v) => c.log.add('notes:$v'),
    onShareBody: (v) => c.log.add('share:$v'),
    onTogglePhoto: (v) => c.log.add('photo:$v'),
    loadPhotoBytes: (id) async => photoBytes,
    onDownloadPhoto: (id) async => true,
    onSubmit: () => c.log.add('submit'),
    onRetry: () => c.log.add('retry'),
    onRefresh: () async => c.log.add('refresh'),
    onStopSharing: (v) => c.log.add('stop:${v.id}'),
    onAddMeasurement: withAdd ? () => c.log.add('add') : null,
  );
}

AsyncValue<CheckinPageData> ready(CheckinPageData d) => AsyncData(d);

const filled = CheckinForm(
  mood: 4,
  energy: 3,
  sleep: 5,
  hunger: 2,
  adherence: 80,
  notes: 'Good week, the knee felt fine.',
  shareBody: true,
);

final List<Checkin> pastWithPhotos = [
  sentCheckin(
    id: 'c5',
    bodyShared: true,
    photoIds: const [_p1, _p2],
    week: DateTime(2026, 12, 12),
  ),
  sentCheckin(
    id: 'c4',
    mood: 3,
    photoIds: const [_p3],
    week: DateTime(2026, 12, 5),
  ),
];

final List<Checkin> past = [
  sentCheckin(
    id: 'c3',
    mood: 5,
    bodyShared: true,
    reply: 'Great work! Keep the same plan.',
    week: DateTime(2026, 12, 5),
  ),
  sentCheckin(
    id: 'c2',
    mood: 2,
    reply: 'أحسنت، كمّل بنفس الخطة',
    week: DateTime(2026, 11, 28),
  ),
  sentCheckin(mood: 3, week: DateTime(2026, 11, 21)),
];

void main() {
  group('the form', () {
    testWidgets('open and empty: mood is asked, send is off until chosen', (
      tester,
    ) async {
      final calls = Calls();
      await tester.pumpApp(view(ready(data()), calls: calls));
      expect(find.text(l10nEn.checkinMoodTitle), findsOneWidget);
      expect(find.byType(CheckinFace), findsNWidgets(5));
      expect(
        tester
                .widget<AppPrimaryButton>(
                  find.byKey(const Key('checkin_submit')),
                )
                .onPressed !=
            null,
        isFalse,
      );
      expect(
        find.text(l10nEn.checkinWhoSees('Sara Ali')),
        findsOneWidget,
        reason: 'who sees it',
      );
      await tester.tap(find.byKey(const Key('checkin_mood_4')));
      expect(calls.log, ['mood:4']);
      await tester.expectAccessible();
    });

    testWidgets('with a mood the send button is on and sends', (tester) async {
      final calls = Calls();
      await tester.pumpApp(
        view(ready(data(form: const CheckinForm(mood: 3))), calls: calls),
      );
      expect(find.text(l10nEn.checkinSend), findsOneWidget);
      expect(find.byKey(const Key('checkin_mood_word')), findsOneWidget);
      await tester.tap(find.byKey(const Key('checkin_submit')));
      expect(calls.log, ['submit']);
    });

    testWidgets('every face has a word for screen readers', (tester) async {
      final handle = tester.ensureSemantics();
      await tester.pumpApp(view(ready(data(form: const CheckinForm(mood: 2)))));
      for (final (level, word) in [
        (1, l10nEn.checkinMood1),
        (2, l10nEn.checkinMood2),
        (3, l10nEn.checkinMood3),
        (4, l10nEn.checkinMood4),
        (5, l10nEn.checkinMood5),
      ]) {
        expect(
          tester.getSemantics(find.byKey(Key('checkin_mood_$level'))),
          matchesSemantics(
            label: l10nEn.checkinMoodValue(word, level),
            isButton: true,
            isSelected: level == 2,
            hasSelectedState: true,
            isInMutuallyExclusiveGroup: true,
            hasTapAction: true,
          ),
          reason: word,
        );
      }
      handle.dispose();
    });

    testWidgets('energy, sleep and hunger: pick 1-5 or skip', (tester) async {
      final calls = Calls();
      await tester.pumpApp(
        view(
          ready(data(form: const CheckinForm(mood: 3, sleep: 4))),
          calls: calls,
        ),
      );
      await tester.ensureVisible(find.byKey(const Key('checkin_energy_5')));
      await tester.tap(find.byKey(const Key('checkin_energy_5')));
      await tester.tap(find.byKey(const Key('checkin_sleep_skip')));
      await tester.ensureVisible(find.byKey(const Key('checkin_hunger_1')));
      await tester.tap(find.byKey(const Key('checkin_hunger_1')));
      expect(calls.log, ['energy:5', 'sleep:null', 'hunger:1']);
    });

    testWidgets('the plan slider: not set, set by moving, cleared', (
      tester,
    ) async {
      final calls = Calls();
      await tester.pumpApp(view(ready(data()), calls: calls));
      await tester.ensureVisible(find.byKey(const Key('checkin_plan')));
      expect(find.text(l10nEn.checkinNotSet), findsWidgets);
      final slider = find.byKey(const Key('checkin_plan'));
      await tester.drag(slider, const Offset(60, 0));
      await tester.pump();
      expect(calls.log, isNotEmpty);
      expect(calls.log.every((e) => e.startsWith('plan:')), isTrue);
      final last = int.parse(calls.log.last.substring(5));
      expect(last % 10, 0, reason: 'steps of 10');
      expect(last, greaterThan(50));
    });

    testWidgets('a set slider shows its value and can be cleared', (
      tester,
    ) async {
      final calls = Calls();
      await tester.pumpApp(
        view(
          ready(data(form: const CheckinForm(mood: 3, adherence: 70))),
          calls: calls,
        ),
      );
      await tester.ensureVisible(find.byKey(const Key('checkin_plan_unset')));
      expect(find.text(l10nEn.checkinPlanValue(70)), findsOneWidget);
      await tester.tap(find.byKey(const Key('checkin_plan_unset')));
      expect(calls.log, ['plan:null']);
    });

    testWidgets(
      'notes: typing reports, the counter counts, too long is an error',
      (tester) async {
        final calls = Calls();
        await tester.pumpApp(
          view(ready(data(form: const CheckinForm(mood: 3))), calls: calls),
        );
        final field = find.descendant(
          of: find.byKey(const Key('checkin_notes')),
          matching: find.byType(TextField),
        );
        await tester.ensureVisible(field);
        await tester.enterText(field, 'hello\nthere');
        await tester.pump();
        expect(calls.log, ['notes:hello\nthere']);
        expect(find.text('11/1000'), findsOneWidget);
        expect(
          tester.widget<TextField>(field).keyboardType,
          TextInputType.multiline,
        );
        expect(find.text(l10nEn.checkinNotesInvalid), findsNothing);
      },
    );

    testWidgets('invalid notes: the error shows and send is off', (
      tester,
    ) async {
      await tester.pumpApp(
        view(ready(data(form: CheckinForm(mood: 3, notes: 'a' * 1001)))),
      );
      await tester.ensureVisible(find.byKey(const Key('checkin_notes')));
      expect(find.text(l10nEn.checkinNotesInvalid), findsOneWidget);
      expect(
        tester
                .widget<AppPrimaryButton>(
                  find.byKey(const Key('checkin_submit')),
                )
                .onPressed !=
            null,
        isFalse,
      );
    });

    testWidgets('the notes field starts from the sent check-in', (
      tester,
    ) async {
      await tester.pumpApp(view(ready(data(form: filled))));
      expect(find.text('Good week, the knee felt fine.'), findsOneWidget);
    });

    testWidgets('a measurement: the switch shows its date and numbers', (
      tester,
    ) async {
      final calls = Calls();
      await tester.pumpApp(
        view(
          ready(data(entry: measurement, form: const CheckinForm(mood: 3))),
          calls: calls,
        ),
      );
      final row = find.byKey(const Key('checkin_share_body'));
      await tester.ensureVisible(row);
      expect(find.text(l10nEn.checkinBodyShare), findsOneWidget);
      expect(find.textContaining('81.4'), findsOneWidget);
      expect(find.textContaining('Dec 17'), findsOneWidget);
      await tester.tap(row);
      expect(calls.log, ['share:true']);
    });

    testWidgets('photos: hidden when sharing is off or there are none', (
      tester,
    ) async {
      await tester.pumpApp(
        view(
          ready(
            data(
              entry: measurement,
              photos: photos,
              form: const CheckinForm(mood: 3),
            ),
          ),
        ),
      );
      expect(find.byKey(const Key('checkin_photos')), findsNothing);

      await tester.pumpApp(
        view(
          ready(
            data(
              entry: measurement,
              form: const CheckinForm(mood: 3, shareBody: true),
            ),
          ),
        ),
      );
      expect(find.byKey(const Key('checkin_photos')), findsNothing);
    });

    testWidgets('photos: tap picks, the picked one says so', (tester) async {
      final calls = Calls();
      await tester.pumpApp(
        view(
          ready(
            data(
              entry: measurement,
              photos: photos,
              form: const CheckinForm(
                mood: 3,
                shareBody: true,
                photoIds: [_p2],
              ),
            ),
          ),
          calls: calls,
        ),
      );
      final first = find.byKey(const Key('checkin_photo_0'));
      await tester.ensureVisible(first);
      await tester.pumpAndSettle();
      expect(find.text(l10nEn.checkinPhotosTitle), findsOneWidget);
      expect(find.text(l10nEn.checkinPhotosHint), findsOneWidget);
      expect(find.byKey(const Key('checkin_photo_2')), findsOneWidget);
      expect(
        find.bySemanticsLabel(l10nEn.checkinPhotoSelected('Side')),
        findsOneWidget,
      );
      expect(
        find.bySemanticsLabel(l10nEn.checkinPhotoNotSelected('Front')),
        findsOneWidget,
      );
      expect(tester.getSize(first).shortestSide, greaterThanOrEqualTo(48));
      await tester.tap(first);
      await tester.pumpAndSettle();
      expect(calls.log, ['photo:$_p1']);
    });

    testWidgets('no measurement: says so and links to add one', (tester) async {
      final calls = Calls();
      await tester.pumpApp(view(ready(data()), calls: calls));
      final add = find.byKey(const Key('checkin_add_measurement'));
      await tester.ensureVisible(add);
      expect(find.byKey(const Key('checkin_body_none')), findsOneWidget);
      await tester.tap(add);
      expect(calls.log, ['add']);
    });

    testWidgets('no link when the body screen is off', (tester) async {
      await tester.pumpApp(view(ready(data()), withAdd: false));
      expect(find.byKey(const Key('checkin_add_measurement')), findsNothing);
    });

    testWidgets('a shared measurement that is too old to send again is said', (
      tester,
    ) async {
      await tester.pumpApp(
        view(
          ready(
            data(
              state: openCheckinState(submitted: true),
              past: [sentCheckin(bodyShared: true)],
              form: const CheckinForm(mood: 4),
            ),
          ),
        ),
      );
      await tester.ensureVisible(find.byKey(const Key('checkin_body_card')));
      expect(find.byKey(const Key('checkin_body_dropped')), findsOneWidget);
    });
  });

  group('states', () {
    testWidgets('editing a sent check-in: "Sent" with the day, Update', (
      tester,
    ) async {
      await tester.pumpApp(
        view(
          ready(
            data(
              state: openCheckinState(submitted: true),
              past: [sentCheckin()],
              form: filled,
              entry: measurement,
            ),
          ),
        ),
      );
      expect(find.text(l10nEn.checkinSentNote('Sunday')), findsOneWidget);
      expect(find.text(l10nEn.checkinUpdate), findsOneWidget);
    });

    testWidgets('sending: the button says so and is off', (tester) async {
      await tester.pumpApp(
        view(
          ready(
            data(
              form: const CheckinForm(mood: 3),
              submit: const CheckinSending(),
            ),
          ),
        ),
      );
      expect(find.text(l10nEn.checkinSending), findsOneWidget);
      expect(
        tester
                .widget<AppPrimaryButton>(
                  find.byKey(const Key('checkin_submit')),
                )
                .onPressed !=
            null,
        isFalse,
      );
    });

    testWidgets('a failure shows under the status and Try again sends', (
      tester,
    ) async {
      final calls = Calls();
      await tester.pumpApp(
        view(
          ready(
            data(
              form: const CheckinForm(mood: 3),
              submit: const CheckinSendFailed(ServerFailure()),
            ),
          ),
          calls: calls,
        ),
      );
      expect(find.byKey(const Key('checkin_failure')), findsOneWidget);
      expect(find.text(l10nEn.retry), findsOneWidget);
      await tester.tap(find.byKey(const Key('checkin_submit')));
      expect(calls.log, ['submit']);
    });

    testWidgets('invalid_entry: the measurement message, the form is kept', (
      tester,
    ) async {
      await tester.pumpApp(
        view(
          ready(
            data(
              form: filled,
              entry: measurement,
              submit: const CheckinSendFailed(
                CheckinFailure(CheckinProblem.invalidEntry),
              ),
            ),
          ),
        ),
      );
      expect(find.text(l10nEn.checkinErrInvalidEntry), findsOneWidget);
      expect(find.text('Good week, the knee felt fine.'), findsOneWidget);
    });

    testWidgets('offline: the message shows and send is off', (tester) async {
      await tester.pumpApp(
        view(ready(data(form: filled, entry: measurement)), offline: true),
      );
      expect(find.text(l10nEn.checkinOffline), findsOneWidget);
      expect(
        tester
                .widget<AppPrimaryButton>(
                  find.byKey(const Key('checkin_submit')),
                )
                .onPressed !=
            null,
        isFalse,
      );
    });

    testWidgets('a network failure reads as offline, not as a bug', (
      tester,
    ) async {
      await tester.pumpApp(
        view(
          ready(
            data(
              form: const CheckinForm(mood: 3),
              submit: const CheckinSendFailed(NetworkFailure()),
            ),
          ),
        ),
      );
      expect(find.text(l10nEn.errorNetwork), findsOneWidget);
    });

    testWidgets('before the window: when it opens, no form, no send', (
      tester,
    ) async {
      await tester.pumpApp(
        view(
          ready(data(state: openCheckinState(open: false))),
          now: DateTime.utc(2026, 12, 15),
        ),
      );
      expect(find.text(l10nEn.checkinNotYetTitle('Friday')), findsOneWidget);
      expect(find.byKey(const Key('checkin_submit')), findsNothing);
      expect(find.byType(CheckinFaces), findsNothing);
    });

    testWidgets('after the window: closed, when the next one opens', (
      tester,
    ) async {
      await tester.pumpApp(
        view(
          ready(data(state: openCheckinState(open: false))),
          now: DateTime.utc(2026, 12, 22),
        ),
      );
      expect(find.text(l10nEn.checkinClosedTitle), findsOneWidget);
      expect(find.text(l10nEn.checkinClosedBody('Friday')), findsOneWidget);
      expect(find.byKey(const Key('checkin_submit')), findsNothing);
    });

    testWidgets('loading and a failed load', (tester) async {
      final calls = Calls();
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pumpApp(view(const AsyncLoading(), calls: calls));
      expect(find.byType(CheckinFaces), findsNothing);
      await tester.pumpApp(
        view(const AsyncError(ServerFailure(), StackTrace.empty), calls: calls),
      );
      await tester.tap(find.text(l10nEn.retry));
      expect(calls.log, ['retry']);
    });
  });

  group('past check-ins', () {
    testWidgets('empty list says so', (tester) async {
      await tester.pumpApp(view(ready(data())));
      await tester.ensureVisible(find.byKey(const Key('checkin_past')));
      expect(find.byKey(const Key('checkin_past_empty')), findsOneWidget);
    });

    testWidgets('the week, the mood, the badge and the reply', (tester) async {
      await tester.pumpApp(
        view(
          ready(data(state: openCheckinState(open: false), past: past)),
          now: DateTime.utc(2026, 12, 22),
        ),
      );
      expect(find.text(l10nEn.checkinPastWeek('Dec 5')), findsOneWidget);
      expect(find.text(l10nEn.checkinPastMood('Great')), findsOneWidget);
      expect(find.text(l10nEn.checkinCoachReplied), findsNWidgets(2));
      expect(find.text('Great work! Keep the same plan.'), findsOneWidget);
      expect(find.text('أحسنت، كمّل بنفس الخطة'), findsOneWidget);
    });

    testWidgets('a reply is laid out in the direction of its own words', (
      tester,
    ) async {
      await tester.pumpApp(
        view(
          ready(data(state: openCheckinState(open: false), past: past)),
          now: DateTime.utc(2026, 12, 22),
        ),
      );
      TextDirection? direction(String text) =>
          tester.widget<Text>(find.text(text)).textDirection;
      expect(direction('Great work! Keep the same plan.'), TextDirection.ltr);
      expect(direction('أحسنت، كمّل بنفس الخطة'), TextDirection.rtl);
    });

    testWidgets('a check-in with photos says how many and stops with them', (
      tester,
    ) async {
      final calls = Calls();
      await tester.pumpApp(
        view(
          ready(
            data(state: openCheckinState(open: false), past: pastWithPhotos),
          ),
          now: DateTime.utc(2026, 12, 22),
          calls: calls,
        ),
      );
      expect(find.text('Measurement shared · 2 photos'), findsOneWidget);
      expect(find.text('1 photo shared'), findsOneWidget);
      await tester.tap(find.byKey(const Key('checkin_stop_c4')));
      await tester.pumpAndSettle();
      expect(find.text(l10nEn.checkinStopSharingBodyPhotos), findsOneWidget);
      await tester.tap(find.byKey(const Key('checkin_stop_confirm')));
      await tester.pumpAndSettle();
      expect(calls.log, ['stop:c4']);
    });

    testWidgets('Stop sharing asks first, then reports the check-in', (
      tester,
    ) async {
      final calls = Calls();
      await tester.pumpApp(
        view(
          ready(data(state: openCheckinState(open: false), past: past)),
          now: DateTime.utc(2026, 12, 22),
          calls: calls,
        ),
      );
      expect(find.text(l10nEn.checkinBodyShared), findsOneWidget);
      await tester.tap(find.byKey(const Key('checkin_stop_c3')));
      await tester.pumpAndSettle();
      expect(find.text(l10nEn.checkinStopSharingTitle), findsOneWidget);
      // Keep sharing: nothing happens.
      await tester.tap(find.byKey(const Key('checkin_stop_keep')));
      await tester.pumpAndSettle();
      expect(calls.log, isEmpty);
      await tester.tap(find.byKey(const Key('checkin_stop_c3')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('checkin_stop_confirm')));
      await tester.pumpAndSettle();
      expect(calls.log, ['stop:c3']);
    });
  });

  group('the send button and the keyboard', () {
    testWidgets('pinned at the bottom; with the keyboard up it moves into '
        'the content so it never covers a field', (tester) async {
      await tester.pumpApp(view(ready(data(form: const CheckinForm(mood: 3)))));
      final submit = find.byKey(const Key('checkin_submit'));
      expect(submit, findsOneWidget);
      final screen = tester.view.physicalSize / tester.view.devicePixelRatio;
      // Pinned: its bottom is near the bottom of the screen.
      expect(tester.getBottomLeft(submit).dy, greaterThan(screen.height - 100));

      tester.view.viewInsets = FakeViewPadding(
        bottom: 300 * tester.view.devicePixelRatio,
      );
      addTearDown(tester.view.resetViewInsets);
      await tester.pumpAndSettle();
      // Still one button (not two), now inside the scrolling content: not in
      // the strip above the keyboard.
      expect(submit, findsOneWidget);
      expect(
        find.descendant(
          of: find.byType(SingleChildScrollView),
          matching: submit,
        ),
        findsOneWidget,
      );

      tester.view.resetViewInsets();
      await tester.pumpAndSettle();
      expect(
        find.descendant(
          of: find.byType(SingleChildScrollView),
          matching: submit,
        ),
        findsNothing,
        reason: 'pinned again',
      );
    });
  });

  testWidgets('pull to refresh asks to read again', (tester) async {
    final calls = Calls();
    await tester.pumpApp(view(ready(data()), calls: calls));
    await tester.drag(find.byType(SingleChildScrollView), const Offset(0, 400));
    await tester.pumpAndSettle();
    expect(calls.log, contains('refresh'));
  });

  screensUiTests({
    'checkin_open_empty': () => view(ready(data())),
    'checkin_open_measurement': () =>
        view(ready(data(entry: measurement, form: const CheckinForm(mood: 4)))),
    'checkin_editing': () => view(
      ready(
        data(
          state: openCheckinState(submitted: true),
          past: [sentCheckin()],
          form: filled,
          entry: measurement,
        ),
      ),
    ),
    'checkin_sent': () => view(
      ready(
        data(
          state: openCheckinState(submitted: true),
          past: [sentCheckin(reply: 'Well done, keep going!')],
          form: filled,
          entry: measurement,
          submit: const CheckinSentNow(),
        ),
      ),
    ),
    'checkin_photos_picked': () => view(
      ready(
        data(
          form: const CheckinForm(mood: 4, shareBody: true, photoIds: [_p2]),
          entry: measurement,
          photos: photos,
        ),
      ),
    ),
    'checkin_past_photos': () => view(
      ready(data(state: openCheckinState(open: false), past: pastWithPhotos)),
      now: DateTime.utc(2026, 12, 22),
    ),
    'checkin_not_yet': () => view(
      ready(data(state: openCheckinState(open: false), past: past)),
      now: DateTime.utc(2026, 12, 15),
    ),
    'checkin_closed': () => view(
      ready(data(state: openCheckinState(open: false), past: past)),
      now: DateTime.utc(2026, 12, 22),
    ),
    'checkin_submitting': () => view(
      ready(
        data(form: filled, entry: measurement, submit: const CheckinSending()),
      ),
    ),
    'checkin_error': () => view(
      ready(
        data(
          form: filled,
          entry: measurement,
          submit: const CheckinSendFailed(ServerFailure()),
        ),
      ),
    ),
    'checkin_invalid_entry': () => view(
      ready(
        data(
          form: filled,
          entry: measurement,
          submit: const CheckinSendFailed(
            CheckinFailure(CheckinProblem.invalidEntry),
          ),
        ),
      ),
    ),
    'checkin_offline': () =>
        view(ready(data(form: filled, entry: measurement)), offline: true),
    'checkin_load_error': () =>
        view(const AsyncError(NetworkFailure(), StackTrace.empty)),
    'checkin_notes_invalid': () =>
        view(ready(data(form: CheckinForm(mood: 3, notes: 'a' * 1200)))),
  });
}
