import 'package:gym_tracker/core/router/app_route_name.dart';
import 'package:gym_tracker/core/router/route_access.dart';
import 'package:gym_tracker/features/guide/domain/entities/guide_action.dart';

/// The actions the guide may offer right now: those whose screen opens for
/// this person ([RouteAccess]) and whose own flag, if any, is on; joining a
/// gym is hidden once they have one.
Future<Set<GuideAction>> availableGuideActions({
  required RouteAccess access,
  required bool hasGym,
}) async {
  final open = <AppRouteName, bool>{};
  final result = <GuideAction>{};
  for (final action in GuideAction.values) {
    if (action == GuideAction.joinGym && hasGym) continue;
    final flag = action.flag;
    if (flag != null && !await access.isEnabled(flag)) continue;
    final allowed = open[action.route] ??= await access.allows(action.route);
    if (allowed) result.add(action);
  }
  return result;
}
