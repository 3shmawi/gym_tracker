import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:gym_tracker/core/network/app_failure.dart';
import 'package:gym_tracker/core/widgets/state_views.dart';
import 'package:gym_tracker/features/workout/domain/entities/exercise_history.dart';
import 'package:gym_tracker/features/workout/domain/usecases/get_exercise_history.dart';
import 'package:gym_tracker/features/workout/presentation/progress_view.dart';

import '../../../helpers/cardio_samples.dart';
import '../../../helpers/guide_ask.dart';
import '../../../helpers/pump_app.dart';
import '../../../helpers/ui_check.dart';
import 'progress_samples.dart';

Widget view(
  AsyncValue<List<ExerciseProgress>?> state, {
  ValueChanged<String>? onOpen,
  VoidCallback? onRetry,
  VoidCallback? onOpenHelp,
  bool helpDot = false,
  Widget? Function(String, {required bool error})? askLink,
}) => ProgressView(
  onOpenHelp: onOpenHelp,
  helpDot: helpDot,
  askLink: askLink,
  state: state,
  onRetry: onRetry ?? () {},
  onOpen: onOpen ?? (_) {},
);

/// Finds text ignoring the LTR isolates around numbers.
Finder plain(String text) => find.byWidgetPredicate(
  (w) => w is Text && w.data?.replaceAll(RegExp('[\u2066\u2069]'), '') == text,
);

