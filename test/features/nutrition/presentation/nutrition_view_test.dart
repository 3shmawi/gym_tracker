import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:gym_tracker/core/network/app_failure.dart';
import 'package:gym_tracker/core/widgets/state_views.dart';
import 'package:gym_tracker/features/nutrition/domain/entities/nutrition_day.dart';
import 'package:gym_tracker/features/nutrition/domain/entities/nutrition_plan.dart';
import 'package:gym_tracker/features/nutrition/domain/entities/nutrition_targets.dart';
import 'package:gym_tracker/features/nutrition/presentation/nutrition_controller.dart';
import 'package:gym_tracker/features/nutrition/presentation/nutrition_view.dart';

import '../../../helpers/pump_app.dart';
import '../../../helpers/ui_check.dart';
import 'samples.dart';

NutritionView view(
  AsyncValue<NutritionData> state, {
  VoidCallback? onRetry,
  ValueChanged<String>? onSelectDay,
  ValueChanged<NutritionAnswer>? onAnswer,
  ValueChanged<int>? onWater,
  VoidCallback? onGotIt,
  VoidCallback? onSetTargets,
  VoidCallback? onMessageCoach,
}) => NutritionView(
  state: state,
  onRetry: onRetry ?? () {},
  onSelectDay: onSelectDay ?? (_) {},
  onAnswer: onAnswer ?? (_) {},
  onWater: onWater ?? (_) {},
  onGotIt: onGotIt ?? () {},
  onSetTargets: onSetTargets ?? () {},
  onOptions: () {},
  onMessageCoach: onMessageCoach,
);

/// Everything a target number could look like.
void expectNoTargetNumbers(WidgetTester tester) {
  for (final text in tester.widgetList<Text>(find.byType(Text))) {
    final value = text.data ?? text.textSpan?.toPlainText() ?? '';
    for (final number in ['2,110', '160', '220', '65', 'kcal']) {
      expect(value, isNot(contains(number)), reason: value);
    }
  }
}

