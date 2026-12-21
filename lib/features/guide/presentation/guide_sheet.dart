import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:gym_tracker/core/analytics/analytics.dart';
import 'package:gym_tracker/core/network/app_failure.dart';
import 'package:gym_tracker/core/router/app_route_name.dart';
import 'package:gym_tracker/core/ui/app_ui.dart';
import 'package:gym_tracker/features/guide/domain/entities/guide_action.dart';
import 'package:gym_tracker/features/guide/domain/entities/guide_answer.dart';
import 'package:gym_tracker/features/guide/domain/usecases/ask_guide.dart';
import 'package:gym_tracker/features/guide/presentation/guide_ai_controller.dart';
import 'package:gym_tracker/features/guide/presentation/guide_consent.dart';
import 'package:gym_tracker/features/guide/presentation/guide_consent_sheet.dart';
import 'package:gym_tracker/features/guide/presentation/guide_controller.dart';
import 'package:gym_tracker/features/guide/presentation/guide_discovery.dart';
import 'package:gym_tracker/features/guide/presentation/guide_providers.dart';
import 'package:gym_tracker/features/guide/presentation/guide_spotlight.dart';
import 'package:gym_tracker/features/guide/presentation/guide_texts.dart';
import 'package:gym_tracker/features/guide/presentation/guide_view.dart';
import 'package:gym_tracker/l10n/l10n.dart';

/// How long typing must stop before a search is counted in analytics.
const guideSearchDebounce = Duration(milliseconds: 800);

String? _screenName(BuildContext context) {
  try {
    return GoRouterState.of(context).topRoute?.name;
    // Not inside a route (widget tests): the screen is unknown.
  } on Object {
    return null;
  }
}

/// Opens the help sheet. The screen name is read **before** the sheet opens:
/// inside the modal, the context belongs to the sheet, not to the screen.
///
/// [query] starts the sheet with that text in the field and its results (the
/// AI is not called until the person presses Ask). [source] is where the
/// sheet was opened from, for analytics: `top_bar`, `empty_state`,
/// `error_state` or `settings`.
Future<void> showGuideSheet(
  BuildContext context, {
  String? query,
  String source = 'top_bar',
}) {
  final screen = _screenName(context);
  final router = GoRouter.of(context);
  unawaited(
    Analytics.capture('guide_opened', {
      'screen': screen ?? 'unknown',
      'source': source,
    }),
  );
  // Opened once from anywhere: the "new" dot on the help buttons goes away.
  unawaited(
    ProviderScope.containerOf(
      context,
      listen: false,
    ).read(guideDiscoveryDotProvider.notifier).markSeen(),
  );
  return showAppSheet<void>(
    context: context,
    // Its providers are auto-dispose: they live only as long as the sheet.
    builder: (_) =>
        GuideSheet(screen: screen, router: router, initialQuery: query),
  );
}

/// The help sheet: search, suggestions, results. Opening an action closes
/// the sheet, then the router opens the screen (with the spotlight when the
/// action has a target).
class GuideSheet extends ConsumerStatefulWidget {
  const new({
    required this.screen,
    required this.router,
    this.initialQuery,
    super.key,
  });

  /// The route name of the screen the sheet was opened from.
  final String? screen;
  final GoRouter router;

  /// A question to start with (the empty and error states' help link).
  final String? initialQuery;

  @override
  ConsumerState<GuideSheet> createState() => _GuideSheetState();
}

class _GuideSheetState extends ConsumerState<GuideSheet> {
  final _search = TextEditingController();
  Timer? _debounce;

  String get _screen => widget.screen ?? 'unknown';

