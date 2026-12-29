import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:gym_tracker/features/body/domain/entities/body_consent.dart';
import 'package:gym_tracker/features/body/presentation/body_consent_controller.dart';
import 'package:gym_tracker/features/body/presentation/body_consent_flow.dart';
import 'package:gym_tracker/features/body/presentation/body_privacy_view.dart';
import 'package:gym_tracker/features/body/presentation/body_providers.dart';

/// `/settings/privacy` (behind the `body_progress` flag).
class BodyPrivacyPage extends ConsumerStatefulWidget {
  const new({super.key});

  @override
  ConsumerState<BodyPrivacyPage> createState() => _BodyPrivacyPageState();
}

class _BodyPrivacyPageState extends ConsumerState<BodyPrivacyPage> {
  var _busy = false;

  Future<void> _agree() async {
    await openBodyConsent(context, via: 'settings');
    if (mounted) ref.invalidate(bodyConsentProvider);
  }

  Future<void> _withdraw(BodyConsentKind kind) async {
    if (_busy) return;
    await confirmAndWithdraw(
      context,
      ref,
      kind,
      onBusy: (busy) {
        if (mounted) setState(() => _busy = busy);
      },
    );
  }

  @override
  Widget build(BuildContext context) => BodyPrivacyView(
    state: ref.watch(bodyConsentProvider),
    unfinished: ref.watch(bodyConsentStoreProvider).filesToRemove,
    busy: _busy,
    onRetry: () => ref.invalidate(bodyConsentProvider),
    onAgree: (_) => unawaited(_agree()),
    onWithdraw: (kind) => unawaited(_withdraw(kind)),
  );
}
