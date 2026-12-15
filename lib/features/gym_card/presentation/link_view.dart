import 'package:flutter/material.dart';
import 'package:gym_tracker/core/adaptive/adaptive.dart';
import 'package:gym_tracker/core/network/app_failure.dart';
import 'package:gym_tracker/core/theme/app_dimens.dart';
import 'package:gym_tracker/core/theme/app_palette.dart';
import 'package:gym_tracker/core/theme/app_text_styles.dart';
import 'package:gym_tracker/core/ui/app_ui.dart';
import 'package:gym_tracker/core/widgets/state_views.dart';
import 'package:gym_tracker/features/gym_card/domain/entities/link_code.dart';
import 'package:gym_tracker/l10n/l10n.dart';

/// "Link your gym card" (design board "AzmLink"): the 6-character code the
/// front desk made, typed in six boxes or scanned. Pure UI: the code and what
/// to do with it come in as callbacks.
///
/// Nothing is sent until the member taps Link ([onSubmit]). A refusal shows
/// inline ([failure]); the boxes keep what was typed.
class LinkView extends StatefulWidget {
  const new({
    required this.gymName,
    required this.onSubmit,
    this.busy = false,
    this.failure,
    this.onEdited,
    this.onScan,
    this.needsEmail = false,
    this.onOpenAccount,
    super.key,
  });

  final String gymName;
  final ValueChanged<LinkCode>? onSubmit;

  /// The code is on its way to the server: the button says so and is off.
  final bool busy;

  /// Why the last code was refused, shown under the boxes.
  final AppFailure? failure;

  /// The member changed the code (a refusal no longer applies).
  final VoidCallback? onEdited;

  /// Opens the camera. Null hides the button.
  final VoidCallback? onScan;

  /// The account has no email yet: the server refuses cards for it.
  final bool needsEmail;
  final VoidCallback? onOpenAccount;

  @override
  State<LinkView> createState() => _LinkViewState();
}

class _LinkViewState extends State<LinkView> {
  final _controller = TextEditingController();

  @override
  void initState() {
    super.initState();
    var last = _controller.text;
    _controller.addListener(() {
      setState(() {});
      if (_controller.text != last) {
        last = _controller.text;
        widget.onEdited?.call();
      }
    });
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  LinkCode? get _code => LinkCode.tryParse(_controller.text);

  void _submit() {
    final code = _code;
    if (code != null && !widget.busy) widget.onSubmit?.call(code);
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final palette = context.palette;
    if (widget.needsEmail) {
      return AppScaffold(
        title: l10n.cardLinkTitle,
        body: EmptyView(
          key: const Key('link_needs_email'),
          icon: AdaptiveIcons.person(context),
          message: l10n.cardNeedsEmailTitle,
          detail: l10n.cardNeedsEmailBody,
          action: widget.onOpenAccount == null
              ? null
              : AppPrimaryButton(
                  key: const Key('link_open_account'),
                  label: l10n.cardNeedsEmailAction,
                  onPressed: widget.onOpenAccount,
                ),
        ),
      );
    }
    final failure = widget.failure;
    return AppScaffold(
      title: l10n.cardLinkTitle,
      padBottom: false,
      body: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Expanded(
            child: ListView(
              padding: EdgeInsetsDirectional.symmetric(
                horizontal: AppDimens.md,
              ),
              children: [
                SizedBox(height: AppDimens.sm),
                Text(
                  l10n.cardLinkBody,
                  style: AppTextStyles.body.copyWith(
                    color: palette.textSecondary,
                    height: 1.6,
                  ),
                ),
                SizedBox(height: AppDimens.md),
                AppCard(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    spacing: AppDimens.xs,
                    children: [
                      Text(
                        widget.gymName,
                        key: const Key('link_gym'),
                        style: AppTextStyles.title.copyWith(
                          color: palette.textPrimary,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                      Text(
                        l10n.cardLinkPrivacy,
                        style: AppTextStyles.caption.copyWith(
                          color: palette.textSecondary,
                          height: 1.5,
                        ),
                      ),
                    ],
                  ),
                ),
                SizedBox(height: AppDimens.scaled(18)),
                AppCodeField(
                  key: const Key('link_code'),
                  label: l10n.cardLinkCodeLabel,
                  controller: _controller,
                  length: LinkCode.length,
                  clean: LinkCode.clean,
                  hasError: failure != null,
                  autofocus: true,
                  onSubmitted: (_) => _submit(),
                ),
                SizedBox(height: AppDimens.scaled(18)),
                // One fixed slot: the hint and the error swap here, so the
                // boxes never move.
                ConstrainedBox(
                  constraints: BoxConstraints(minHeight: AppDimens.scaled(64)),
                  child: failure == null
                      ? Text(
                          l10n.cardLinkHint,
                          key: const Key('link_message'),
                          style: AppTextStyles.body.copyWith(
                            color: palette.textSecondary,
                            height: 1.6,
                          ),
                        )
                      : Semantics(
                          liveRegion: true,
                          child: Text(
                            failure.message(l10n),
                            key: const Key('link_message'),
                            textAlign: TextAlign.center,
                            style: AppTextStyles.body.copyWith(
                              color: palette.error,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                        ),
                ),
                if (widget.onScan != null) ...[
                  SizedBox(height: AppDimens.sm),
                  AppSecondaryButton(
                    key: const Key('link_scan'),
                    icon: AdaptiveIcons.scanQr(context),
                    label: l10n.cardLinkScan,
                    onPressed: widget.busy ? null : widget.onScan,
                  ),
                ],
              ],
            ),
          ),
          SafeArea(
            top: false,
            child: Padding(
              padding: EdgeInsetsDirectional.fromSTEB(
                AppDimens.md,
                0,
                AppDimens.md,
                AppDimens.md,
              ),
              child: AppPrimaryButton(
                key: const Key('link_submit'),
                label: widget.busy
                    ? l10n.cardLinkInProgress
                    : l10n.cardLinkAction,
                onPressed:
                    widget.onSubmit != null && _code != null && !widget.busy
                    ? _submit
                    : null,
              ),
            ),
          ),
        ],
      ),
    );
  }
}
