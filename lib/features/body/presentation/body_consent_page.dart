import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:gym_tracker/core/analytics/analytics.dart';
import 'package:gym_tracker/core/legal/consent_gate.dart';
import 'package:gym_tracker/core/legal/legal.dart';
import 'package:gym_tracker/core/network/app_failure.dart';
import 'package:gym_tracker/core/network/result.dart';
import 'package:gym_tracker/features/body/domain/entities/body_consent.dart';
import 'package:gym_tracker/features/body/domain/usecases/body_consent_usecases.dart';
import 'package:gym_tracker/features/body/presentation/body_analytics.dart';
import 'package:gym_tracker/features/body/presentation/body_consent_controller.dart';
import 'package:gym_tracker/features/body/presentation/body_consent_flow.dart';
import 'package:gym_tracker/features/body/presentation/body_consent_text.dart';
import 'package:gym_tracker/features/body/presentation/body_consent_view.dart';
import 'package:gym_tracker/features/body/presentation/body_providers.dart';
import 'package:gym_tracker/features/body/presentation/body_sync.dart';

/// The separate yes for measurements and photos, pushed full screen by
/// `ensureBodyConsent`. Pops with the account's answer.
class BodyConsentPage extends ConsumerStatefulWidget {
  const new({required this.via, this.open = openLegalPage, super.key});

  /// Where it was opened from (analytics).
  final String via;
  final LegalOpener open;

  @override
  ConsumerState<BodyConsentPage> createState() => _BodyConsentPageState();
}

class _BodyConsentPageState extends ConsumerState<BodyConsentPage> {
  // Null until touched: the switch then shows what is already agreed.
  bool? _body;
  bool? _photos;
  var _age = false;
  var _sending = false;
  AppFailure? _failure;

  void _answered(String choice) => unawaited(
    Analytics.capture(
      'body_consent_answered',
      BodyAnalytics.consentAnswered(choice: choice, via: widget.via),
    ),
  );

  Future<void> _agree({required bool photos}) async {
    final locale = Localizations.localeOf(context).languageCode;
    final navigator = Navigator.of(context);
    final sync = ref.read(bodySyncProvider);
    setState(() {
      _sending = true;
      _failure = null;
    });
    final result =
        await GiveBodyConsent(
          ref.read(bodyConsentRemoteProvider),
          ref.read(bodyQueueProvider),
        )(
          {BodyConsentKind.body, if (photos) BodyConsentKind.photos},
          version: BodyConsentText.version,
          locale: locale == 'ar' ? 'ar' : 'en',
          adultOrGuardian: _age,
        );
    if (!mounted) return;
    switch (result) {
      case Failed(:final failure):
        setState(() {
          _sending = false;
          _failure = failure;
        });
      case Success(:final value):
        _answered(photos ? 'body_photos' : 'body');
        ref.invalidate(bodyConsentProvider);
        sync.nudge();
        navigator.pop(value);
    }
  }

  Future<void> _delete() async {
    final navigator = Navigator.of(context);
    final answer = await confirmAndWithdraw(
      context,
      ref,
      BodyConsentKind.body,
      onBusy: (busy) {
        if (mounted) setState(() => _sending = busy);
      },
    );
    if (answer == null || !mounted) return;
    _answered('delete');
    navigator.pop(answer);
  }

  @override
  Widget build(BuildContext context) {
    final state = ref.watch(bodyConsentProvider);
    final consent = state.value;
    final body = (consent?.body.agreed ?? false) || (_body ?? false);
    final photos =
        (consent?.photos.agreed ?? false) || (body && (_photos ?? false));
    return PopScope(
      canPop: !_sending,
      child: BodyConsentView(
        state: state,
        body: body,
        photos: photos,
        age: _age,
        sending: _sending,
        failure: _failure,
        onBody: (on) => setState(() {
          _body = on;
          if (!on) _photos = false;
        }),
        onPhotos: (on) => setState(() => _photos = on),
        onAge: (on) => setState(() => _age = on),
        onAgree: () => unawaited(_agree(photos: photos)),
        onNotNow: () {
          _answered('not_now');
          Navigator.of(context).pop();
        },
        onDelete: () => unawaited(_delete()),
        onPrivacy: () => unawaited(widget.open(LegalLinks.privacy)),
        onRetry: () => ref.invalidate(bodyConsentProvider),
      ),
    );
  }
}
