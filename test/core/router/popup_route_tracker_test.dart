import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:gym_tracker/core/router/popup_route_tracker.dart';

void main() {
  Widget app(PopupRouteTracker tracker, GlobalKey<NavigatorState> key) =>
      MaterialApp(
        navigatorKey: key,
        navigatorObservers: [tracker],
        home: const Scaffold(body: Text('home')),
      );

  testWidgets('counts sheets and dialogs, down to zero when they close', (
    tester,
  ) async {
    final tracker = PopupRouteTracker();
    final key = GlobalKey<NavigatorState>();
    await tester.pumpWidget(app(tracker, key));
    expect(tracker.count.value, 0);

    showModalBottomSheet<void>(
      context: key.currentContext!,
      builder: (_) => const SizedBox(height: 80),
    ).ignore();
    await tester.pumpAndSettle();
    expect(tracker.count.value, 1);
    showDialog<void>(
      context: key.currentContext!,
      builder: (_) => const AlertDialog(title: Text('dialog')),
    ).ignore();
    await tester.pumpAndSettle();
    expect(tracker.count.value, 2);

    key.currentState!.pop();
    await tester.pumpAndSettle();
    expect(tracker.count.value, 1);
    key.currentState!.pop();
    await tester.pumpAndSettle();
    expect(tracker.count.value, 0);
  });

  testWidgets('a sheet left open when the app is torn down is not counted '
      'in the next app', (tester) async {
    final tracker = PopupRouteTracker();
    final first = GlobalKey<NavigatorState>();
    await tester.pumpWidget(app(tracker, first));
    showModalBottomSheet<void>(
      context: first.currentContext!,
      builder: (_) => const SizedBox(height: 80),
    ).ignore();
    await tester.pumpAndSettle();
    expect(tracker.count.value, 1);

    // The whole app goes away with the sheet still open (no pop).
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pumpAndSettle();

    await tester.pumpWidget(app(tracker, GlobalKey<NavigatorState>()));
    await tester.pumpAndSettle();
    expect(tracker.count.value, 0);
  });
}
