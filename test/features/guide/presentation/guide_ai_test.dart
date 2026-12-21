import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:gym_tracker/core/di/dependencies.dart';
import 'package:gym_tracker/core/network/app_failure.dart';
import 'package:gym_tracker/core/network/device_online.dart';
import 'package:gym_tracker/core/network/result.dart';
import 'package:gym_tracker/core/router/route_access.dart';
import 'package:gym_tracker/features/guide/data/guide_consent_store.dart';
import 'package:gym_tracker/features/guide/domain/entities/guide_action.dart';
import 'package:gym_tracker/features/guide/domain/entities/guide_answer.dart';
import 'package:gym_tracker/features/guide/domain/repositories/guide_repository.dart';
import 'package:gym_tracker/features/guide/domain/usecases/ask_guide.dart';
import 'package:gym_tracker/features/guide/presentation/guide_ai_controller.dart';
import 'package:gym_tracker/features/guide/presentation/guide_analytics.dart';
import 'package:gym_tracker/features/guide/presentation/guide_consent.dart';
import 'package:gym_tracker/features/guide/presentation/guide_providers.dart';
import 'package:gym_tracker/features/guide/presentation/guide_region.dart';
import 'package:gym_tracker/features/gym/domain/entities/account_session.dart';
import 'package:gym_tracker/features/gym/presentation/gym_providers.dart';
import 'package:gym_tracker/features/gym/presentation/gym_sync.dart';

class _Repo implements GuideRepository {
  Result<GuideReply> result = const Success(
    GuideReply(answer: 'Open your plan.', action: 'changePlan'),
  );
  final asked = <String>[];

  @override
  Future<Result<GuideReply>> ask({
    required String q,
    required String lang,
    required String screen,
    required List<String> actions,
  }) async {
    asked.add(q);
    return result;
  }
}

class _Signed extends AccountSessionNotifier {
  @override
  AccountSession build() => const AccountSession(isSignedIn: true);
}

class _Out extends AccountSessionNotifier {
  @override
  AccountSession build() => AccountSession.signedOut;
}

class _On extends InAppGuideAiFlag {
  @override
  bool build() => true;
}

class _Off extends InAppGuideAiFlag {
  @override
  bool build() => false;
}

ProviderContainer _container({
  required _Repo repo,
  bool flag = true,
  bool signedIn = true,
  bool online = true,
  String? country,
}) {
  final c = ProviderContainer(
    overrides: [
      routeAccessProvider.overrideWithValue(
        RouteAccess(isEnabled: (_) async => true, isSignedIn: () => true),
      ),
      activeMembershipProvider.overrideWithValue(null),
      askGuideProvider.overrideWithValue(AskGuide(repo)),
      inAppGuideAiEnabledProvider.overrideWith(() => flag ? _On() : _Off()),
      deviceCountryProvider.overrideWithValue(country),
      deviceOnlineProvider.overrideWith((ref) => Stream.value(online)),
      accountSessionProvider.overrideWith(signedIn ? _Signed.new : _Out.new),
    ],
  );
  addTearDown(c.dispose);
  return c;
}

