import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:go_router/go_router.dart';
import 'package:gym_tracker/core/analytics/analytics.dart';
import 'package:gym_tracker/core/ui/app_ui.dart';
import 'package:gym_tracker/features/guide/domain/entities/guide_target.dart';
import 'package:gym_tracker/features/guide/presentation/guide_texts.dart';
import 'package:gym_tracker/l10n/l10n.dart';

/// The `extra` the guide hands to the screen it opens: which control to
/// point at. A link never carries one, so a deep link never shows a
/// spotlight.
class GuideSpotlight {
  const new(this.target);

  final GuideTarget target;
}

/// The `extra` the router gave this screen, or null when there is none (or
/// the screen is not under a router, as in widget tests).
Object? guideExtraOf(BuildContext context) {
  try {
    return GoRouterState.of(context).extra;
    // Not inside a route: nothing to point at.
  } on Object {
    return null;
  }
}

/// Wraps a control the spotlight can point at. Without a
/// [GuideSpotlightScope] above it, it is just [child].
class GuideTargetMarker extends StatefulWidget {
  const new({required this.target, required this.child, super.key});

  final GuideTarget target;
  final Widget child;

  @override
  State<GuideTargetMarker> createState() => _GuideTargetMarkerState();
}

class _GuideTargetMarkerState extends State<GuideTargetMarker> {
  final GlobalKey _key = GlobalKey();
  _GuideScopeState? _scope;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _scope?.unregister(widget.target, _key);
    _scope = context.dependOnInheritedWidgetOfExactType<_ScopeData>()?.state
      ?..register(widget.target, _key);
  }

  @override
  void dispose() {
    _scope?.unregister(widget.target, _key);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) =>
      KeyedSubtree(key: _key, child: widget.child);
}

class _ScopeData extends InheritedWidget {
  const new({required this.state, required super.child});

  final _GuideScopeState state;

  @override
  bool updateShouldNotify(_ScopeData old) => false;
}

/// Placed around a screen's body. When the screen was opened by the guide
/// ([extra] is a [GuideSpotlight]), it waits for the first frame, scrolls
/// the marked control into view and shows the spotlight on it, once. A
/// missing control means no spotlight and no error.
class GuideSpotlightScope extends StatefulWidget {
  const new({required this.extra, required this.child, super.key});

  /// `GoRouterState.of(context).extra`.
  final Object? extra;
  final Widget child;

  @override
  State<GuideSpotlightScope> createState() => _GuideScopeState();
}

class _GuideScopeState extends State<GuideSpotlightScope> {
  final _keys = <GuideTarget, GlobalKey>{};
  bool _shown = false;

  void register(GuideTarget target, GlobalKey key) {
    _keys[target] = key;
    // The control can come after the first frame (the screen was still
    // loading its data): show the waiting spotlight now.
    final extra = widget.extra;
    if (!_shown && extra is GuideSpotlight && extra.target == target) {
      WidgetsBinding.instance.addPostFrameCallback((_) => unawaited(_show()));
    }
  }

  void unregister(GuideTarget target, GlobalKey key) {
    if (_keys[target] == key) _keys.remove(target);
  }

  @override
  void initState() {
    super.initState();
    if (widget.extra is GuideSpotlight) {
      WidgetsBinding.instance.addPostFrameCallback((_) => unawaited(_show()));
    }
  }

  // The guide can open the screen the person is already on (home): the same
  // scope then gets a new request and must show it once more.
  @override
  void didUpdateWidget(GuideSpotlightScope oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.extra is GuideSpotlight &&
        !identical(widget.extra, oldWidget.extra)) {
      _shown = false;
      WidgetsBinding.instance.addPostFrameCallback((_) => unawaited(_show()));
    }
  }

  Future<void> _show() async {
    if (_shown || !mounted) return;
    final extra = widget.extra;
    if (extra is! GuideSpotlight) return;
    final target = extra.target;
    final control = _keys[target]?.currentContext;
    // Not built yet: [register] calls again when it is.
    if (control == null) return;
    // Measure only once the screen has finished sliding in, or the hole
    // lands where the control was mid-transition.
    final animation = ModalRoute.of(context)?.animation;
    if (animation != null && animation.status != AnimationStatus.completed) {
      void onStatus(AnimationStatus status) {
        if (status != AnimationStatus.completed) return;
        animation.removeStatusListener(onStatus);
        unawaited(_show());
      }

      animation.addStatusListener(onStatus);
      return;
    }
    _shown = true;
    await Scrollable.ensureVisible(control);
    if (!mounted || !context.mounted) return;
    final box = control.findRenderObject();
    if (box is! RenderBox || !box.attached || !box.hasSize) return;
    final rect = box.localToGlobal(Offset.zero) & box.size;
    final hint = context.l10n.guideSpotOf(target);
    unawaited(
      Analytics.capture('guide_spotlight_shown', {'target': target.name}),
    );
    unawaited(showAppSpotlight(context, rect: rect, hint: hint));
  }

  @override
  Widget build(BuildContext context) =>
      _ScopeData(state: this, child: widget.child);
}
