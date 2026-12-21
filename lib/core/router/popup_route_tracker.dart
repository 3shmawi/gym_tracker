import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

/// Counts the popup routes (bottom sheets, dialogs, action sheets: every
/// [PopupRoute]) open on any navigator it observes, so what floats above the
/// whole router (the workout pill, the mini player) can step aside instead of
/// covering a sheet's buttons.
class PopupRouteTracker extends NavigatorObserver {
  final Set<Route<dynamic>> _open = {};
  final ValueNotifier<int> _count = ValueNotifier(0);
  bool _scheduled = false;

  /// How many popup routes are open now. Updated after the frame that pushed
  /// or popped them (observers run while the navigator builds).
  ValueListenable<int> get count => _count;

  void _add(Route<dynamic>? route) {
    if (route is PopupRoute) _open.add(route);
    _sync();
  }

  void _remove(Route<dynamic>? route) {
    if (route != null) _open.remove(route);
    _sync();
  }

  void _sync() {
    // A navigator torn down with a sheet still open (the app rebuilt, a
    // test's app replaced) disposes the route without a pop: drop it, or
    // the pill would stay aside for good.
    _open.removeWhere((route) => route.navigator == null);
    if (_count.value == _open.length) return;
    final binding = SchedulerBinding.instance;
    if (binding.schedulerPhase == SchedulerPhase.idle) {
      _count.value = _open.length;
      return;
    }
    if (_scheduled) return;
    _scheduled = true;
    binding.addPostFrameCallback((_) {
      _scheduled = false;
      _count.value = _open.length;
    });
  }

  @override
  void didPush(Route<dynamic> route, Route<dynamic>? previousRoute) =>
      _add(route);

  @override
  void didPop(Route<dynamic> route, Route<dynamic>? previousRoute) =>
      _remove(route);

  @override
  void didRemove(Route<dynamic> route, Route<dynamic>? previousRoute) =>
      _remove(route);

  @override
  void didReplace({Route<dynamic>? newRoute, Route<dynamic>? oldRoute}) {
    _remove(oldRoute);
    _add(newRoute);
  }
}

/// The one tracker of the app, attached to the router.
final PopupRouteTracker popupRouteTracker = PopupRouteTracker();

/// How many sheets, dialogs and action sheets are open.
final openPopupCountProvider = NotifierProvider<OpenPopupCount, int>(
  OpenPopupCount.new,
);

class OpenPopupCount extends Notifier<int> {
  @override
  int build() {
    final count = popupRouteTracker.count;
    void update() {
      if (ref.mounted && count.value != state) state = count.value;
    }

    count.addListener(update);
    ref.onDispose(() => count.removeListener(update));
    return count.value;
  }
}
