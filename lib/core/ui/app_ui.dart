import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
import 'package:gym_tracker/core/adaptive/adaptive.dart';
import 'package:gym_tracker/core/router/route_up.dart';
import 'package:gym_tracker/core/theme/app_dimens.dart';
import 'package:gym_tracker/core/theme/app_palette.dart';
import 'package:liquid_glass_widgets/liquid_glass_widgets.dart';

export 'app_controls.dart';
export 'app_dashed_button.dart';
export 'app_gym_controls.dart';
export 'app_line_chart.dart';
export 'app_pinned_action.dart';
export 'app_spotlight.dart';
export 'azm_level_figure.dart';
export 'azm_logo_animation.dart';

/// The app's UI style: Liquid Glass (iOS 26/27 look) on every platform,
/// via liquid_glass_widgets. Screens use these wrappers, never a glass
/// widget directly, so the style can change in this one file — e.g. to
/// Flutter's own Cupertino Liquid Glass when it ships.
///
/// Quality: premium (Impeller shader) on iOS, standard elsewhere; Reduce
/// Motion and Increase Contrast are respected automatically.
abstract final class AppUi {
  static const style = 'glass';

  /// Devices without a real GPU (software-rendered emulators) can't keep up
  /// with the glass shaders. `--dart-define=GLASS_LITE=true` draws plain
  /// solid surfaces instead and skips the shader preload.
  static const lite = bool.fromEnvironment('GLASS_LITE');

  static bool _forcedLite = false;

  /// Plain surfaces for the whole run, decided at start: Google's test
  /// devices (`TestDevice.isTestLab`), emulators that crash on the glass
  /// shaders. Call before [initialize].
  static void forceLite() => _forcedLite = true;

  @visibleForTesting
  static void debugResetLite() => _forcedLite = false;

  static bool get _lite => lite || _forcedLite;

  /// Cards sit in scrolling lists, so they always use the lightweight
  /// shader. Premium (the iOS default) captures the screen behind every
  /// card; with a list of cards that used too much memory and iOS killed
  /// the app while scrolling (Sentry GYM_TRACKER-12). The package docs say
  /// premium is for static, non-scrolling surfaces only.
  static const GlassQuality cardQuality = GlassQuality.standard;

  /// The glass look of the whole app (`GlassThemeData.simple`).
  static const double glassBlur = 10;
  static const double glassThickness = 30;

  /// Every glass card is glass with no blur. The blur is a `BackdropFilter`:
  /// on Impeller it stops the render pass and copies the screen behind the
  /// card, on every scroll frame, over the card's whole visible area, which
  /// made scrolling heavy (docs/performance.md). Behind cards is only the
  /// soft brand gradient, which a blur barely changes; the shader (tint,
  /// rim, highlight) stays. Bars, buttons and sheets keep their blur.
  static const cardSettings = LiquidGlassSettings(
    blur: 0,
    thickness: glassThickness,
  );

  static Future<void> initialize() => _lite
      ? LiquidGlassWidgets.initialize(warmUpMode: GlassWarmUpMode.never)
      : LiquidGlassWidgets.initialize();

  static Widget wrap(Widget app) {
    final glass = LiquidGlassWidgets.wrap(
      child: app,
      brightnessResolver: Theme.maybeBrightnessOf,
      theme: GlassThemeData.simple(
        blur: glassBlur,
        thickness: glassThickness,
        quality: defaultTargetPlatform == TargetPlatform.iOS
            ? GlassQuality.premium
            : GlassQuality.standard,
      ),
    );
    return _lite ? testWrap(glass) : glass;
  }

  /// Tests (and accessibility checks) run with solid surfaces: the most
  /// readable variant, and no shader needed in flutter_test.
  static Widget testWrap(Widget child) =>
      GlassAccessibilityScope(reduceTransparency: true, child: child);

  /// Whether to draw plain surfaces here: `GLASS_LITE`, or Reduce
  /// Transparency / Increase Contrast (and widget tests, via [testWrap]).
  /// Lite draws no shader, no blur, no blurred shadow and no screen
  /// capture, so it stays cheap even in software rendering.
  static bool isLite(BuildContext context) =>
      _lite || GlassAccessibilityData.of(context).reduceTransparency;
}

/// Glass needs something behind it: a soft gradient from the brand color.
/// Screens with photos pass their own [AppScaffold.background].
class AppBackground extends StatelessWidget {
  const new({super.key});

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final palette = context.palette;
    return DecoratedBox(
      decoration: BoxDecoration(
        gradient: LinearGradient(
          begin: AlignmentDirectional.topStart,
          end: AlignmentDirectional.bottomEnd,
          colors: [palette.glowStart, scheme.surface, palette.glowEnd],
        ),
      ),
      child: const SizedBox.expand(),
    );
  }
}

