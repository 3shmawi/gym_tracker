import 'package:flutter/material.dart';
import 'package:gym_tracker/core/adaptive/adaptive.dart';
import 'package:gym_tracker/core/theme/app_dimens.dart';
import 'package:gym_tracker/core/theme/app_palette.dart';
import 'package:gym_tracker/core/theme/app_text_styles.dart';
import 'package:gym_tracker/core/ui/app_ui.dart';
import 'package:gym_tracker/core/widgets/state_views.dart';
import 'package:gym_tracker/features/gym_requests/domain/entities/pay_options.dart';
import 'package:gym_tracker/features/gym_requests/domain/entities/request_input.dart';
import 'package:gym_tracker/features/gym_requests/presentation/renew_controller.dart';
import 'package:gym_tracker/features/gym_requests/presentation/request_format.dart';
import 'package:gym_tracker/features/gym_requests/presentation/request_widgets.dart';
import 'package:gym_tracker/l10n/l10n.dart';

/// "Renew by transfer": packages, then how to pay with an "I paid" box and
/// the payer and reference, then the result. Pure UI: the state and what to
/// do with it come in. Nothing leaves the phone until the member taps Send
/// ([onSubmit]); the payer and the reference are read from the fields only
/// then.
class RenewView extends StatefulWidget {
  const new({
    required this.options,
    required this.state,
    required this.onPick,
    required this.onContinue,
    required this.onMethod,
    required this.onPaid,
    required this.onCopy,
    required this.onOpenLink,
    required this.onSubmit,
    required this.onDone,
    required this.onSeeRequests,
    super.key,
  });

  final PayOptions options;
  final RenewState state;
  final ValueChanged<PayPackage> onPick;
  final VoidCallback onContinue;
  final ValueChanged<PayMethod> onMethod;
  final ValueChanged<bool> onPaid;

  /// Copies the text to the clipboard (the page says "Copied").
  final ValueChanged<String> onCopy;

  /// Opens a link that already passed `ipnLink`, in the browser.
  final ValueChanged<Uri> onOpenLink;
  final void Function(String payer, String reference) onSubmit;
  final VoidCallback onDone;
  final VoidCallback onSeeRequests;

  @override
  State<RenewView> createState() => _RenewViewState();
}

class _RenewViewState extends State<RenewView> {
  final _payer = TextEditingController();
  final _reference = TextEditingController();
  var _payerTouched = false;
  var _referenceTouched = false;

  @override
  void dispose() {
    _payer.dispose();
    _reference.dispose();
    super.dispose();
  }

  InputProblem? get _payerProblem => RequestText.payer(_payer.text).problem;
  InputProblem? get _referenceProblem =>
      RequestText.reference(_reference.text).problem;

  bool get _canSend {
    final s = widget.state;
    return s.paid &&
        s.method != null &&
        s.package != null &&
        !s.busy &&
        _payerProblem == null &&
        _referenceProblem == null;
  }

  void _send() {
    if (!_canSend) return;
    widget.onSubmit(_payer.text, _reference.text);
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final state = widget.state;
    return AppScaffold(
      title: l10n.reqRenewButton,
      padBottom: false,
      body: switch (state.step) {
        RenewStep.package => _Packages(
          options: widget.options,
          selected: state.package,
          onPick: widget.onPick,
          onContinue: widget.onContinue,
        ),
        RenewStep.pay => _Pay(
          options: widget.options,
          state: state,
          payer: _payer,
          reference: _reference,
          payerError: _payerTouched ? _payerText(l10n) : null,
          referenceError: _referenceTouched ? _referenceText(l10n) : null,
          canSend: _canSend,
          onMethod: widget.onMethod,
          onPaid: widget.onPaid,
          onCopy: widget.onCopy,
          onOpenLink: widget.onOpenLink,
          onPayerChanged: (_) => setState(() => _payerTouched = true),
          onReferenceChanged: (_) => setState(() => _referenceTouched = true),
          onSend: _send,
        ),
        RenewStep.done => RequestDone(
          body: l10n.reqDoneRenewBody,
          onDone: widget.onDone,
          onSeeRequests: widget.onSeeRequests,
        ),
      },
    );
  }

  String? _payerText(AppLocalizations l10n) => switch (_payerProblem) {
    null => null,
    InputProblem.empty => l10n.reqErrPayerEmpty,
    InputProblem.tooLong || InputProblem.badChars => l10n.reqErrPayerLong,
  };

  String? _referenceText(AppLocalizations l10n) => switch (_referenceProblem) {
    null => null,
    InputProblem.tooLong => l10n.reqErrReferenceLong,
    InputProblem.empty || InputProblem.badChars => l10n.reqErrReferenceChars,
  };
}

