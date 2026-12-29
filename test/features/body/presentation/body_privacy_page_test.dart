import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:gym_tracker/core/network/app_failure.dart';
import 'package:gym_tracker/core/ui/app_toast.dart';
import 'package:gym_tracker/core/ui/app_ui.dart';
import 'package:gym_tracker/core/widgets/state_views.dart';
import 'package:gym_tracker/features/body/data/in_memory_body_photo_files.dart';
import 'package:gym_tracker/features/body/data/prefs_body_consent_store.dart';
import 'package:gym_tracker/features/body/domain/entities/body_consent.dart';
import 'package:gym_tracker/features/body/presentation/body_privacy_page.dart';
import 'package:gym_tracker/features/body/presentation/body_privacy_view.dart';
import 'package:gym_tracker/features/body/presentation/body_providers.dart';
import 'package:gym_tracker/features/body/presentation/body_sync.dart';
import 'package:gym_tracker/features/body/presentation/widgets/body_withdraw_sheet.dart';
import 'package:gym_tracker/features/gym/presentation/gym_providers.dart';

import '../../../helpers/memory_body.dart';
import '../../../helpers/pump_app.dart';
import '../../../helpers/signed_in.dart';
import '../../../helpers/ui_check.dart';

Widget view(
  AsyncValue<BodyConsent?> state, {
  bool unfinished = false,
  bool busy = false,
}) => BodyPrivacyView(
  state: state,
  unfinished: unfinished,
  busy: busy,
  onRetry: () {},
  onAgree: (_) {},
  onWithdraw: (_) {},
);

final _agreed = BodyConsent(
  version: '2026-12-29',
  body: BodyConsentChoice(agreed: true, at: DateTime.utc(2026, 12, 29, 12)),
  photos: BodyConsentChoice(at: DateTime.utc(2026, 12, 29, 12)),
  serverEntries: 4,
);

void main() {
  late MemoryBodyConsentRemote consent;
  late MemoryBodyRemote remote;
  late InMemoryBodyConsentStore store;

  setUp(() {
    consent = MemoryBodyConsentRemote();
    remote = MemoryBodyRemote();
    store = InMemoryBodyConsentStore();
  });

  Future<void> open(WidgetTester tester, {bool signedIn = true}) async {
    await tester.pumpApp(
      above: (app) => ProviderScope(
        // A new scope for each pump, so overrides of an earlier one go.
        key: UniqueKey(),
        overrides: [
          accountSessionProvider.overrideWith(
            signedIn ? SignedInSession.new : SignedOutSession.new,
          ),
          bodyConsentRemoteProvider.overrideWithValue(consent),
          bodyConsentStoreProvider.overrideWithValue(store),
          bodyRepositoryProvider.overrideWithValue(MemoryBodyRepository()),
          bodyQueueProvider.overrideWithValue(MemoryBodyQueue()),
          bodyRemoteProvider.overrideWithValue(remote),
          bodyPhotoFilesProvider.overrideWithValue(InMemoryBodyPhotoFiles()),
          bodySyncProvider.overrideWith(FakeBodySync.new),
        ],
        child: app,
      ),
      const BodyPrivacyPage(),
    );
    await tester.pumpAndSettle();
  }

  Future<void> tap(WidgetTester tester, String key) async {
    final finder = find.byKey(Key(key));
    await tester.ensureVisible(finder);
    await tester.pumpAndSettle();
    await tester.tap(finder);
    await tester.pumpAndSettle();
  }

  testWidgets('signed out: says so and asks nothing', (tester) async {
    await open(tester, signedIn: false);
    expect(find.text(l10nEn.bodyPrivacySignedOut), findsOneWidget);
  });

  testWidgets('withdraw photos, then measurements', (tester) async {
    await open(tester);
    expect(
      find.byKey(const Key('body_privacy_agree_body_photos')),
      findsNothing,
    );
    await tap(tester, 'body_privacy_withdraw_body_photos');
    expect(find.text(l10nEn.bodyWithdrawPhotosTitle), findsOneWidget);
    await tap(tester, 'body_withdraw_confirm');
    expect(consent.withdrawn.single, {BodyConsentKind.photos});
    expect(
      find.byKey(const Key('body_privacy_agree_body_photos')),
      findsOneWidget,
    );
    AppToast.dismiss();
    await tap(tester, 'body_privacy_withdraw_body');
    await tap(tester, 'body_withdraw_confirm');
    expect(consent.withdrawn.last, {BodyConsentKind.body});
    AppToast.dismiss();
  });

  testWidgets('agree opens the consent screen', (tester) async {
    consent = MemoryBodyConsentRemote.unanswered();
    await open(tester);
    await tap(tester, 'body_privacy_agree_body');
    expect(find.byKey(const Key('body_consent_agree')), findsOneWidget);
  });

  testWidgets('a failed load can be retried', (tester) async {
    consent.failWith = const NetworkFailure();
    await open(tester);
    expect(find.byType(ErrorView), findsOneWidget);
    consent.failWith = null;
    await tester.tap(find.text(l10nEn.retry));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('body_privacy_body')), findsOneWidget);
  });

  testWidgets('files still to remove are said; loading and busy', (
    tester,
  ) async {
    store.filesToRemove = true;
    await open(tester);
    expect(find.byKey(const Key('body_privacy_unfinished')), findsOneWidget);
    await tester.pumpApp(view(const AsyncLoading()));
    expect(find.byType(LoadingView), findsOneWidget);
    await tester.pumpApp(view(AsyncData(_agreed), busy: true));
    expect(find.byType(LoadingView), findsOneWidget);
  });

  screensUiTests({
    'body_withdraw_sheet': () => AppScaffold(
      body: BodyWithdrawSheet(
        photosOnly: false,
        accountOnly: 3,
        onChoose: (_) {},
      ),
    ),
    'body_privacy': () => view(AsyncData(_agreed)),
    'body_privacy_unfinished': () => view(
      AsyncData(
        BodyConsent(
          version: '2026-12-29',
          body: BodyConsentChoice(at: DateTime.utc(2026, 12, 29, 12)),
        ),
      ),
      unfinished: true,
    ),
    'body_privacy_signed_out': () => view(const AsyncData(null)),
    'body_privacy_error': () =>
        view(const AsyncError(NetworkFailure(), StackTrace.empty)),
  });
}
