import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:gym_tracker/core/network/app_failure.dart';
import 'package:gym_tracker/core/widgets/state_views.dart';
import 'package:gym_tracker/features/body/data/in_memory_body_photo_files.dart';
import 'package:gym_tracker/features/body/data/prefs_body_consent_store.dart';
import 'package:gym_tracker/features/body/domain/entities/body_consent.dart';
import 'package:gym_tracker/features/body/presentation/body_consent_page.dart';
import 'package:gym_tracker/features/body/presentation/body_consent_view.dart';
import 'package:gym_tracker/features/body/presentation/body_providers.dart';
import 'package:gym_tracker/features/body/presentation/body_sync.dart';
import 'package:gym_tracker/features/gym/presentation/gym_providers.dart';

import '../../../helpers/memory_body.dart';
import '../../../helpers/pump_app.dart';
import '../../../helpers/signed_in.dart';
import '../../../helpers/ui_check.dart';

Widget view(
  AsyncValue<BodyConsent?> state, {
  bool body = false,
  bool photos = false,
  bool age = false,
  bool sending = false,
  AppFailure? failure,
}) => BodyConsentView(
  state: state,
  body: body,
  photos: photos,
  age: age,
  sending: sending,
  failure: failure,
  onBody: (_) {},
  onPhotos: (_) {},
  onAge: (_) {},
  onAgree: () {},
  onNotNow: () {},
  onDelete: () {},
  onPrivacy: () {},
  onRetry: () {},
);

const _new = BodyConsent(version: '2026-12-29');
const _withData = BodyConsent(
  version: '2026-12-29',
  serverEntries: 4,
  serverPhotos: 2,
);

