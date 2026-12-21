import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:gym_tracker/core/ui/app_ui.dart';

/// Wraps [child] with the text scaled by [scale] (the row layout must not
/// move whatever the font size is).
Widget withTextScale(double scale, Widget child) => Builder(
  builder: (context) => MediaQuery(
    data: MediaQuery.of(context).copyWith(textScaler: TextScaler.linear(scale)),
    child: child,
  ),
);

/// The x of the end edge of every chevron in every [AppMenuRow] on screen.
List<double> chevronEnds(WidgetTester tester) => [
  for (final row in find.byType(AppMenuRow).evaluate())
    for (final chevron
        in find
            .descendant(
              of: find.byElementPredicate((e) => e == row),
              matching: find.byIcon(Icons.chevron_right),
            )
            .evaluate())
      tester.getTopRight(find.byElementPredicate((e) => e == chevron)).dx,
];

/// The x of the start of the tile of every [AppMenuRow] on screen: the left
/// edge of the first box inside the row (the 40-px tile or the logo).
List<double> tileStarts(WidgetTester tester) => [
  for (final row in find.byType(AppMenuRow).evaluate())
    tester
        .getTopLeft(
          find
              .descendant(
                of: find.byElementPredicate((e) => e == row),
                matching: find.byType(DecoratedBox),
              )
              .first,
        )
        .dx,
];

/// Every tile is 40 design pixels wide.
List<double> tileWidths(WidgetTester tester) => [
  for (final row in find.byType(AppMenuRow).evaluate())
    tester
        .getSize(
          find
              .descendant(
                of: find.byElementPredicate((e) => e == row),
                matching: find.byType(DecoratedBox),
              )
              .first,
        )
        .width,
];
