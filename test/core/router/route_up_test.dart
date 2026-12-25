import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:gym_tracker/core/router/app_router.dart';
import 'package:gym_tracker/core/router/app_routes.dart';
import 'package:gym_tracker/core/router/route_up.dart';

void main() {
  // Every full path pattern in the router, e.g. `/plan/:dayId/:exerciseId`.
  List<String> fullPaths(List<RouteBase> routes, [String parent = '']) => [
    for (final route in routes)
      if (route is GoRoute) ...[
        () {
          final p = route.path.startsWith('/')
              ? route.path
              : '${parent == '/' ? '' : parent}/${route.path}';
          return p;
        }(),
        ...fullPaths(
          route.routes,
          route.path.startsWith('/')
              ? route.path
              : '${parent == '/' ? '' : parent}/${route.path}',
        ),
      ],
  ];

  test("registeredRoutePatterns is exactly the router's routes", () {
    final fromRouter = fullPaths(appRouter.configuration.routes).toSet();
    expect(registeredRoutePatterns.toSet(), fromRouter);
  });

  group('isRootPath', () {
    test('home and welcome only', () {
      expect(isRootPath(AppRoutes.home), isTrue);
      expect(isRootPath(AppRoutes.welcome), isTrue);
      expect(isRootPath('/welcome/'), isTrue);
      expect(isRootPath('/?x=1'), isTrue);
      expect(isRootPath(AppRoutes.plan), isFalse);
      expect(isRootPath(AppRoutes.workout), isFalse);
      expect(isRootPath('/unknown'), isFalse);
    });
  });

  group('upOf', () {
    const cases = {
      '/': '/',
      '/welcome': '/',
      '/backup': '/',
      '/settings': '/',
      '/workout': '/',
      '/progress': '/',
      '/progress/ex1': '/progress',
      '/notes': '/',
      '/body': '/',
      '/body/photos': '/body',
      '/nutrition': '/',
      '/nutrition/targets': '/nutrition',
      '/plan': '/',
      '/plan/d1': '/plan',
      '/plan/d1/e1': '/plan/d1',
      '/library': '/',
      '/library/pec_deck': '/library',
      '/profile': '/',
      '/profile/delete': '/profile',
      '/profile/news': '/profile',
      '/profile/card': '/profile',
      '/profile/card/link': '/profile/card',
      '/profile/card/checkin': '/profile/card',
      '/profile/card/requests': '/profile/card',
      '/coach/checkin/m1': '/',
      '/coach/messages/m1': '/',
      '/join': '/',
      '/join/scan': '/',
      '/join/joined': '/',
      '/join/requested': '/',
      '/join/K7M2QX': '/',
      '/move': '/',
      '/move/check': '/move',
      '/move/squat': '/move',
      '/move/squat/play': '/move/squat',
      '/move/squat/count': '/move/squat',
    };
    cases.forEach((path, up) {
      test('$path -> $up', () => expect(upOf(path), up));
    });

    test('query strings, fragments and trailing slashes are ignored', () {
      expect(upOf('/library/pec_deck?day=d1'), '/library');
      expect(upOf('/plan/d1/?x=1'), '/plan');
      expect(upOf('/plan?x=/a/b'), '/');
      expect(upOf('/plan/d1#top'), '/plan');
    });

    test('unknown paths go home', () {
      expect(upOf('/nope'), '/');
      expect(upOf('/nope/deeper/still'), '/');
      expect(upOf(''), '/');
      expect(upOf('//'), '/');
    });

    test('encoded ids stay one segment', () {
      expect(upOf(AppRoutes.planExercise('a/b', 'c d')), '/plan/a%2Fb');
    });
  });
}