class _Packages extends StatelessWidget {
  const new({
    required this.options,
    required this.selected,
    required this.onPick,
    required this.onContinue,
  });

  final PayOptions options;
  final PayPackage? selected;
  final ValueChanged<PayPackage> onPick;
  final VoidCallback onContinue;

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final palette = context.palette;
    if (options.packages.isEmpty) {
      return EmptyView(
        key: const Key('renew_no_packages'),
        icon: AdaptiveIcons.renew(context),
        message: l10n.reqNoPackages,
      );
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Expanded(
          child: ListView(
            padding: EdgeInsetsDirectional.symmetric(horizontal: AppDimens.md),
            children: [
              SizedBox(height: AppDimens.sm),
              Semantics(
                header: true,
                child: Text(
                  l10n.reqRenewPickTitle,
                  style: AppTextStyles.title.copyWith(
                    color: palette.textPrimary,
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ),
              SizedBox(height: AppDimens.xs),
              Text(
                l10n.reqRenewPickBody,
                style: AppTextStyles.body.copyWith(
                  color: palette.textSecondary,
                  height: 1.6,
                ),
              ),
              SizedBox(height: AppDimens.md),
              AppCard(
                child: Column(
                  children: [
                    for (final package in options.packages)
                      AppChoiceRow(
                        key: Key('renew_package_${package.id}'),
                        label: isolateName(package.name),
                        detail: [
                          formatEgp(l10n, package.priceEgp),
                          packageDetail(l10n, package),
                        ].where((t) => t.isNotEmpty).join(' · '),
                        selected: selected?.id == package.id,
                        onTap: () => onPick(package),
                      ),
                  ],
                ),
              ),
              SizedBox(height: AppDimens.md),
            ],
          ),
        ),
        RequestDock(
          child: AppPrimaryButton(
            key: const Key('renew_continue'),
            label: l10n.reqContinue,
            onPressed: selected == null ? null : onContinue,
          ),
        ),
      ],
    );
  }
}

class _Pay extends StatelessWidget {
  const new({
    required this.options,
    required this.state,
    required this.payer,
    required this.reference,
    required this.payerError,
    required this.referenceError,
    required this.canSend,
    required this.onMethod,
    required this.onPaid,
    required this.onCopy,
    required this.onOpenLink,
    required this.onPayerChanged,
    required this.onReferenceChanged,
    required this.onSend,
  });