void main() {
  group('ProgressView', () {
    testWidgets('first → latest heaviest, workouts and the gain', (
      tester,
    ) async {
      await tester.pumpApp(view(AsyncData(progressOverview())));
      expect(find.text('Progress'), findsOneWidget);
      expect(find.text('Flat Dumbbell Press'), findsOneWidget);
      expect(plain('20 kg → 22.5 kg · 4 workouts'), findsOneWidget);
      expect(plain('↑ +2.5'), findsOneWidget);
      expect(plain('↑ +7.5'), findsOneWidget);
      // Row: 50 → 50 = same.
      expect(find.text('Same'), findsOneWidget);
      expect(find.text('Not done yet'), findsWidgets);
    });

    testWidgets('cardio: the latest best round and its change', (tester) async {
      await tester.pumpApp(
        view(
          AsyncData(
            const GetExerciseHistory().overview(cardioPlan, runSessions),
          ),
        ),
      );
      Finder words(String text) => find.byWidgetPredicate(
        (w) =>
            w is Text &&
            w.data?.replaceAll(RegExp('[\u2066-\u2069]'), '') == text,
      );
      expect(words('5 km · 29:40 · 3 workouts'), findsOneWidget);
      expect(words('1:20 faster'), findsOneWidget);
      final handle = tester.ensureSemantics();
      final node = tester.getSemantics(
        find.byKey(const Key('progress_outdoor_run')),
      );
      expect(node.label, contains('29 minutes 40 seconds, 5 kilometres'));
      expect(node.label, contains('1 minute 20 seconds faster'));
      handle.dispose();
    });

    testWidgets('tapping an exercise opens its history', (tester) async {
      String? opened;
      await tester.pumpApp(
        view(AsyncData(progressOverview()), onOpen: (id) => opened = id),
      );
      await tester.tap(find.text('Wide Lat Pulldown'));
      expect(opened, 'wide_lat_pulldown');
    });

    testWidgets('day chips show one plan day at a time', (tester) async {
      await tester.pumpApp(view(AsyncData(progressOverview())));
      expect(find.byKey(const Key('progress_day_all')), findsOneWidget);
      // Wide Lat Pulldown is on day 1 only.
      expect(find.text('Wide Lat Pulldown'), findsOneWidget);
      await tester.tap(find.byKey(const Key('progress_day_2')));
      await tester.pumpAndSettle();
      expect(find.text('Wide Lat Pulldown'), findsNothing);
      await tester.tap(find.byKey(const Key('progress_day_1')));
      await tester.pumpAndSettle();
      expect(find.text('Wide Lat Pulldown'), findsOneWidget);
      await tester.tap(find.byKey(const Key('progress_day_all')));
      await tester.pumpAndSettle();
      expect(find.text('Wide Lat Pulldown'), findsOneWidget);
    });

    testWidgets('no workouts yet: empty state', (tester) async {
      await tester.pumpApp(view(AsyncData(progressOverview(const []))));
      expect(
        find.text('Finish a workout to see your progress here.'),
        findsOneWidget,
      );
    });

    testWidgets('no plan: empty state', (tester) async {
      await tester.pumpApp(view(const AsyncData(null)));
      expect(find.byType(EmptyView), findsOneWidget);
    });

    testWidgets('error: retry', (tester) async {
      var retried = 0;
      await tester.pumpApp(
        view(
          const AsyncError(NetworkFailure(), StackTrace.empty),
          onRetry: () => retried++,
        ),
      );
      await tester.tap(find.text('Try again'));
      expect(retried, 1);
    });

    testWidgets('loading', (tester) async {
      await tester.pumpApp(view(const AsyncLoading()));
      expect(find.byType(LoadingView), findsOneWidget);
    });

    testWidgets('Arabic: arrow points to the latest', (tester) async {
      await tester.pumpApp(
        view(AsyncData(progressOverview())),
        locale: const Locale('ar'),
      );
      expect(find.text('تقدّمك'), findsOneWidget);
      expect(plain('20 كجم ← 22.5 كجم · 4 تمارين'), findsOneWidget);
    });

    testWidgets('accessible: rows are buttons with a hint', (tester) async {
      await tester.pumpApp(view(AsyncData(progressOverview())));
      final handle = tester.ensureSemantics();
      final node = tester.getSemantics(
        find.byKey(const Key('progress_flat_db_press')),
      );
      expect(node.hint, 'Shows every time you did it');
      handle.dispose();
    });
  });

  group('help', () {
    testWidgets('the ? button shows only with a callback', (tester) async {
      await tester.pumpApp(view(AsyncData(progressOverview())));
      expect(find.byKey(const Key('progress_help_button')), findsNothing);
      var opened = 0;
      await tester.pumpApp(
        view(AsyncData(progressOverview()), onOpenHelp: () => opened++),
      );
      await tester.tap(find.byKey(const Key('progress_help_button')));
      expect(opened, 1);
    });

    testWidgets('the dot shows only when asked', (tester) async {
      await tester.pumpApp(
        view(AsyncData(progressOverview()), onOpenHelp: () {}),
      );
      expect(find.byKey(const Key('app_icon_button_dot')), findsNothing);
      await tester.pumpApp(
        view(AsyncData(progressOverview()), onOpenHelp: () {}, helpDot: true),
      );
      expect(find.byKey(const Key('app_icon_button_dot')), findsOneWidget);
    });

    testWidgets('each empty and error state asks its question', (tester) async {
      final asked = <(String, bool)>[];
      final link = recordingAskLink(asked);
      Future<void> show(AsyncValue<List<ExerciseProgress>?> state) =>
          tester.pumpApp(view(state, askLink: link));

      await show(const AsyncData(null));
      expect(asked.last, (l10nEn.guideAskProgressEmpty, false));
      await show(AsyncData(progressOverview(const [])));
      expect(asked.last, (l10nEn.guideAskProgressEmpty, false));
      await show(const AsyncError(NetworkFailure(), StackTrace.empty));
      expect(asked.last, (l10nEn.guideAskError, true));
      expect(find.byKey(const Key('test_ask_link')), findsOneWidget);
    });
  });

  screensUiTests({
    'progress_cardio': () => view(
      AsyncData(
        const GetExerciseHistory().overview(cardioPlan, [
          ...runSessions,
          ...cardioSessions,
        ]),
      ),
    ),
    'progress_help_dot': () => withGuideOn(
      view(
        AsyncData(progressOverview()),
        onOpenHelp: () {},
        helpDot: true,
        askLink: realAskLink,
      ),
    ),
    'progress_empty_ask': () => withGuideOn(
      view(
        AsyncData(progressOverview(const [])),
        onOpenHelp: () {},
        askLink: realAskLink,
      ),
    ),
    'progress_error_ask': () => withGuideOn(
      view(
        const AsyncError(NetworkFailure(), StackTrace.empty),
        onOpenHelp: () {},
        askLink: realAskLink,
      ),
    ),
    'progress': () => view(AsyncData(progressOverview())),
    'progress_empty': () => view(AsyncData(progressOverview(const []))),
    'progress_error': () =>
        view(const AsyncError(NetworkFailure(), StackTrace.empty)),
  });
}
