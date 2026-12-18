import 'package:flutter/widgets.dart';

/// Tells [RefreshOnReturn] screens when the route above them is popped.
/// Attached to the app router (`observers`).
final appRouteObserver = RouteObserver<ModalRoute<void>>();

/// For a screen's `State`: [onReturned] runs when the screen is on top again
/// after another one closed (e.g. back from "Renew" to the card), so it can
/// read again what the other screen may have changed.
mixin RefreshOnReturn<T extends StatefulWidget> on State<T>
    implements RouteAware {
  ModalRoute<void>? _route;

  /// This screen is visible again.
  void onReturned();

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final route = ModalRoute.of(context);
    if (route == _route) return;
    appRouteObserver.unsubscribe(this);
    _route = route;
    if (route != null) appRouteObserver.subscribe(this, route);
  }

  @override
  void dispose() {
    appRouteObserver.unsubscribe(this);
    super.dispose();
  }

  @override
  void didPopNext() => onReturned();

  @override
  void didPush() {}

  @override
  void didPop() {}

  @override
  void didPushNext() {}
}
