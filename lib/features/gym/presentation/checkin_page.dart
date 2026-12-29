import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:gym_tracker/core/analytics/analytics.dart';
import 'package:gym_tracker/core/network/result.dart';
import 'package:gym_tracker/core/router/app_routes.dart';
import 'package:gym_tracker/core/ui/app_toast.dart';
import 'package:gym_tracker/core/ui/app_ui.dart';
import 'package:gym_tracker/core/widgets/state_views.dart';
import 'package:gym_tracker/features/body/domain/entities/body_units.dart';
import 'package:gym_tracker/features/body/presentation/body_consent_flow.dart';
import 'package:gym_tracker/features/body/presentation/body_photos_controller.dart';
import 'package:gym_tracker/features/body/presentation/body_providers.dart';
import 'package:gym_tracker/features/gym/domain/entities/gym_role.dart';
import 'package:gym_tracker/features/gym/domain/entities/membership.dart';
import 'package:gym_tracker/features/gym/presentation/checkin_analytics.dart';
import 'package:gym_tracker/features/gym/presentation/checkin_providers.dart';
import 'package:gym_tracker/features/gym/presentation/checkin_view.dart';
import 'package:gym_tracker/features/gym/presentation/gym_providers.dart';
import 'package:gym_tracker/features/nutrition/presentation/nutrition_providers.dart';
import 'package:gym_tracker/features/nutrition/presentation/nutrition_week.dart';
import 'package:gym_tracker/features/workout/presentation/next_workout_controller.dart';
import 'package:gym_tracker/l10n/l10n.dart';

/// `/coach/checkin/:membershipId` (behind the `online_coaching` flag, signed
/// in): this week's check-in with a coach. The id is only a name for one of
/// the person's own coach memberships: anything else (a link with another
/// id, a coach the person left) goes to Profile and nothing is asked of the
/// server.
class CheckinPage extends ConsumerStatefulWidget {
  const new({
    required this.membershipId,
    this.source = CheckinSource.card,
    super.key,
  });

  final String membershipId;

  /// Where the person came from, for analytics only.
  final CheckinSource source;

  @override
  ConsumerState<CheckinPage> createState() => _CheckinPageState();
}

class _CheckinPageState extends ConsumerState<CheckinPage> {
  var _counted = false;

  /// The active coach membership with this id, or null.
  Membership? _membership(List<Membership> all) {
    for (final m in all) {
      if (m.id == widget.membershipId &&
          m.isActive &&
          m.gym.isCoach &&
          m.role == GymRole.trainee) {
        return m;
      }
    }
    return null;
  }

