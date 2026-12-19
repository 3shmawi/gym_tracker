import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:gym_tracker/core/ui/app_ui.dart';

import '../../helpers/pump_app.dart';

void main() {
  Widget page() => AppScaffold(
    title: 'Page',
    padBottom: false,
    body: AppPinnedActionBody(
      action: AppPrimaryButton(
        key: const Key('action'),
        label: 'Save',
        onPressed: () {},
      ),
      children: const <Widget>[
        TextField(key: Key('field')),
        SizedBox(height: 1200),
      ],
    ),
  );

  testWidgets('pinned below the scrolling content', (tester) async {
    await tester.pumpApp(page());
    final action = tester.getRect(find.byKey(const Key('action')));
    final field = tester.getRect(find.byKey(const Key('field')));
    expect(action.top, greaterThan(field.bottom));
    expect(action.bottom, lessThan(tester.view.physicalSize.height));
    // Scrolling the content leaves the button where it is.
    await tester.drag(
      find.byType(SingleChildScrollView),
      const Offset(0, -300),
    );
    await tester.pump();
    expect(tester.getRect(find.byKey(const Key('action'))), action);
  });

  testWidgets('while the keyboard is up it moves into the content', (
    tester,
  ) async {
    await tester.pumpApp(page());
    final pinned = tester.getRect(find.byKey(const Key('action')));
    tester.view.viewInsets = const FakeViewPadding(bottom: 600);
    addTearDown(tester.view.resetViewInsets);
    await tester.pump();
    await tester.pump();
    // Now at the end of the 1200px of content: below the screen, scrolled to.
    final inContent = find.descendant(
      of: find.byType(SingleChildScrollView),
      matching: find.byKey(const Key('action')),
    );
    expect(inContent, findsOneWidget);
    tester.view.resetViewInsets();
    await tester.pump();
    await tester.pump();
    expect(inContent, findsNothing);
    expect(tester.getRect(find.byKey(const Key('action'))), pinned);
  });
}
