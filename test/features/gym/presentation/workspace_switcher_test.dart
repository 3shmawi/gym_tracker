import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:gym_tracker/core/di/dependencies.dart';
import 'package:gym_tracker/core/feature_flags/feature_flags.dart';
import 'package:gym_tracker/core/network/result.dart';
import 'package:gym_tracker/features/gym/data/repositories/in_memory_gym_local_repository.dart';
import 'package:gym_tracker/features/gym/data/repositories/in_memory_gym_logos.dart';
import 'package:gym_tracker/features/gym/domain/entities/account_session.dart';
import 'package:gym_tracker/features/gym/domain/entities/workspace.dart';
import 'package:gym_tracker/features/gym/presentation/gym_logos.dart';
import 'package:gym_tracker/features/gym/presentation/gym_providers.dart';
import 'package:gym_tracker/features/gym/presentation/workspace_sheet.dart';
import 'package:gym_tracker/features/gym/presentation/workspace_switcher.dart';

import '../../../helpers/gym_fakes.dart';
import '../../../helpers/gym_logo_fakes.dart';
import '../../../helpers/pump_app.dart';

class _Signed extends AccountSessionNotifier {
  @override
  AccountSession build() => anonymousSession;
}

void main() {
  setUp(() async {
    Dependencies.flagCache = InMemoryFlagCache();
    FeatureFlags.overrides[Flags.gymLogos] = true;
    await Dependencies.flagCache.write(Flags.gymLogos, value: true);
  });
  tearDown(FeatureFlags.overrides.clear);

  testWidgets(
    'right after the app starts, the sheet shows the logos kept on the phone',
    (tester) async {
      final membership = member(
        gymId: gymA,
        logoPath: logoPathOf(gymA),
        logoVersion: DateTime.utc(2026, 11),
      );
      final store = InMemoryGymLogoStore();
      await store.save(membership.gym.logo!, testLogoPng);
      await tester.pumpApp(
        ProviderScope(
          overrides: [
            accountSessionProvider.overrideWith(_Signed.new),
            gymRepositoryProvider.overrideWithValue(
              FakeGymRepository(memberships: Success([membership])),
            ),
            gymLocalRepositoryProvider.overrideWithValue(
              InMemoryGymLocalRepository(
                workspace: const GymWorkspace('m1'),
                memberships: [membership],
                logos: store,
              ),
            ),
            gymLogoStoreProvider.overrideWithValue(store),
          ],
          // Nothing on this screen reads the logos (a cold start on home).
          child: Consumer(
            builder: (context, ref, _) => Scaffold(
              body: Center(
                child: TextButton(
                  onPressed: () => openWorkspaceSwitcher(context, ref),
                  child: const Text('switch'),
                ),
              ),
            ),
          ),
        ),
      );
      await tester.tap(find.text('switch'));
      await tester.pumpAndSettle();
      final sheet = tester.widget<WorkspaceSheet>(find.byType(WorkspaceSheet));
      expect(sheet.logos.keys, {gymA});
    },
  );
}
