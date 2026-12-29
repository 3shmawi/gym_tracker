import 'package:flutter/widgets.dart';
import 'package:go_router/go_router.dart';
import 'package:gym_tracker/core/router/app_routes.dart';

/// Start screens: nothing is "above" them, so they show no back button.
/// Home is the app's root; welcome is the first screen of onboarding.
bool isRootPath(String path) {
  final clean = _clean(path);
  return clean == AppRoutes.home || clean == AppRoutes.welcome;
}

/// Every registered route as a pattern (`:x` matches one segment). A test
/// checks this list against the router, so a new route can't be forgotten.
const registeredRoutePatterns = <String>[
  '/',
  '/welcome',
  '/backup',
  '/profile',
  '/profile/delete',
  '/profile/news',
  '/profile/card',
  '/profile/card/link',
  '/profile/card/checkin',
  '/profile/card/requests',
  '/coach/checkin/:membershipId',
  '/coach/messages/:membershipId',
  '/join',
  '/join/scan',
  '/join/joined',
  '/join/requested',
  '/join/:code',
  '/workout',
  '/progress',
  '/progress/:exerciseId',
  '/notes',
  '/body',
  '/body/photos',
  '/nutrition',
  '/nutrition/targets',
  '/plan',
  '/plan/:dayId',
  '/plan/:dayId/:exerciseId',
  '/library',
  '/library/:exerciseId',
  '/settings',
  '/settings/privacy',
  '/move/check',
  '/move',
  '/move/:exercise',
  '/move/:exercise/play',
  '/move/:exercise/count',
];

/// The join flow's screens: going "up" from them is home, never the enter-code
/// screen (a code was just scanned, accepted or sent).
const _upIsHome = {'scan', 'joined', 'requested'};

String _clean(String path) {
  var p = path;
  final cut = p.indexOf(RegExp('[?#]'));
  if (cut >= 0) p = p.substring(0, cut);
  while (p.length > 1 && p.endsWith('/')) {
    p = p.substring(0, p.length - 1);
  }
  return p.isEmpty ? AppRoutes.home : p;
}

bool _isRegistered(String path) {
  final segments = path.split('/').where((s) => s.isNotEmpty).toList();
  for (final pattern in registeredRoutePatterns) {
    final parts = pattern.split('/').where((s) => s.isNotEmpty).toList();
    if (parts.length != segments.length) continue;
    var ok = true;
    for (var i = 0; i < parts.length; i++) {
      if (!parts[i].startsWith(':') && parts[i] != segments[i]) {
        ok = false;
        break;
      }
    }
    if (ok) return true;
  }
  return false;
}

/// The screen "above" [path]: its parent route, or home when the parent is not
/// a screen of its own (`/coach/checkin`), the path is a top-level screen, or
/// the path is unknown. Query strings are dropped.
String upOf(String path) {
  final clean = _clean(path);
  final segments = clean.split('/').where((s) => s.isNotEmpty).toList();
  if (segments.length <= 1) return AppRoutes.home;
  if (segments.first == 'join') return AppRoutes.home;
  final parent = '/${segments.sublist(0, segments.length - 1).join('/')}';
  if (_upIsHome.contains(segments.last)) return AppRoutes.home;
  return _isRegistered(parent) ? parent : AppRoutes.home;
}

/// The path of the page [context] belongs to, or null outside go_router.
String? currentPathOf(BuildContext context) {
  if (GoRouter.maybeOf(context) == null) return null;
  try {
    return GoRouterState.of(context).uri.path;
  } on Object {
    return null;
  }
}

/// Go back to `location` without losing the stack: when that page is below
/// the current one, pop down to it; otherwise go there (the page then still
/// gets a back button, see AppScaffold).
extension BackTo on BuildContext {
  void backTo(String location) {
    final router = GoRouter.of(this);
    final target = _clean(location);
    final delegate = router.routerDelegate;
    // The pages in the stack, bottom first (pushed ones included; the
    // configuration's own `uri` is only the base page's).
    List<String> stack() => [
      for (final m in delegate.currentConfiguration.matches)
        _clean(m.matchedLocation),
    ];
    final pages = stack();
    if (!pages.take(pages.length - 1).contains(target)) {
      go(location);
      return;
    }
    while (router.canPop() && stack().last != target) {
      router.pop();
    }
  }
}
