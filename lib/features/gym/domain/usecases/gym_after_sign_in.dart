import 'package:gym_tracker/features/gym/domain/entities/gym_role.dart';
import 'package:gym_tracker/features/gym/domain/entities/workspace.dart';
import 'package:gym_tracker/features/gym/domain/usecases/refresh_memberships.dart';

/// After an email sign-in brought an account onto a phone that trains on its
/// own: the gym to open, so a trainee on a new phone lands in their gym
/// (docs/features/backup.md → "Restore").
///
/// Null when the phone is already in a gym, or the account has no active
/// trainee membership, or more than one (then the person picks from the
/// workspace sheet, as before).
GymWorkspace? gymToOpenAfterSignIn(GymSnapshot snapshot) {
  if (snapshot.workspace is! SoloWorkspace) return null;
  final trainee = [
    for (final m in snapshot.memberships)
      if (m.isActive && m.role == GymRole.trainee) m,
  ];
  return trainee.length == 1 ? GymWorkspace(trainee.single.id) : null;
}