void main() {
  test('analytics properties: words and numbers, never text', () {
    expect(GuideAnalytics.asked(screen: 'home', lang: 'ar'), {
      'screen': 'home',
      'lang': 'ar',
    });
    expect(
      GuideAnalytics.answered(action: GuideAction.changePlan, latencyMs: 900),
      {'action': 'changePlan', 'latency_ms': 900},
    );
    expect(GuideAnalytics.answered(action: null, latencyMs: 1), {
      'action': 'none',
      'latency_ms': 1,
    });
    expect(
      GuideAnalytics.failed(const GuideFailure(GuideProblem.quota, 'secret')),
      {'kind': 'quota'},
    );
    expect(GuideAnalytics.failed(const NetworkFailure('secret')), {
      'kind': 'network_failure',
    });
    expect(GuideAnalytics.feedback(action: null, value: 'down'), {
      'action': 'none',
      'value': 'down',
    });
  });

  setUp(() => Dependencies.guideConsentStore = InMemoryGuideConsentStore());

  test('guideRegionBlocked: EEA, CH, GB, any case; null is not blocked', () {
    for (final code in ['DE', 'fr', 'No', 'IS', 'LI', 'CH', 'GB', 'ES']) {
      expect(guideRegionBlocked(code), isTrue, reason: code);
    }
    for (final code in ['EG', 'US', 'SA', 'AE', '']) {
      expect(guideRegionBlocked(code), isFalse, reason: code);
    }
    expect(guideRegionBlocked(null), isFalse);
    expect(guideBlockedCountries.length, 27 + 3 + 2);
  });

  group('status order', () {
    Future<GuideAiStatus> status(ProviderContainer c) {
      c
        ..listen(guideAiStatusProvider, (_, _) {})
        ..listen(deviceOnlineProvider, (_, _) {});
      return Future<void>.delayed(Duration.zero)
          .then((_) => c.read(guideAiStatusProvider));
    }

    test('flag off wins over everything', () async {
      final c = _container(
        repo: _Repo(),
        flag: false,
        signedIn: false,
        country: 'DE',
      );
      expect(await status(c), GuideAiStatus.hidden);
    });

    test('region before signed out', () async {
      final c = _container(repo: _Repo(), signedIn: false, country: 'GB');
      expect(await status(c), GuideAiStatus.region);
    });

    test('signed out before offline', () async {
      final c = _container(repo: _Repo(), signedIn: false, online: false);
      expect(await status(c), GuideAiStatus.signedOut);
    });

    test('offline before declined', () async {
      Dependencies.guideConsentStore = InMemoryGuideConsentStore(value: false);
      final c = _container(repo: _Repo(), online: false);
      expect(await status(c), GuideAiStatus.offline);
    });

    test('declined', () async {
      Dependencies.guideConsentStore = InMemoryGuideConsentStore(value: false);
      expect(await status(_container(repo: _Repo())), GuideAiStatus.declined);
    });

    test('never asked is ready; allowed is ready', () async {
      expect(await status(_container(repo: _Repo())), GuideAiStatus.ready);
      Dependencies.guideConsentStore = InMemoryGuideConsentStore(value: true);
      expect(await status(_container(repo: _Repo())), GuideAiStatus.ready);
    });

    test('the consent provider writes the store', () async {
      final c = _container(repo: _Repo());
      await c.read(guideConsentProvider.notifier).set(allowed: true);
      expect(c.read(guideConsentProvider), isTrue);
      expect(Dependencies.guideConsentStore.read(), isTrue);
    });
  });

  group('controller', () {
    late _Repo repo;
    late ProviderContainer c;

    setUp(() {
      repo = _Repo();
      c = _container(repo: repo);
    });

    Future<void> ask(String q) async {
      c.listen(guideAiControllerProvider, (_, _) {});
      await c.read(availableGuideActionsProvider.future);
      await c
          .read(guideAiControllerProvider.notifier)
          .ask(q: q, screen: 'home', lang: 'en');
    }

    test('empty question does nothing', () async {
      await ask('   ');
      expect(c.read(guideAiControllerProvider), isA<GuideAiIdle>());
      expect(repo.asked, isEmpty);
    });

    test('loading, then answered; the same question is not repeated', () async {
      final states = <GuideAiState>[];
      c.listen(guideAiControllerProvider, (_, s) => states.add(s));
      await ask('change plan');
      expect(states.first, isA<GuideAiLoading>());
      final done = c.read(guideAiControllerProvider) as GuideAiAnswered;
      expect(done.answer.action, GuideAction.changePlan);
      await ask('  change plan ');
      expect(repo.asked, hasLength(1));
      await ask('something else');
      expect(repo.asked, hasLength(2));
    });

    test('a failure is shown and retryable with the same question', () async {
      repo.result = const Failed(GuideFailure(GuideProblem.busy));
      await ask('x');
      expect(c.read(guideAiControllerProvider), isA<GuideAiFailed>());
      repo.result = const Success(GuideReply(answer: 'ok'));
      await ask('x');
      expect(c.read(guideAiControllerProvider), isA<GuideAiAnswered>());
      expect(repo.asked, ['x', 'x']);
    });

    test('feedback counts once per answer', () async {
      await ask('x');
      final n = c.read(guideAiControllerProvider.notifier)
        ..feedback('up')
        ..feedback('down');
      expect(n, isNotNull);
      final s = c.read(guideAiControllerProvider) as GuideAiAnswered;
      expect(s.feedback, 'up');
    });
  });
}
