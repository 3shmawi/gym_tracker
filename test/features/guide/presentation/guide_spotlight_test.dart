import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:gym_tracker/features/guide/domain/entities/guide_target.dart';
import 'package:gym_tracker/features/guide/presentation/guide_spotlight.dart';

import '../../../helpers/pump_app.dart';

const _spot = Key('app_spotlight');

/// A screen whose marked control comes only after its data loaded.
class _LateScreen extends StatefulWidget {
  const new({required this.extra});

  final Object? extra;

  @override
  State<_LateScreen> createState() => _LateScreenState();
}

class _LateScreenState extends State<_LateScreen> {
  bool _loaded = false;

  @override
  void initState() {
    super.initState();
    Future<void>.delayed(const Duration(milliseconds: 500), () {
      if (mounted) setState(() => _loaded = true);
    });
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    body: GuideSpotlightScope(
      extra: widget.extra,
      child: Center(
        child: _loaded
            ? const GuideTargetMarker(
                target: GuideTarget.planDays,
                child: SizedBox(width: 120, height: 48),
              )
            : const Text('loading'),
      ),
    ),
  );
}

void main() {
  testWidgets('a control built after loading still gets the spotlight', (
    tester,
  ) async {
    await tester.pumpApp(
      const _LateScreen(extra: GuideSpotlight(GuideTarget.planDays)),
    );
    await tester.pump();
    expect(find.byKey(_spot), findsNothing);

    await tester.pump(const Duration(milliseconds: 600));
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.byKey(_spot), findsOneWidget);

    // It closes by itself.
    await tester.pump(const Duration(seconds: 5));
    await tester.pumpAndSettle();
    expect(find.byKey(_spot), findsNothing);
  });

  testWidgets('a pushed screen shows the spotlight once it has slid in', (
    tester,
  ) async {
    await tester.pumpApp(
      Builder(
        builder: (context) => Scaffold(
          body: Center(
            child: TextButton(
              onPressed: () => Navigator.of(context).push(
                MaterialPageRoute<void>(
                  builder: (_) => const Scaffold(
                    body: GuideSpotlightScope(
                      extra: GuideSpotlight(GuideTarget.planDays),
                      child: Center(
                        child: GuideTargetMarker(
                          target: GuideTarget.planDays,
                          child: SizedBox(width: 120, height: 48),
                        ),
                      ),
                    ),
                  ),
                ),
              ),
              child: const Text('go'),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('go'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 50));
    // Still sliding in: not yet.
    expect(find.byKey(_spot), findsNothing);

    await tester.pumpAndSettle();
    expect(find.byKey(_spot), findsOneWidget);
    await tester.pump(const Duration(seconds: 5));
    await tester.pumpAndSettle();
  });

  testWidgets('no request, no spotlight', (tester) async {
    await tester.pumpApp(const _LateScreen(extra: null));
    await tester.pump(const Duration(seconds: 1));
    await tester.pumpAndSettle();
    expect(find.byKey(_spot), findsNothing);
  });
}
