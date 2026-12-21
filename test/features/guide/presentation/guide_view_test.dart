import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:gym_tracker/core/network/app_failure.dart';
import 'package:gym_tracker/core/ui/app_ui.dart';
import 'package:gym_tracker/features/guide/domain/entities/guide_action.dart';
import 'package:gym_tracker/features/guide/presentation/guide_consent.dart';
import 'package:gym_tracker/features/guide/presentation/guide_texts.dart';
import 'package:gym_tracker/features/guide/presentation/guide_view.dart';
import 'package:gym_tracker/l10n/l10n.dart';

import '../../../helpers/pump_app.dart';
import '../../../helpers/ui_check.dart';

const _plan = GuideItem(
  action: GuideAction.changePlan,
  title: 'Change my plan',
  steps: 'Open your plan and tap a day to change its exercises.',
);
const _workout = GuideItem(
  action: GuideAction.startWorkout,
  title: 'Start a workout',
  steps: "Open the home screen and tap Start to begin today's workout.",
);
const _progress = GuideItem(
  action: GuideAction.seeProgress,
  title: 'See my progress',
  steps: 'Open Progress to see your workouts and how your lifts changed.',
);

Widget view({
  GuideStatus status = GuideStatus.suggestions,
  List<GuideItem> items = const [_plan, _workout, _progress],
  ValueChanged<GuideItem>? onOpen,
  ValueChanged<String>? onChanged,
  VoidCallback? onRetry,
  String query = '',
  AppFailure? failure,
  GuideAiStatus aiStatus = GuideAiStatus.hidden,
  GuideAiView ai = const GuideAiView.idle(),
  VoidCallback? onAsk,
  ValueChanged<GuideItem>? onAnswerOpen,
  ValueChanged<String>? onFeedback,
  VoidCallback? onAiRetry,
}) => AppScaffold(
  body: Align(
    alignment: Alignment.bottomCenter,
    child: GuideView(
      searchController: TextEditingController(text: query),
      status: status,
      items: items,
      failure: failure,
      onChanged: onChanged ?? (_) {},
      onOpen: onOpen ?? (_) {},
      onRetry: onRetry,
      aiStatus: aiStatus,
      ai: ai,
      onAsk: onAsk,
      onAnswerOpen: onAnswerOpen,
      onFeedback: onFeedback,
      onAiRetry: onAiRetry,
    ),
  ),
);

/// The loading logo loops forever; screenshots need a still frame, so they run
/// with Reduce Motion.
Widget _still(Widget child) => Builder(
  builder: (context) => MediaQuery(
    data: MediaQuery.of(context).copyWith(disableAnimations: true),
    child: child,
  ),
);

