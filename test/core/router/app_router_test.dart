import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:gym_tracker/core/router/app_route_name.dart';
import 'package:gym_tracker/core/router/app_router.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  List<GoRoute> allRoutes(List<RouteBase> routes) => [
    for (final route in routes) ...[
      if (route is GoRoute) route,
      ...allRoutes(route.routes),
    ],
  ];

  test('every route has a unique name (its analytics screen name)', () {
    final routes = allRoutes(appRouter.configuration.routes);
    expect(routes, isNotEmpty);
    final names = [for (final route in routes) route.name];
    expect(names, everyElement(isNotNull), reason: 'add name: to each GoRoute');
    expect(names.toSet().length, names.length, reason: 'names must be unique');
    for (final name in names) {
      expect(name, matches(RegExp(r'^[a-z][a-z0-9_]*$')), reason: '');
    }
  });

  test('AppRouteName is exactly the set of route names in the router', () {
    final names = {
      for (final route in allRoutes(appRouter.configuration.routes)) route.name,
    };
    expect(names, {for (final r in AppRouteName.values) r.id});
    // One enum value per name, and the id is the snake_case of the value.
    expect(
      AppRouteName.values.map((r) => r.id).toSet().length,
      AppRouteName.values.length,
    );
    for (final r in AppRouteName.values) {
      final snake = r.name.replaceAllMapped(
        RegExp('[A-Z]'),
        (m) => '_${m[0]!.toLowerCase()}',
      );
      expect(r.id, snake);
    }
  });
}