void main() {
  final hostileNote =
      '<a href="https://evil.example">x</a> \u202Egnp.exe '
              "'; DROP TABLE x;-- "
          .padRight(500, 'ا');

  testWidgets('targets, the coach note and the answers', (tester) async {
    final answers = <NutritionAnswer>[];
    final water = <int>[];
    String? day;
    await tester.pumpApp(
      view(
        loaded(nutritionData()),
        onAnswer: answers.add,
        onWater: water.add,
        onSelectDay: (d) => day = d,
      ),
    );
    expect(find.textContaining('2,110'), findsOneWidget);
    expect(find.textContaining('160'), findsOneWidget);
    expect(find.byKey(const Key('nutrition_note')), findsOneWidget);
    expect(find.text(l10nEn.nutritionHowToday), findsOneWidget);
    expect(find.text(l10nEn.nutritionNotToday), findsOneWidget);
    await tester.ensureVisible(
      find.byKey(const Key('nutrition_answer_partly')),
    );
    await tester.tap(find.byKey(const Key('nutrition_answer_partly')));
    await tester.ensureVisible(find.byKey(const Key('nutrition_water_add')));
    await tester.tap(find.byKey(const Key('nutrition_water_add')));
    await tester.tap(find.byKey(const Key('nutrition_water_remove')));
    await tester.scrollUntilVisible(
      find.byKey(const Key('nutrition_day_2026-12-16')),
      -200,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.tap(find.byKey(const Key('nutrition_day_2026-12-16')));
    expect(answers, [NutritionAnswer.partly]);
    expect(water, [250, -250]);
    expect(day, '2026-12-16');
  });

  testWidgets('a day says its date and state', (tester) async {
    final semantics = tester.ensureSemantics();
    await tester.pumpApp(view(loaded(nutritionData())));
    expect(
      find.bySemanticsLabel(
        l10nEn.nutritionDayState(
          'Thursday, December 17',
          l10nEn.nutritionDidntFollow,
        ),
      ),
      findsOneWidget,
    );
    expect(
      find.bySemanticsLabel(
        l10nEn.nutritionDayState(
          'Friday, December 18',
          l10nEn.nutritionNotLogged,
        ),
      ),
      findsOneWidget,
    );
    semantics.dispose();
  });

  testWidgets('an earlier day asks about that day', (tester) async {
    await tester.pumpApp(view(loaded(nutritionData(selected: '2026-12-17'))));
    expect(find.text(l10nEn.nutritionHowDay('Thursday')), findsOneWidget);
    expect(find.text(l10nEn.nutritionDidntFollow), findsOneWidget);
    expect(find.byKey(const Key('nutrition_water_remove')), findsNothing);
  });

  testWidgets('water over the target fills the bar, no more', (tester) async {
    await tester.pumpApp(
      view(
        loaded(
          nutritionData(
            byDay: {'2026-12-20': sampleDay('2026-12-20', waterMl: 20000)},
          ),
        ),
      ),
    );
    await tester.scrollUntilVisible(
      find.byKey(const Key('nutrition_water_bar')),
      200,
      scrollable: find.byType(Scrollable).first,
    );
    expect(
      tester
          .widget<FractionallySizedBox>(
            find.byKey(const Key('nutrition_water_bar')),
          )
          .widthFactor,
      1,
    );
    expect(find.textContaining('20'), findsWidgets);
    expect(tester.takeException(), isNull);
  });

  testWidgets('no water target: the amount alone, no bar', (tester) async {
    await tester.pumpApp(
      view(
        loaded(
          nutritionData(
            coach: false,
            plan: const NutritionPlan(
              targets: NutritionTargets(protein: 160, carbs: 220, fat: 65),
              version: 0,
            ),
          ),
        ),
      ),
    );
    await tester.scrollUntilVisible(
      find.byKey(const Key('nutrition_footer')),
      200,
      scrollable: find.byType(Scrollable).first,
    );
    expect(find.byKey(const Key('nutrition_water_bar')), findsNothing);
    expect(find.textContaining(l10nEn.nutritionOnlyYou), findsOneWidget);
  });

  testWidgets('hide calories: no target number anywhere', (tester) async {
    await tester.pumpApp(view(loaded(nutritionData(hide: true))));
    expect(find.byKey(const Key('nutrition_calories')), findsNothing);
    expect(find.byKey(const Key('nutrition_note')), findsOneWidget);
    expect(find.byKey(const Key('nutrition_answer_followed')), findsOneWidget);
    expectNoTargetNumbers(tester);
    await tester.drag(find.byType(ListView), const Offset(0, -600));
    await tester.pumpAndSettle();
    expectNoTargetNumbers(tester);
  });

  testWidgets('a hostile note and name stay plain text', (tester) async {
    tester.view
      ..physicalSize = const Size(960, 1704)
      ..devicePixelRatio = 3;
    addTearDown(tester.view.reset);
    await tester.pumpApp(
      view(
        loaded(
          nutritionData(
            coachGym: '<b>${'Very long name ' * 10}</b>',
            plan: NutritionPlan(
              membershipId: 'cm1',
              targets: sampleTargets,
              version: 3,
              seenVersion: 2,
              note: hostileNote,
            ),
          ),
        ),
      ),
    );
    expect(tester.takeException(), isNull);
    await tester.scrollUntilVisible(
      find.text(hostileNote),
      200,
      scrollable: find.byType(Scrollable).first,
    );
    expect(tester.takeException(), isNull);
    expect(tester.widget(find.text(hostileNote)), isA<Text>());
  });

  testWidgets('states: loading, error, no plan, nothing set', (tester) async {
    var retries = 0;
    var sets = 0;
    var messages = 0;
    await tester.pumpApp(view(const AsyncLoading()));
    expect(find.byType(LoadingView), findsOneWidget);
    await tester.pumpApp(
      view(
        const AsyncError(NutritionUnavailableFailure(), StackTrace.empty),
        onRetry: () => retries++,
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text(l10nEn.nutritionUnavailable), findsOneWidget);
    await tester.tap(find.text(l10nEn.retry));
    await tester.pumpApp(
      view(
        loaded(nutritionData(noPlan: true)),
        onMessageCoach: () => messages++,
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text(l10nEn.nutritionNoPlanTitle), findsOneWidget);
    await tester.tap(find.byKey(const Key('nutrition_message_coach')));
    await tester.pumpApp(view(loaded(nutritionData(noPlan: true))));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('nutrition_message_coach')), findsNothing);
    await tester.pumpApp(
      view(
        loaded(nutritionData(coach: false, noPlan: true)),
        onSetTargets: () => sets++,
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('nutrition_set_targets')));
    expect((retries, sets, messages), (1, 1, 1));
  });

  testWidgets('the coach changed the plan: Got it', (tester) async {
    var got = 0;
    await tester.pumpApp(
      view(
        loaded(
          nutritionData(
            plan: const NutritionPlan(
              membershipId: 'cm1',
              targets: sampleTargets,
              version: 3,
              seenVersion: 2,
            ),
          ),
        ),
        onGotIt: () => got++,
      ),
    );
    await tester.tap(find.byKey(const Key('nutrition_got_it')));
    expect(got, 1);
  });

  screensUiTests({
    'nutrition': () => view(loaded(nutritionData())),
    'nutrition_hide_calories': () => view(loaded(nutritionData(hide: true))),
    'nutrition_updated': () => view(
      loaded(
        nutritionData(
          selected: '2026-12-17',
          plan: const NutritionPlan(
            membershipId: 'cm1',
            targets: sampleTargets,
            version: 3,
            seenVersion: 2,
          ),
        ),
      ),
    ),
    'nutrition_no_plan': () =>
        view(loaded(nutritionData(noPlan: true)), onMessageCoach: () {}),
    'nutrition_no_targets': () =>
        view(loaded(nutritionData(coach: false, noPlan: true))),
    'nutrition_error': () =>
        view(const AsyncError(NutritionUnavailableFailure(), StackTrace.empty)),
  });
}