/// Centers [child] at most [AppDimens.maxContentWidth] wide (tablets).
Widget _constrained(Widget child) => Center(
  child: ConstrainedBox(
    constraints: const BoxConstraints(maxWidth: AppDimens.maxContentWidth),
    child: child,
  ),
);

/// The home indicator's height. A list that runs to the bottom edge
/// (`AppScaffold(padBottom: false)`, no dock under it) adds it under its last
/// item, so it scrolls behind the indicator and its end still clears it.
extension AppBottomInset on BuildContext {
  double get bottomInset => MediaQuery.paddingOf(this).bottom;
}

class AppScaffold extends StatelessWidget {
  const new({
    required this.body,
    this.title,
    this.titleWidget,
    this.leading,
    this.actions = const [],
    this.background,
    this.padBottom = true,
    this.resizeForKeyboard = true,
    super.key,
  });

  final String? title;

  /// Instead of [title], for a bar that shows more than a name (home: the
  /// level figure, the title and the level). It lays itself out in the
  /// title slot; [title] is ignored when this is set.
  final Widget? titleWidget;

  /// The button at the bar's start edge. Defaults to a back button when the
  /// page can pop; pass one (e.g. close) to replace it.
  final Widget? leading;

  /// Buttons at the bar's end edge.
  final List<Widget> actions;
  final Widget body;

  /// Keeps the body above the home indicator. Pass false when the body ends
  /// in a dock that pads itself (`SafeArea(top: false)`), so the dock's
  /// surface reaches the bottom edge instead of stopping above a strip of
  /// background, or in a list that pads its end with `context.bottomInset`.
  final bool padBottom;

  /// Lifts the body over the keyboard. Pass false on a screen that has no
  /// text field of its own: a sheet's keyboard would squeeze it from behind.
  final bool resizeForKeyboard;

  /// The glass bar's height: room for the 48-pt buttons (design: `.ib`).
  static const barHeight = 56.0;

  /// Defaults to [AppBackground]; pass a photo for image-rich screens.
  final Widget? background;

  @override
  Widget build(BuildContext context) {
    // This page's own route, not the whole navigator: Navigator.canPop()
    // is true for the home page too while settings is on top, and a rebuild
    // then (e.g. a language change) left home with a back button.
    final canPop = ModalRoute.of(context)?.impliesAppBarDismissal ?? false;
    // No dead ends: a page opened with nothing behind it (a link, a
    // notification, a `go`) still leads up to its parent, or home.
    final path = leading == null && !canPop ? currentPathOf(context) : null;
    final up = path == null || isRootPath(path) ? null : upOf(path);
    final start =
        leading ??
        (canPop
            ? AppIconButton(
                icon: AdaptiveIcons.back(context),
                tooltip: MaterialLocalizations.of(context).backButtonTooltip,
                onPressed: () => Navigator.of(context).maybePop(),
              )
            : up == null
            ? null
            : AppIconButton(
                icon: AdaptiveIcons.back(context),
                tooltip: MaterialLocalizations.of(context).backButtonTooltip,
                onPressed: () => context.go(up),
              ));
    final hasBar =
        title != null ||
        titleWidget != null ||
        actions.isNotEmpty ||
        start != null;
    final scaffold = AppUi.isLite(context)
        ? _lite(context, start: start, hasBar: hasBar)
        : _glass(context, start: start, hasBar: hasBar);
    if (up == null) return scaffold;
    // Android's system back does the same instead of closing the app.
    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) context.go(up);
      },
      child: scaffold,
    );
  }

  Widget _glass(
    BuildContext context, {
    required Widget? start,
    required bool hasBar,
  }) {
    return GlassScaffold(
      background: background ?? const AppBackground(),
      // The body sits below the bar, not behind it: our screens don't add a
      // spacer for the bar, so their top row (e.g. "change day") was under
      // the glass bar and could not be tapped.
      extendBody: false,
      resizeToAvoidBottomInset: resizeForKeyboard,
      appBar: hasBar
          ? GlassAppBar(
              toolbarHeight: AppScaffold.barHeight,
              padding: EdgeInsetsDirectional.symmetric(
                horizontal: AppDimens.md,
              ),
              // Like the design and the lite bar: the title follows the
              // start button; the actions sit at the end edge.
              centerTitle: false,
              // Like the title: an InkWell at either edge (the welcome
              // screen's language pill) needs a Material too.
              leading: start == null ? null : _material(start),
              // A tappable title (the home level, an InkWell) needs a
              // Material; GlassAppBar doesn't give it one.
              title: titleWidget != null
                  ? Material(
                      type: MaterialType.transparency,
                      child: titleWidget,
                    )
                  : (title == null
                        ? null
                        : Text(
                            title!,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                          )),
              actions: actions.isEmpty
                  ? null
                  : [for (final action in actions) _material(action)],
            )
          : null,
      // Transparent Material: ListTile, InkWell, TextField… need one, and
      // GlassScaffold (unlike Scaffold) doesn't provide it.
      body: Material(
        type: MaterialType.transparency,
        // With a bar, the scaffold already places the body below the
        // status bar and the bar.
        child: SafeArea(
          top: !hasBar,
          bottom: padBottom,
          child: _constrained(body),
        ),
      ),
    );
  }
}