  @override
  void initState() {
    super.initState();
    final query = widget.initialQuery;
    if (query != null && query.trim().isNotEmpty) {
      _search.text = query;
      // Providers must not change while the tree builds.
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) {
          ref.read(guideControllerProvider.notifier).setQuery(query);
        }
      });
    }
  }

  @override
  void dispose() {
    _debounce?.cancel();
    _search.dispose();
    super.dispose();
  }

  void _onChanged(String text) {
    ref.read(guideControllerProvider.notifier).setQuery(text);
    _debounce?.cancel();
    if (text.trim().isEmpty) return;
    _debounce = Timer(guideSearchDebounce, () {
      final count = ref.read(guideControllerProvider).results.length;
      unawaited(
        Analytics.capture('guide_searched', {
          'screen': _screen,
          'result_count': count,
        }),
      );
    });
  }

  Future<void> _ask() async {
    final text = _search.text;
    final lang = Localizations.localeOf(context).languageCode == 'ar'
        ? 'ar'
        : 'en';
    if (AskGuide.cleanQuestion(text).isEmpty) return;
    if (ref.read(guideConsentProvider) == null) {
      final allowed = await showGuideConsentSheet(context);
      if (allowed == null || !mounted) return;
      await ref.read(guideConsentProvider.notifier).set(allowed: allowed);
      unawaited(
        Analytics.capture('guide_consent', {
          'value': allowed ? 'allow' : 'not_now',
        }),
      );
      if (!allowed) return;
    }
    await ref
        .read(guideAiControllerProvider.notifier)
        .ask(q: text, screen: _screen, lang: lang);
  }

  void _openAnswer(GuideAnswer answer, GuideItem item) {
    final id = answer.exerciseId;
    if (answer.action != GuideAction.howToExercise || id == null) {
      _open(item, suggestion: false);
      return;
    }
    unawaited(
      Analytics.capture('guide_action_opened', {'action': item.action.name}),
    );
    final router = widget.router;
    Navigator.of(context).pop();
    unawaited(
      router.pushNamed<Object?>(
        AppRouteName.libraryExercise.id,
        pathParameters: {'exerciseId': id},
      ),
    );
  }

  void _open(GuideItem item, {required bool suggestion}) {
    final action = item.action;
    if (suggestion) {
      unawaited(
        Analytics.capture('guide_suggestion_tapped', {
          'screen': _screen,
          'action': action.name,
        }),
      );
    }
    unawaited(
      Analytics.capture('guide_action_opened', {'action': action.name}),
    );
    final router = widget.router;
    Navigator.of(context).pop();
    // The exercise to explain is chosen by the AI guide (a later release);
    // without one, the library is where to look.
    final route = action.param == null
        ? action.route
        : AppRouteName.exerciseLibrary;
    final target = action.param == null ? action.target : null;
    final extra = target == null ? null : GuideSpotlight(target);
    // Home is the root: going there replaces the stack instead of putting a
    // second home on top of it.
    if (route == AppRouteName.home) {
      router.goNamed(route.id, extra: extra);
    } else {
      unawaited(router.pushNamed<Object?>(route.id, extra: extra));
    }
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final available = ref.watch(availableGuideActionsProvider);
    final state = ref.watch(guideControllerProvider);
    final typing = state.query.trim().isNotEmpty;
    final aiState = ref.watch(guideAiControllerProvider);
    var aiStatus = ref.watch(guideAiStatusProvider);
    // The server refused for the region: show the region line.
    final aiFailure = aiState is GuideAiFailed ? aiState.failure : null;
    if (aiStatus == GuideAiStatus.ready &&
        aiFailure is GuideFailure &&
        aiFailure.problem == GuideProblem.region) {
      aiStatus = GuideAiStatus.region;
    }

    GuideItem itemOf(GuideAction a) => GuideItem(
      action: a,
      title: l10n.guideTitleOf(a),
      steps: l10n.guideStepsOf(a),
    );

    final suggestions = [
      for (final a in GuideAction.suggestedFor(widget.screen))
        if (available.value?.contains(a) ?? false) a,
    ];
    final (status, shown) = switch (available) {
      AsyncLoading() => (GuideStatus.loading, const <GuideAction>[]),
      AsyncError() => (GuideStatus.error, const <GuideAction>[]),
      _ when !typing => (GuideStatus.suggestions, suggestions),
      _ when state.results.isEmpty => (
        GuideStatus.empty,
        const <GuideAction>[],
      ),
      _ => (GuideStatus.results, state.results),
    };

    return Padding(
      padding: EdgeInsetsDirectional.only(
        bottom: MediaQuery.viewInsetsOf(context).bottom,
      ),
      child: GuideView(
        searchController: _search,
        status: status,
        items: [for (final a in shown) itemOf(a)],
        failure: switch (available) {
          AsyncError(:final error) =>
            error is AppFailure ? error : UnknownFailure(error),
          _ => null,
        },
        onChanged: _onChanged,
        onOpen: (item) =>
            _open(item, suggestion: status == GuideStatus.suggestions),
        onRetry: () => ref.invalidate(availableGuideActionsProvider),
        aiStatus: aiStatus,
        ai: switch (aiState) {
          GuideAiIdle() => const GuideAiView.idle(),
          GuideAiLoading() => const GuideAiView.loading(),
          GuideAiAnswered(:final answer, :final feedback) => GuideAiView.answer(
            text: answer.text,
            action: answer.action == null ? null : itemOf(answer.action!),
            feedback: feedback,
          ),
          GuideAiFailed(:final failure) => GuideAiView.failed(failure),
        },
        onAsk: () => unawaited(_ask()),
        onAnswerOpen: (item) {
          if (aiState is GuideAiAnswered) {
            _openAnswer(aiState.answer, item);
          }
        },
        onFeedback: ref.read(guideAiControllerProvider.notifier).feedback,
        onAiRetry: () => unawaited(_ask()),
      ),
    );
  }
}
