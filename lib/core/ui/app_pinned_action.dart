import 'package:flutter/material.dart';
import 'package:gym_tracker/core/router/link_guard.dart';
import 'package:gym_tracker/core/theme/app_dimens.dart';

/// A scrolling screen with one action pinned at the bottom (Send, Save).
///
/// While the keyboard is up the action is not pinned: it moves to the end of
/// the scrolling content, so it can never sit on top of the field the person
/// is typing in (on a small phone the pinned button and the keyboard left
/// almost no room for the fields). Closing the keyboard pins it again.
///
/// Use it as the body of an `AppScaffold(padBottom: false)`: the action pads
/// itself above the home indicator. The scaffold resizes its body for the
/// keyboard, so the keyboard is read from the view, not from `MediaQuery`.
class AppPinnedActionBody extends StatefulWidget {
  const new({
    required this.children,
    required this.action,
    this.onRefresh,
    this.controller,
    super.key,
  });

  /// The scrolling content, top to bottom.
  final List<Widget> children;

  /// The pinned button (usually an `AppPrimaryButton`); null: nothing pinned.
  final Widget? action;

  /// Pull down to read again; null turns it off.
  final Future<void> Function()? onRefresh;
  final ScrollController? controller;

  @override
  State<AppPinnedActionBody> createState() => _AppPinnedActionBodyState();
}

class _AppPinnedActionBodyState extends State<AppPinnedActionBody>
    with WidgetsBindingObserver, IgnoresLinks {
  var _keyboard = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _keyboard = _keyboardUp();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  bool _keyboardUp() {
    final views = WidgetsBinding.instance.platformDispatcher.views;
    return views.any((view) => view.viewInsets.bottom > 0);
  }

  @override
  void didChangeMetrics() {
    final up = _keyboardUp();
    if (up != _keyboard && mounted) setState(() => _keyboard = up);
  }

  @override
  Widget build(BuildContext context) {
    final action = widget.action;
    final padding = EdgeInsetsDirectional.symmetric(horizontal: AppDimens.md);
    // Not a lazy list: the whole form is built, so every field is laid out
    // (and found by a screen reader or a test) wherever it is scrolled.
    Widget list = SingleChildScrollView(
      controller: widget.controller,
      physics: widget.onRefresh == null
          ? null
          : const AlwaysScrollableScrollPhysics(),
      padding: padding,
      keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          ...widget.children,
          if (action != null && _keyboard) ...[
            SizedBox(height: AppDimens.md),
            action,
          ],
          SizedBox(height: AppDimens.md),
        ],
      ),
    );
    final refresh = widget.onRefresh;
    if (refresh != null) {
      list = RefreshIndicator.adaptive(onRefresh: refresh, child: list);
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Expanded(child: list),
        if (action != null && !_keyboard)
          SafeArea(
            top: false,
            child: Padding(
              padding: EdgeInsetsDirectional.fromSTEB(
                AppDimens.md,
                AppDimens.md,
                AppDimens.md,
                AppDimens.md,
              ),
              child: action,
            ),
          ),
      ],
    );
  }
}