  final PayOptions options;
  final RenewState state;
  final TextEditingController payer;
  final TextEditingController reference;
  final String? payerError;
  final String? referenceError;
  final bool canSend;
  final ValueChanged<PayMethod> onMethod;
  final ValueChanged<bool> onPaid;
  final ValueChanged<String> onCopy;
  final ValueChanged<Uri> onOpenLink;
  final ValueChanged<String> onPayerChanged;
  final ValueChanged<String> onReferenceChanged;
  final VoidCallback onSend;

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final palette = context.palette;
    final package = state.package!;
    final failure = state.failure;
    final link = options.instapayLink;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Expanded(
          child: ListView(
            padding: EdgeInsetsDirectional.symmetric(horizontal: AppDimens.md),
            children: [
              SizedBox(height: AppDimens.sm),
              Semantics(
                header: true,
                child: Text(
                  l10n.reqPayTitle(formatEgp(l10n, package.priceEgp)),
                  key: const Key('renew_pay_title'),
                  style: AppTextStyles.title.copyWith(
                    color: palette.textPrimary,
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ),
              Text(
                package.name,
                textDirection: ownDirection(package.name),
                style: AppTextStyles.caption.copyWith(
                  color: palette.textSecondary,
                ),
              ),
              SizedBox(height: AppDimens.xs),
              Text(
                l10n.reqPayBody,
                style: AppTextStyles.body.copyWith(
                  color: palette.textSecondary,
                  height: 1.6,
                ),
              ),
              SizedBox(height: AppDimens.md),
              AppCard(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  spacing: AppDimens.sm,
                  children: [
                    if (options.instapay != null)
                      _PayRow(
                        rowKey: 'instapay',
                        label: l10n.reqPayInstapay,
                        value: options.instapay!,
                        onCopy: onCopy,
                      ),
                    if (link != null)
                      AppSecondaryButton(
                        key: const Key('renew_open_link'),
                        icon: AdaptiveIcons.openLink(context),
                        label: l10n.reqOpenInstapay,
                        onPressed: () => onOpenLink(link),
                      ),
                    if (options.wallet != null)
                      _PayRow(
                        rowKey: 'wallet',
                        label: l10n.reqPayWallet,
                        value: options.wallet!,
                        onCopy: onCopy,
                      ),
                    if (options.note != null) ...[
                      Text(
                        l10n.reqPayNoteLabel,
                        style: AppTextStyles.caption.copyWith(
                          color: palette.textSecondary,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                      // The owner's own words: plain text, no link detection.
                      Text(
                        options.note!,
                        key: const Key('renew_note'),
                        textDirection: ownDirection(options.note!),
                        style: AppTextStyles.body.copyWith(
                          color: palette.textPrimary,
                        ),
                      ),
                    ],
                  ],
                ),
              ),
              if (options.methods.length > 1) ...[
                SizedBox(height: AppDimens.md),
                AppSectionLabel(l10n.reqPayWith),
                Wrap(
                  spacing: AppDimens.sm,
                  runSpacing: AppDimens.sm,
                  children: [
                    for (final method in options.methods)
                      AppChoiceChip(
                        key: Key('renew_method_${method.name}'),
                        label: method == PayMethod.instapay
                            ? l10n.reqPayInstapay
                            : l10n.reqPayWallet,
                        selected: state.method == method,
                        onTap: () => onMethod(method),
                      ),
                  ],
                ),
              ],
              SizedBox(height: AppDimens.sm2),
              AppCheckRow(
                key: const Key('renew_paid'),
                label: l10n.reqPaidCheck,
                detail: l10n.reqPaidHint,
                value: state.paid,
                onChanged: state.busy ? null : onPaid,
              ),
              if (state.paid) ...[
                SizedBox(height: AppDimens.sm),
                AppTextField(
                  key: const Key('renew_payer'),
                  label: l10n.reqPayerLabel,
                  controller: payer,
                  helper: l10n.reqPayerHelper,
                  error: payerError,
                  maxLength: RequestText.payerMax,
                  onChanged: onPayerChanged,
                ),
                SizedBox(height: AppDimens.sm),
                AppTextField(
                  key: const Key('renew_reference'),
                  label: l10n.reqReferenceLabel,
                  controller: reference,
                  helper: l10n.reqReferenceHelper,
                  error: referenceError,
                  maxLength: RequestText.referenceMax,
                  // A reference is Latin text and digits.
                  textDirection: TextDirection.ltr,
                  keyboardType: TextInputType.visiblePassword,
                  textInputAction: TextInputAction.done,
                  onChanged: onReferenceChanged,
                  onSubmitted: (_) => onSend(),
                ),
                Text(
                  l10n.reqPrivacyNote,
                  style: AppTextStyles.caption.copyWith(
                    color: palette.textSecondary,
                    height: 1.5,
                  ),
                ),
              ],
              SizedBox(height: AppDimens.md),
            ],
          ),
        ),
        RequestDock(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            spacing: AppDimens.sm,
            children: [
              if (failure != null) RequestFailureBanner(failure: failure),
              AppPrimaryButton(
                key: const Key('renew_send'),
                label: state.busy ? l10n.reqSending : l10n.reqSend,
                onPressed: canSend ? onSend : null,
              ),
            ],
          ),
        ),
      ],
    );
  }
}

/// A label, the value in the direction of its own characters, and a copy
/// button.
class _PayRow extends StatelessWidget {
  const new({
    required this.rowKey,
    required this.label,
    required this.value,
    required this.onCopy,
  });

  final String rowKey;
  final String label;
  final String value;
  final ValueChanged<String> onCopy;

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final palette = context.palette;
    return Row(
      spacing: AppDimens.sm,
      children: [
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                label,
                style: AppTextStyles.caption.copyWith(
                  color: palette.textSecondary,
                  fontWeight: FontWeight.w700,
                ),
              ),
              Directionality(
                textDirection: TextDirection.ltr,
                child: Align(
                  // The value reads left to right, and sits at the start edge
                  // of the screen's own direction.
                  alignment: Directionality.of(context) == TextDirection.rtl
                      ? Alignment.centerRight
                      : Alignment.centerLeft,
                  child: Text(
                    value,
                    key: Key('renew_pay_$rowKey'),
                    style: AppTextStyles.body.copyWith(
                      color: palette.textPrimary,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ),
              ),
            ],
          ),
        ),
        AppIconButton(
          key: Key('renew_copy_$rowKey'),
          icon: AdaptiveIcons.copy(context),
          tooltip: l10n.reqCopy,
          plain: true,
          onPressed: () => onCopy(value),
        ),
      ],
    );
  }
}