/// A transparent Material for a bar child: GlassAppBar gives none.
Widget _material(Widget child) =>
    Material(type: MaterialType.transparency, child: child);

/// Lite mode: a plain bar and body. GlassScaffold re-captures the screen
/// behind it every frame, which slow devices and software-rendered
/// emulators can't keep up with.
extension on AppScaffold {
  Widget _lite(
    BuildContext context, {
    required Widget? start,
    required bool hasBar,
  }) {
    final theme = Theme.of(context);
    return Material(
      color: theme.colorScheme.surface,
      child: Stack(
        children: [
          if (background != null) Positioned.fill(child: background!),
          SafeArea(
            bottom: padBottom,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                if (hasBar)
                  Padding(
                    padding: EdgeInsets.symmetric(
                      horizontal: AppDimens.sm,
                      vertical: AppDimens.xs,
                    ),
                    child: Row(
                      children: [
                        ?start,
                        SizedBox(width: AppDimens.sm),
                        Expanded(
                          child:
                              titleWidget ??
                              (title == null
                                  ? const SizedBox.shrink()
                                  : Semantics(
                                      header: true,
                                      child: Text(
                                        title!,
                                        maxLines: 1,
                                        overflow: TextOverflow.ellipsis,
                                        style: theme.textTheme.titleLarge,
                                      ),
                                    )),
                        ),
                        ...actions,
                      ],
                    ),
                  ),
                Expanded(child: _constrained(body)),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

/// Pull down to read again. Wraps a scrolling [child] (a `ListView` with
/// [physics], so a short list can be pulled too); with [fill] a child that
/// does not scroll (an empty state) is made pullable and keeps its place in
/// the middle. The spinner follows the platform. Null [onRefresh]: [child]
/// as it is. The screen keeps showing its data while it reloads.
class AppRefreshable extends StatelessWidget {
  const new({
    required this.onRefresh,
    required this.child,
    this.fill = false,
    super.key,
  });

  final Future<void> Function()? onRefresh;
  final Widget child;

  /// [child] is not a scroll view: make it one, as tall as the space.
  final bool fill;

  /// For the `ListView` inside: pullable even when the content is short.
  static const physics = AlwaysScrollableScrollPhysics();

  @override
  Widget build(BuildContext context) {
    final refresh = onRefresh;
    if (refresh == null) return child;
    return RefreshIndicator.adaptive(
      onRefresh: refresh,
      child: fill
          ? LayoutBuilder(
              builder: (context, constraints) => SingleChildScrollView(
                physics: physics,
                child: ConstrainedBox(
                  constraints: BoxConstraints(minHeight: constraints.maxHeight),
                  child: Center(child: child),
                ),
              ),
            )
          : child,
    );
  }
}

class AppCard extends StatelessWidget {
  const new({required this.child, this.tall = false, this.padding, super.key});

  final Widget child;

  /// Inside the card; null: the card's usual 16. A card that lays out its
  /// own content edge to edge (the exercise picture stage) passes zero.
  final EdgeInsetsGeometry? padding;

  /// For a card that can grow taller than the screen, like a whole history
  /// list: drawn as a flat card (how iOS draws long list cards) with no
  /// glass. Glass samples the screen behind its whole area, so one very tall
  /// glass card used too much memory while scrolling and iOS killed the app
  /// (Sentry GYM_TRACKER-12).
  final bool tall;

  @override
  Widget build(BuildContext context) {
    if (!AppUi.isLite(context)) {
      if (tall) {
        return GlassContainer.card(
          surfaceStyle: GlassSurfaceStyle.solid,
          shape: LiquidRoundedSuperellipse(borderRadius: AppDimens.radiusMd),
          padding: padding ?? const EdgeInsets.all(16),
          child: child,
        );
      }
      return GlassContainer.card(
        quality: AppUi.cardQuality,
        // Per-card settings only apply on the card's own layer (it is one
        // anyway inside GlassScaffold).
        useOwnLayer: true,
        settings: AppUi.cardSettings,
        padding: padding ?? const EdgeInsets.all(16),
        child: child,
      );
    }
    // Lite: a near-solid fill, no blur and no blurred shadow (cheap to draw,
    // even in software). Material, so ListTile / InkWell ink stays visible.
    return Material(
      color: Theme.of(context).colorScheme.surfaceContainerHigh,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(AppDimens.radiusMd),
      ),
      clipBehavior: Clip.antiAlias,
      child: Padding(
        padding: padding ?? EdgeInsets.all(AppDimens.md),
        child: child,
      ),
    );
  }
}

/// A glass icon button with a tooltip (also its accessibility label).
class AppIconButton extends StatelessWidget {
  const new({
    required this.icon,
    required this.tooltip,
    required this.onPressed,
    this.plain = false,
    this.dot = false,
    super.key,
  });

  final IconData icon;
  final String tooltip;
  final VoidCallback onPressed;

  /// A small brand dot at the top end ("new"). Put the word in [tooltip]
  /// too: the dot alone is colour only.
  final bool dot;

  /// Just the icon, no round surface (a button inside a list row, like
  /// "How to do it" on the workout screen): same 48×48 target.
  final bool plain;

  @override
  Widget build(BuildContext context) {
    // One semantics node with label + action, at least 48×48 (Android and
    // iOS tap-target guidelines).
    return Tooltip(
      message: tooltip,
      child: Semantics(
        button: true,
        label: tooltip,
        onTap: onPressed,
        child: ExcludeSemantics(
          child: ConstrainedBox(
            constraints: const BoxConstraints(minWidth: 48, minHeight: 48),
            // Shrink-wrapped: a plain Center grows to the whole slot it gets
            // (the bar's leading slot is as wide as the bar), which pushed
            // the button to the middle and left the title no room.
            child: Center(
              widthFactor: 1,
              heightFactor: 1,
              child: _withDot(
                context,
                plain
                    ? _PlainIconButton(icon: icon, onPressed: onPressed)
                    : AppUi.isLite(context)
                    ? _LiteIconButton(icon: icon, onPressed: onPressed)
                    : GlassButton(
                        icon: Icon(icon),
                        onTap: onPressed,
                        // The default (56) drew past the 48-pt slot, so
                        // neighbouring buttons and the title overlapped.
                        width: AppDimens.minTouchTarget,
                        height: AppDimens.minTouchTarget,
                        iconSize: AppDimens.iconMd,
                      ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// [AppIconButton.dot]: the button with a brand dot at its top end.
extension on AppIconButton {
  Widget _withDot(BuildContext context, Widget button) {
    if (!dot) return button;
    return Stack(
      clipBehavior: Clip.none,
      children: [
        button,
        PositionedDirectional(
          top: AppDimens.xs,
          end: AppDimens.xs,
          child: IgnorePointer(
            child: Container(
              key: const Key('app_icon_button_dot'),
              width: AppDimens.sm,
              height: AppDimens.sm,
              decoration: BoxDecoration(
                color: context.palette.brand,
                shape: BoxShape.circle,
              ),
            ),
          ),
        ),
      ],
    );
  }
}

/// [AppIconButton.plain]: the icon with an ink splash, no surface.
class _PlainIconButton extends StatelessWidget {
  const new({required this.icon, required this.onPressed});

  final IconData icon;
  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) => Material(
    type: MaterialType.transparency,
    shape: const CircleBorder(),
    clipBehavior: Clip.antiAlias,
    child: InkWell(
      onTap: onPressed,
      child: SizedBox.square(
        dimension: AppDimens.minTouchTarget,
        child: Icon(
          icon,
          size: AppDimens.iconMd,
          color: Theme.of(context).colorScheme.onSurface,
        ),
      ),
    ),
  );
}

/// Lite mode: a solid round button, no shader or blur.
class _LiteIconButton extends StatelessWidget {
  const new({required this.icon, required this.onPressed});

  final IconData icon;
  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) => Material(
    color: Theme.of(context).colorScheme.surfaceContainerHigh,
    shape: const CircleBorder(),
    clipBehavior: Clip.antiAlias,
    child: InkWell(
      onTap: onPressed,
      child: SizedBox.square(
        dimension: 44,
        child: Icon(icon, size: AppDimens.iconMd),
      ),
    ),
  );
}
