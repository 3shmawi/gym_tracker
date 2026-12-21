import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:gym_tracker/core/analytics/analytics.dart';
import 'package:gym_tracker/core/di/dependencies.dart';
import 'package:gym_tracker/core/network/app_failure.dart';
import 'package:gym_tracker/core/network/result.dart';
import 'package:gym_tracker/features/guide/domain/entities/guide_action.dart';
import 'package:gym_tracker/features/guide/domain/entities/guide_answer.dart';
import 'package:gym_tracker/features/guide/domain/usecases/ask_guide.dart';
import 'package:gym_tracker/features/guide/presentation/guide_analytics.dart';
import 'package:gym_tracker/features/guide/presentation/guide_providers.dart';
import 'package:gym_tracker/features/library/presentation/library_providers.dart';

/// The use case over the app's guide repository.
final askGuideProvider = Provider<AskGuide>(
  (ref) => AskGuide(Dependencies.guideRepository),
);

/// What the AI part of the help sheet shows.
sealed class GuideAiState {
  const new();
}

class GuideAiIdle extends GuideAiState {
  const new();
}

class GuideAiLoading extends GuideAiState {
  const new();
}

class GuideAiAnswered extends GuideAiState {
  const new(this.answer, {this.feedback});

  final GuideAnswer answer;

  /// `up` or `down` once the person rated this answer.
  final String? feedback;
}

class GuideAiFailed extends GuideAiState {
  const new(this.failure);

  final AppFailure failure;
}

final NotifierProvider<GuideAiController, GuideAiState>
guideAiControllerProvider =
    NotifierProvider.autoDispose<GuideAiController, GuideAiState>(
      GuideAiController.new,
    );

/// Asks the AI guide. The question text is never kept beyond the last
/// answered one (to skip a repeat) and never sent to analytics.
class GuideAiController extends Notifier<GuideAiState> {
  String? _lastAnswered;

  @override
  GuideAiState build() => const GuideAiIdle();

  Future<void> ask({
    required String q,
    required String screen,
    required String lang,
  }) async {
    final question = AskGuide.cleanQuestion(q);
    if (question.isEmpty) return;
    if (state is GuideAiLoading) return;
    if (question == _lastAnswered && state is GuideAiAnswered) return;
    state = const GuideAiLoading();
    unawaited(
      Analytics.capture(
        'guide_asked',
        GuideAnalytics.asked(screen: screen, lang: lang),
      ),
    );
    final available =
        ref.read(availableGuideActionsProvider).value ?? const <GuideAction>{};
    final ids = {for (final e in ref.read(exerciseLibraryProvider).all) e.id};
    final watch = Stopwatch()..start();
    final result = await ref
        .read(askGuideProvider)
        .call(
          q: question,
          lang: lang,
          screen: screen,
          available: available,
          exerciseIds: ids,
        );
    watch.stop();
    if (!ref.mounted) return;
    switch (result) {
      case Success(:final value):
        _lastAnswered = question;
        state = GuideAiAnswered(value);
        unawaited(
          Analytics.capture(
            'guide_answered',
            GuideAnalytics.answered(
              action: value.action,
              latencyMs: watch.elapsedMilliseconds,
            ),
          ),
        );
      case Failed(:final failure):
        state = GuideAiFailed(failure);
        unawaited(
          Analytics.capture('guide_failed', GuideAnalytics.failed(failure)),
        );
    }
  }

  /// Rates the current answer; once per answer. [value] is `up` or `down`.
  void feedback(String value) {
    final current = state;
    if (current is! GuideAiAnswered || current.feedback != null) return;
    state = GuideAiAnswered(current.answer, feedback: value);
    unawaited(
      Analytics.capture(
        'guide_feedback',
        GuideAnalytics.feedback(action: current.answer.action, value: value),
      ),
    );
  }
}
