import 'package:flutter/material.dart';
import 'package:gym_tracker/core/adaptive/adaptive.dart';
import 'package:gym_tracker/core/ui/app_ui.dart';
import 'package:gym_tracker/features/gym/domain/entities/gym.dart';

/// The tile of a workspace row: a gym's logo or letters; a coach's logo, or
/// the coach icon while it has none.
class WorkspaceTile extends StatelessWidget {
  const new({
    required this.gym,
    required this.colorIndex,
    this.image,
    this.brandColor,
    super.key,
  });

  final Gym gym;
  final int colorIndex;
  final ImageProvider? image;
  final Color? brandColor;

  @override
  Widget build(BuildContext context) {
    if (gym.isCoach && image == null) {
      return AppLogoTile.icon(AdaptiveIcons.coach(context));
    }
    return AppLogoTile(
      initials: gym.initials,
      colorIndex: colorIndex,
      image: image,
      brandColor: brandColor,
    );
  }
}