  @override
  Widget build(BuildContext context) {
    final snapshot = ref.watch(gymControllerProvider);
    final memberships = snapshot.value?.memberships;
    if (memberships == null && !snapshot.hasError) return const _Loading();
    final membership = memberships == null ? null : _membership(memberships);
    if (membership == null) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (context.mounted) context.go(AppRoutes.profile);
      });
      return const SizedBox.shrink();
    }
    if (!_counted) {
      _counted = true;
      unawaited(
        Analytics.capture(
          'checkin_opened',
          CheckinAnalytics.opened(widget.source),
        ),
      );
    }
    final id = widget.membershipId;
    final provider = checkinPageControllerProvider(id);
    final controller = ref.read(provider.notifier);
    final photos = ref.read(bodyPhotosControllerProvider.notifier);
    final online = ref.watch(checkinOnlineProvider).value ?? true;
    final data = ref.watch(provider);
    final due = data.value?.state.due;
    final nutrition = ref.watch(nutritionEnabledProvider);
    return CheckinView(
      nutrition: nutrition && due != null
          ? ref
                .watch(
                  nutritionCheckinWeekProvider((membershipId: id, due: due)),
                )
                .value
          : null,
      onRemoveNutrition: nutrition
          ? (checkin) async {
              final failure = await controller.removeNutrition(checkin.id);
              if (failure != null && context.mounted) {
                AppToast.show(
                  failure.message(context.l10n),
                  direction: Directionality.of(context),
                );
              }
            }
          : null,
      coachName: membership.gym.name,
      data: data,
      now: ref.watch(clockProvider)(),
      units: BodyUnits(ref.watch(bodyUnitsProvider)),
      offline: !online,
      onMood: controller.setMood,
      onEnergy: controller.setEnergy,
      onSleep: controller.setSleep,
      onHunger: controller.setHunger,
      onAdherence: controller.setAdherence,
      onNotes: controller.setNotes,
      onShareBody: (on) => unawaited(_shareBody(on: on)),
      onTogglePhoto: (id) => unawaited(_togglePhoto(id)),
      loadPhotoBytes: photos.bytes,
      onDownloadPhoto: (id) async {
        final result = await photos.download(id);
        if (result case Failed(:final failure)) {
          if (context.mounted) {
            AppToast.show(
              failure.message(context.l10n),
              direction: Directionality.of(context),
            );
          }
          return false;
        }
        return true;
      },
      onSubmit: () => unawaited(_submit()),
      onRetry: () => ref.invalidate(provider),
      onRefresh: controller.refresh,
      onStopSharing: (checkin) async {
        final failure = await controller.stopSharing(checkin.id);
        if (failure != null && context.mounted) {
          AppToast.show(
            failure.message(context.l10n),
            direction: Directionality.of(context),
          );
        }
      },
      onAddMeasurement: ref.watch(bodyEnabledProvider)
          ? () => unawaited(_addMeasurement(context))
          : null,
    );
  }

  /// One consent question at a time, however often the button is tapped.
  var _asking = false;

  Future<bool> _consented({required bool photos}) async {
    if (_asking) return false;
    _asking = true;
    try {
      return await ensureBodyConsent(
        context,
        ref,
        photos: photos,
        via: 'check_in',
      );
    } finally {
      _asking = false;
    }
  }

  CheckinPageController get _controller =>
      ref.read(checkinPageControllerProvider(widget.membershipId).notifier);

  /// Attaching a measurement needs consent: without it the switch stays off.
  Future<void> _shareBody({required bool on}) async {
    if (on && !await _consented(photos: false)) return;
    if (mounted) _controller.setShareBody(on: on);
  }

  Future<void> _togglePhoto(String id) async {
    final form = ref
        .read(checkinPageControllerProvider(widget.membershipId))
        .value
        ?.form;
    final picking = form != null && !form.photoIds.contains(id);
    if (picking && !await _consented(photos: true)) return;
    if (mounted) _controller.togglePhoto(id);
  }

  /// An edited check-in can start with the switch on: ask before sending. A
  /// load that fails goes on to the send, which says why and keeps the form.
  Future<void> _submit() async {
    final data = ref
        .read(checkinPageControllerProvider(widget.membershipId))
        .value;
    if (data != null && data.form.shareBody && data.entry != null) {
      final photos = data.form.photoIds.isNotEmpty;
      final consent = await ref.read(bodyConsentRemoteProvider).load();
      if (!mounted) return;
      if (consent case Success(:final value)
          when !value.covers(photos: photos)) {
        if (!await _consented(photos: photos)) {
          if (mounted) _controller.setShareBody(on: false);
          return;
        }
      }
    }
    if (mounted) await _controller.submit();
  }

  /// The Body screen, then read the measurement again when it closes.
  Future<void> _addMeasurement(BuildContext context) async {
    await context.push<void>(AppRoutes.body);
    if (!mounted) return;
    await ref
        .read(checkinPageControllerProvider(widget.membershipId).notifier)
        .refresh();
  }
}

class _Loading extends StatelessWidget {
  const new();

  @override
  Widget build(BuildContext context) => AppScaffold(
    title: context.l10n.checkinCardTitle,
    body: const LoadingView(),
  );
}