void main() {
  group(GuideView, () {
    testWidgets('suggestions: label and one compact row each', (tester) async {
      await tester.pumpApp(view());
      expect(find.text(l10nEn.guideTitle), findsOneWidget);
      expect(find.text(l10nEn.guideSuggested), findsOneWidget);
      expect(find.text('Change my plan'), findsOneWidget);
      expect(find.byKey(const Key('guide_search')), findsOneWidget);
      // Rows, not cards with a big Open button: the whole row opens.
      expect(find.byType(AppMenuRow), findsNWidgets(3));
      expect(find.text(l10nEn.guideOpen), findsNothing);
      // The counter shows only near the limit.
      expect(find.text('0/300'), findsNothing);
    });

    testWidgets('the counter shows near the limit', (tester) async {
      await tester.pumpApp(view());
      await tester.enterText(find.byKey(const Key('guide_search')), 'a' * 260);
      await tester.pump();
      expect(find.text('260/300'), findsOneWidget);
    });

    testWidgets('the keyboard-mic tip shows only when the AI can answer', (
      tester,
    ) async {
      await tester.pumpApp(view());
      expect(find.text(l10nEn.guideVoiceTip), findsNothing);
      await tester.pumpApp(view(aiStatus: GuideAiStatus.ready));
      expect(find.text(l10nEn.guideVoiceTip), findsOneWidget);
    });

    testWidgets('Open reports the item', (tester) async {
      GuideItem? opened;
      await tester.pumpApp(view(onOpen: (i) => opened = i));
      await tester.tap(find.byKey(const Key('guide_open_startWorkout')));
      expect(opened?.action, GuideAction.startWorkout);
    });

    testWidgets('typing reports the text', (tester) async {
      String? typed;
      await tester.pumpApp(view(onChanged: (t) => typed = t));
      await tester.enterText(find.byKey(const Key('guide_search')), 'plan');
      expect(typed, 'plan');
    });

    testWidgets('results: no "Suggested" label', (tester) async {
      await tester.pumpApp(
        view(status: GuideStatus.results, items: const [_plan], query: 'plan'),
      );
      expect(find.text(l10nEn.guideSuggested), findsNothing);
      expect(find.byKey(const Key('guide_open_changePlan')), findsOneWidget);
    });

    testWidgets('no results: the empty message and detail', (tester) async {
      await tester.pumpApp(
        view(status: GuideStatus.empty, items: const [], query: 'zzz'),
      );
      expect(find.text(l10nEn.guideNoResults), findsOneWidget);
      expect(find.text(l10nEn.guideNoResultsDetail), findsOneWidget);
      expect(find.text(l10nEn.guideOpen), findsNothing);
    });

    testWidgets('error: retry is offered', (tester) async {
      var retries = 0;
      await tester.pumpApp(
        view(
          status: GuideStatus.error,
          items: const [],
          failure: const NetworkFailure(),
          onRetry: () => retries++,
        ),
      );
      await tester.tap(find.text(l10nEn.retry));
      expect(retries, 1);
    });

    testWidgets('loading: no cards', (tester) async {
      await tester.pump();
      await tester.pumpApp(view(status: GuideStatus.loading, items: const []));
      expect(find.text(l10nEn.guideOpen), findsNothing);
      expect(find.byType(GuideView), findsOneWidget);
    });
  });

  group('AI answers', () {
    const answer = GuideAiView.answer(
      text: 'Open your plan and tap a day.',
      action: _plan,
    );

    testWidgets('hidden: nothing of the AI shows', (tester) async {
      await tester.pumpApp(view(query: 'plan', ai: answer));
      expect(find.byKey(const Key('guide_ask')), findsNothing);
      expect(find.byKey(const Key('guide_ai_answer')), findsNothing);
      expect(find.byKey(const Key('guide_ai_note')), findsNothing);
    });

    testWidgets('ready: Ask shows only with text, and reports', (tester) async {
      var asked = 0;
      await tester.pumpApp(
        view(aiStatus: GuideAiStatus.ready, onAsk: () => asked++),
      );
      expect(find.byKey(const Key('guide_ask')), findsNothing);
      await tester.pumpApp(
        view(
          query: 'plan',
          aiStatus: GuideAiStatus.ready,
          onAsk: () => asked++,
        ),
      );
      await tester.tap(find.byKey(const Key('guide_ask')));
      expect(asked, 1);
      expect(find.text(l10nEn.guideAsk), findsOneWidget);
      // The G0 list stays.
      expect(find.byKey(const Key('guide_item_changePlan')), findsOneWidget);
    });

    testWidgets('Send on the keyboard asks', (tester) async {
      var asked = 0;
      await tester.pumpApp(
        view(
          query: 'plan',
          aiStatus: GuideAiStatus.ready,
          onAsk: () => asked++,
        ),
      );
      await tester.showKeyboard(find.byKey(const Key('guide_search')));
      await tester.testTextInput.receiveAction(TextInputAction.send);
      expect(asked, 1);
    });

    testWidgets('answer: text, Open, rating once, disclaimer', (tester) async {
      GuideItem? opened;
      final rated = <String>[];
      await tester.pumpApp(
        view(
          query: 'plan',
          aiStatus: GuideAiStatus.ready,
          ai: answer,
          onAnswerOpen: (i) => opened = i,
          onFeedback: rated.add,
        ),
      );
      expect(find.text('Open your plan and tap a day.'), findsOneWidget);
      expect(find.text(l10nEn.guideAiDisclaimer), findsOneWidget);
      await tester.tap(find.byKey(const Key('guide_ai_open')));
      expect(opened?.action, GuideAction.changePlan);
      await tester.tap(find.byKey(const Key('guide_feedback_up')));
      await tester.tap(find.byKey(const Key('guide_feedback_down')));
      expect(rated, ['up', 'down']);
    });

    testWidgets('a rated answer no longer reports', (tester) async {
      final rated = <String>[];
      await tester.pumpApp(
        view(
          query: 'plan',
          aiStatus: GuideAiStatus.ready,
          ai: const GuideAiView.answer(text: 'ok', feedback: 'up'),
          onFeedback: rated.add,
        ),
      );
      await tester.tap(find.byKey(const Key('guide_feedback_down')));
      expect(rated, isEmpty);
      expect(find.byKey(const Key('guide_ai_open')), findsNothing);
    });

    testWidgets('busy and failed offer retry; quota does not', (tester) async {
      var retries = 0;
      for (final (problem, retry) in [
        (GuideProblem.busy, true),
        (GuideProblem.failed, true),
        (GuideProblem.quota, false),
        (GuideProblem.unavailable, false),
      ]) {
        await tester.pumpApp(
          view(
            query: 'plan',
            aiStatus: GuideAiStatus.ready,
            ai: GuideAiView.failed(GuideFailure(problem)),
            onAiRetry: () => retries++,
          ),
        );
        expect(
          find.byKey(const Key('guide_ai_retry')),
          retry ? findsOneWidget : findsNothing,
          reason: problem.name,
        );
      }
      await tester.pumpApp(
        view(
          query: 'plan',
          aiStatus: GuideAiStatus.ready,
          ai: const GuideAiView.failed(GuideFailure(GuideProblem.busy)),
          onAiRetry: () => retries++,
        ),
      );
      await tester.tap(find.byKey(const Key('guide_ai_retry')));
      expect(retries, 1);
    });

    testWidgets('another failure shows the error view with retry', (
      tester,
    ) async {
      var retries = 0;
      await tester.pumpApp(
        view(
          query: 'plan',
          aiStatus: GuideAiStatus.ready,
          ai: const GuideAiView.failed(NetworkFailure()),
          onAiRetry: () => retries++,
        ),
      );
      await tester.tap(find.text(l10nEn.retry));
      expect(retries, 1);
    });

    testWidgets('status notes replace the Ask button', (tester) async {
      for (final (status, text) in [
        (GuideAiStatus.signedOut, l10nEn.guideAiSignedOut),
        (GuideAiStatus.region, l10nEn.guideAiRegion),
        (GuideAiStatus.offline, l10nEn.guideAiOffline),
        (GuideAiStatus.declined, l10nEn.guideAiDeclined),
      ]) {
        await tester.pumpApp(view(query: 'plan', aiStatus: status));
        expect(find.text(text), findsOneWidget, reason: status.name);
        expect(find.byKey(const Key('guide_ask')), findsNothing);
      }
    });
  });

  // The screenshots show the real texts in each variant's language.
  Widget localized(
    List<GuideAction> actions, {
    GuideStatus status = GuideStatus.suggestions,
    String query = '',
  }) => Builder(
    builder: (context) => view(
      status: status,
      query: query,
      items: [
        for (final a in actions)
          GuideItem(
            action: a,
            title: context.l10n.guideTitleOf(a),
            steps: context.l10n.guideStepsOf(a),
          ),
      ],
    ),
  );

  Widget aiView({
    GuideAiStatus status = GuideAiStatus.ready,
    GuideAiView ai = const GuideAiView.idle(),
    VoidCallback? onAiRetry,
  }) => view(
    query: 'plan',
    status: GuideStatus.results,
    items: const [_plan],
    aiStatus: status,
    ai: ai,
    onAsk: () {},
    onAiRetry: onAiRetry,
  );

  screensUiTests({
    'guide_suggestions': () => localized(const [
      GuideAction.changePlan,
      GuideAction.startWorkout,
      GuideAction.seeProgress,
    ]),
    'guide_results': () => localized(
      const [GuideAction.changePlan, GuideAction.startWorkout],
      status: GuideStatus.results,
      query: 'plan',
    ),
    'guide_no_results': () =>
        view(status: GuideStatus.empty, items: const [], query: 'zzz'),
    'guide_loading': () =>
        _still(view(status: GuideStatus.loading, items: const [])),
    'guide_error': () => view(
      status: GuideStatus.error,
      items: const [],
      failure: const NetworkFailure(),
      onRetry: () {},
    ),
    'guide_ai_ready': aiView,
    'guide_ai_loading': () => _still(aiView(ai: const GuideAiView.loading())),
    'guide_ai_answer': () => aiView(
      ai: const GuideAiView.answer(
        text: 'Open your plan and tap a day to change its exercises.',
        action: _plan,
      ),
    ),
    'guide_ai_error': () => aiView(
      ai: const GuideAiView.failed(NetworkFailure()),
      onAiRetry: () {},
    ),
    'guide_ai_quota': () =>
        aiView(ai: const GuideAiView.failed(GuideFailure(GuideProblem.quota))),
    'guide_ai_busy': () => aiView(
      ai: const GuideAiView.failed(GuideFailure(GuideProblem.busy)),
      onAiRetry: () {},
    ),
    'guide_ai_unavailable': () => aiView(
      ai: const GuideAiView.failed(GuideFailure(GuideProblem.unavailable)),
    ),
    'guide_ai_signed_out': () => aiView(status: GuideAiStatus.signedOut),
    'guide_ai_region': () => aiView(status: GuideAiStatus.region),
    'guide_ai_offline': () => aiView(status: GuideAiStatus.offline),
    'guide_ai_declined': () => aiView(status: GuideAiStatus.declined),
  });
}
