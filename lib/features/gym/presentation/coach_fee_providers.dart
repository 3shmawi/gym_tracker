import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/misc.dart' show FutureProviderFamily;
import 'package:gym_tracker/core/feature_flags/feature_flags.dart';
import 'package:gym_tracker/core/network/result.dart';
import 'package:gym_tracker/features/gym/domain/entities/coach_fee.dart';
import 'package:gym_tracker/features/gym/domain/usecases/checkin_usecases.dart';
import 'package:gym_tracker/features/gym/presentation/gym_providers.dart';

/// The date the coach recorded as paid until, for the coach card's line
/// (the family argument is the coach membership). Null when the coach
/// recorded none, when `online_coaching` or `coach_fee_status` is off (then
/// the server is not asked) and on a failure: the line is secondary, so it
/// never shows an error (the card reads `.value`). Read again on the
/// real-time `fees` signal, on resume and by pull-to-refresh.
final FutureProviderFamily<CoachFeeStatus?, String> coachFeeProvider =
    FutureProvider.autoDispose.family<CoachFeeStatus?, String>((
      ref,
      membershipId,
    ) async {
      if (!await FeatureFlags.isEnabled(Flags.onlineCoaching) ||
          !await FeatureFlags.isEnabled(Flags.coachFeeStatus)) {
        return null;
      }
      final result = await LoadCoachFee(ref.read(gymRepositoryProvider))(
        membershipId,
      );
      switch (result) {
        case Success(:final value):
          return value;
        case Failed(:final failure):
          throw failure;
      }
    }, retry: (_, _) => null);
