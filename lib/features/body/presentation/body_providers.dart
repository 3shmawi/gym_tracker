import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:gym_tracker/core/di/dependencies.dart';
import 'package:gym_tracker/features/body/domain/repositories/body_repositories.dart';

/// The measurements on this phone; unavailable (every call fails with
/// `BodyUnavailableFailure`) when the database didn't open. Override in tests
/// with an in-memory database.
final bodyRepositoryProvider = Provider<BodyRepository>(
  (ref) => Dependencies.bodyRepository,
);

/// What waits to be sent, the pull cursor and the cached shares.
final bodyQueueProvider = Provider<BodyQueue>((ref) => Dependencies.bodyQueue);

final bodyRemoteProvider = Provider<BodyRemote>(
  (ref) => Dependencies.bodyRemote,
);

final bodyUnitsStoreProvider = Provider<BodyUnitsStore>(
  (ref) => Dependencies.bodyUnitsStore,
);