void main() {
  late MemoryBodyConsentRemote consent;
  BodyConsent? answer;

  setUp(() {
    consent = MemoryBodyConsentRemote.unanswered();
    answer = null;
  });

  Future<void> open(WidgetTester tester, {Locale? locale}) async {
    await tester.pumpApp(
      locale: locale ?? const Locale('en'),
      above: (app) => ProviderScope(
        overrides: [
          accountSessionProvider.overrideWith(SignedInSession.new),
          bodyConsentRemoteProvider.overrideWithValue(consent),
          bodyConsentStoreProvider.overrideWithValue(
            InMemoryBodyConsentStore(),
          ),
          bodyRepositoryProvider.overrideWithValue(MemoryBodyRepository()),
          bodyQueueProvider.overrideWithValue(MemoryBodyQueue()),
          bodyRemoteProvider.overrideWithValue(MemoryBodyRemote()),
          bodyPhotoFilesProvider.overrideWithValue(InMemoryBodyPhotoFiles()),
          bodySyncProvider.overrideWith(FakeBodySync.new),
        ],
        child: app,
      ),
      Builder(
        builder: (context) => TextButton(
          onPressed: () async {
            answer = await Navigator.of(context).push<BodyConsent>(
              MaterialPageRoute(
                builder: (_) => const BodyConsentPage(via: 'test'),
              ),
            );
          },
          child: const Text('open'),
        ),
      ),
    );
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();
  }

  Future<void> tap(WidgetTester tester, String key) async {
    final finder = find.byKey(Key(key));
    await tester.ensureVisible(finder);
    await tester.pumpAndSettle();
    await tester.tap(finder);
    await tester.pumpAndSettle();
  }

  bool on(WidgetTester tester, String key) => tester
      .widget<Switch>(
        find.descendant(
          of: find.byKey(Key(key)),
          matching: find.byType(Switch),
        ),
      )
      .value;

  testWidgets('switches start off and Agree needs one and the age box', (
    tester,
  ) async {
    await open(tester);
    expect(on(tester, 'body_consent_body'), isFalse);
    expect(on(tester, 'body_consent_photos'), isFalse);
    // Photos wait for measurements.
    await tap(tester, 'body_consent_photos');
    expect(on(tester, 'body_consent_photos'), isFalse);
    await tap(tester, 'body_consent_age');
    await tap(tester, 'body_consent_agree');
    expect(consent.given, isEmpty);
    await tap(tester, 'body_consent_body');
    await tap(tester, 'body_consent_agree');
    expect(consent.given.single.kinds, {BodyConsentKind.body});
    expect(consent.given.single.version, '2026-12-29');
    expect(consent.given.single.locale, 'en');
    expect(answer!.covers(photos: false), isTrue);
    expect(find.byType(BodyConsentPage), findsNothing);
  });

  testWidgets('both, in Arabic', (tester) async {
    await open(tester, locale: const Locale('ar'));
    await tap(tester, 'body_consent_body');
    await tap(tester, 'body_consent_photos');
    await tap(tester, 'body_consent_age');
    await tap(tester, 'body_consent_agree');
    expect(consent.given.single.kinds, BodyConsentKind.values.toSet());
    expect(consent.given.single.locale, 'ar');
  });

  testWidgets('turning measurements off turns photos off', (tester) async {
    await open(tester);
    await tap(tester, 'body_consent_body');
    await tap(tester, 'body_consent_photos');
    await tap(tester, 'body_consent_body');
    expect(on(tester, 'body_consent_photos'), isFalse);
  });

  testWidgets('what is agreed starts on', (tester) async {
    consent.state = BodyConsent(
      version: '2026-12-29',
      body: MemoryBodyConsentRemote.agreed.body,
    );
    await open(tester);
    expect(on(tester, 'body_consent_body'), isTrue);
    expect(on(tester, 'body_consent_photos'), isFalse);
  });

  testWidgets('Not now records nothing', (tester) async {
    await open(tester);
    await tap(tester, 'body_consent_not_now');
    expect(consent.given, isEmpty);
    expect(answer, isNull);
    expect(find.byType(BodyConsentPage), findsNothing);
  });

  testWidgets('a refused yes stays on the screen and says why', (tester) async {
    await open(tester);
    consent.failWith = const BodyConsentFailure(BodyConsentProblem.outdated);
    await tap(tester, 'body_consent_body');
    await tap(tester, 'body_consent_age');
    await tap(tester, 'body_consent_agree');
    expect(find.text(l10nEn.bodyConsentErrOutdated), findsOneWidget);
    expect(find.byType(BodyConsentPage), findsOneWidget);
  });

  testWidgets('offline says so, and retry loads', (tester) async {
    consent.failWith = const NetworkFailure();
    await open(tester);
    expect(find.text(l10nEn.bodyConsentOffline), findsOneWidget);
    consent.failWith = null;
    await tap(tester, 'body_consent_retry');
    expect(find.byKey(const Key('body_consent_agree')), findsOneWidget);
  });

  testWidgets('delete is offered only with data and no yes; it withdraws', (
    tester,
  ) async {
    await open(tester);
    expect(find.byKey(const Key('body_consent_delete')), findsNothing);
    await tap(tester, 'body_consent_not_now');

    consent = MemoryBodyConsentRemote.unanswered(entries: 3);
    await open(tester);
    await tap(tester, 'body_consent_delete');
    await tap(tester, 'body_withdraw_cancel');
    expect(consent.withdrawn, isEmpty);
    await tap(tester, 'body_consent_delete');
    await tap(tester, 'body_withdraw_confirm');
    expect(consent.withdrawn.single, {BodyConsentKind.body});
    expect(find.byType(BodyConsentPage), findsNothing);
  });

  testWidgets('loading and sending show the loader', (tester) async {
    await tester.pumpApp(view(const AsyncLoading()));
    expect(find.byType(LoadingView), findsOneWidget);
    await tester.pumpApp(
      view(const AsyncData(_new), body: true, age: true, sending: true),
    );
    expect(find.byType(LoadingView), findsOneWidget);
  });

  screensUiTests({
    'body_consent': () => view(const AsyncData(_new)),
    'body_consent_account': () => view(
      const AsyncData(_withData),
      body: true,
      photos: true,
      age: true,
      failure: const NetworkFailure(),
    ),
    'body_consent_offline': () =>
        view(const AsyncError(NetworkFailure(), StackTrace.empty)),
    'body_consent_error': () =>
        view(const AsyncError(ServerFailure(), StackTrace.empty)),
  });
}
