import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:gym_tracker/features/guide/presentation/guide_ask_link.dart';
import 'package:gym_tracker/features/guide/presentation/guide_providers.dart';

/// The help flag, on (no PostHog, no kept answer).
class GuideFlagOn extends InAppGuideFlag {
  @override
  bool build() => true;
}

/// What a page passes a view as `askLink` while the help is on.
Widget? realAskLink(String query, {required bool error}) =>
    GuideAskLink(query: query, error: error);

/// A view with the help flag on, for the real [GuideAskLink] to show.
Widget withGuideOn(Widget child) => ProviderScope(
  overrides: [inAppGuideEnabledProvider.overrideWith(GuideFlagOn.new)],
  child: child,
);

/// A stand-in link that records the question it was built for.
Widget? Function(String, {required bool error}) recordingAskLink(
  List<(String, bool)> asked,
) => (query, {required error}) {
  asked.add((query, error));
  return Text('ask: $query', key: const Key('test_ask_link'));
};
