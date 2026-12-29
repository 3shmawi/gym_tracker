import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:gym_tracker/core/network/app_failure.dart';
import 'package:gym_tracker/core/network/result.dart';
import 'package:gym_tracker/core/theme/app_dimens.dart';
import 'package:gym_tracker/core/ui/app_toast.dart';
import 'package:gym_tracker/core/widgets/state_views.dart';
import 'package:gym_tracker/features/body/domain/usecases/set_body_share.dart';
import 'package:gym_tracker/features/body/presentation/body_consent_flow.dart';
import 'package:gym_tracker/features/body/presentation/body_controller.dart';
import 'package:gym_tracker/features/body/presentation/body_providers.dart';
import 'package:gym_tracker/features/body/presentation/widgets/body_share_card.dart';
import 'package:gym_tracker/features/gym/domain/entities/gym_role.dart';
import 'package:gym_tracker/features/gym/presentation/gym_brand.dart';
import 'package:gym_tracker/features/gym/presentation/gym_logos.dart';
import 'package:gym_tracker/features/gym/presentation/gym_providers.dart';
import 'package:gym_tracker/l10n/l10n.dart';

/// One gym the member trains in, with whether they share their body data
/// with it. Data for [BodyShareCard].
@immutable
class BodyShareGym {
  const new({
    required this.membershipId,
    required this.name,
    required this.initials,
    required this.on,
    this.photos = false,
    this.logo,
    this.color,
  });

  final String membershipId;
  final String name;
  final String initials;
  final bool on;

  /// Photos are shared too.
  final bool photos;
  final ImageProvider? logo;
  final Color? color;
}

/// The active gyms where the person is a trainee (a captain or an owner has
/// nobody to share with), once the measurements have loaded.
final Provider<List<BodyShareGym>> bodyShareGymsProvider =
    Provider.autoDispose<List<BodyShareGym>>((ref) {
      final snapshot = ref.watch(gymControllerProvider).value;
      final data = ref.watch(bodyControllerProvider).value;
      if (snapshot == null || data == null) return const [];
      final logos = ref.watch(gymLogoImagesProvider);
      final colors = ref.watch(gymTileColorsProvider);
      return [
        for (final m in snapshot.memberships)
          if (m.isActive && m.role == GymRole.trainee)
            BodyShareGym(
              membershipId: m.id,
              name: m.gym.name,
              initials: m.gym.initials,
              on: data.isShared(m.id),
              photos: data.sharesPhotos(m.id),
              logo: logos[m.gym.id],
              color: colors[m.gym.id],
            ),
      ];
    });

/// Turns sharing with a gym on or off; true when the account took it,
/// otherwise says why in a message and returns false.
Future<bool> changeBodyShare(
  BuildContext context,
  WidgetRef ref,
  String membershipId, {
  required bool on,
  bool photos = false,
}) async {
  // Sharing more needs consent first (turning off never does).
  if (on) {
    final shares = await ref.read(bodyQueueProvider).cachedShares();
    if (!context.mounted) return false;
    if (SetBodyShare.widens(shares, membershipId, on: on, photos: photos) &&
        !await ensureBodyConsent(context, ref, photos: photos, via: 'share')) {
      return false;
    }
    if (!context.mounted) return false;
  }
  // Keep the controller alive while the account answers.
  final hold = ref.listenManual(bodyControllerProvider, (_, _) {});
  final AppFailure? failure;
  try {
    final result = await ref
        .read(bodyControllerProvider.notifier)
        .setShare(membershipId, on: on, photos: photos);
    failure = switch (result) {
      Success() => null,
      Failed(:final failure) => failure,
    };
  } finally {
    hold.close();
  }
  if (failure != null && context.mounted) {
    AppToast.show(
      failure.message(context.l10n),
      direction: Directionality.of(context),
    );
  }
  return failure == null;
}

/// The share cards of every gym, for the gym profile (flag on only; empty
/// without a trainee membership).
class BodyShareSection extends ConsumerWidget {
  const new({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final gyms = ref.watch(bodyShareGymsProvider);
    return Column(
      children: [
        for (final g in gyms)
          Padding(
            padding: EdgeInsetsDirectional.only(bottom: AppDimens.sm2),
            child: BodyShareCard(
              key: Key('profile_body_share_${g.membershipId}'),
              gymName: g.name,
              initials: g.initials,
              on: g.on,
              photos: g.photos,
              logo: g.logo,
              color: g.color,
              onChanged: ({required on}) =>
                  changeBodyShare(context, ref, g.membershipId, on: on),
              onPhotosChanged: ({required on}) => changeBodyShare(
                context,
                ref,
                g.membershipId,
                on: true,
                photos: on,
              ),
            ),
          ),
      ],
    );
  }
}
