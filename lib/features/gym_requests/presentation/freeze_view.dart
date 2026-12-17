import 'package:flutter/material.dart';
import 'package:gym_tracker/core/theme/app_dimens.dart';
import 'package:gym_tracker/core/theme/app_palette.dart';
import 'package:gym_tracker/core/theme/app_text_styles.dart';
import 'package:gym_tracker/core/ui/app_ui.dart';
import 'package:gym_tracker/features/gym_requests/domain/entities/request_input.dart';
import 'package:gym_tracker/features/gym_requests/presentation/freeze_controller.dart';
import 'package:gym_tracker/features/gym_requests/presentation/request_widgets.dart';
import 'package:gym_tracker/l10n/l10n.dart';

/// "Ask to freeze": an optional reason and the note that the freeze starts
/// when the gym applies it. Pure UI: nothing is sent until the member taps
/// Send ([onSubmit]).
class FreezeView extends StatefulWidget {
  const new({
    required this.state,
    required this.onSubmit,
    required this.onEdited,
    required this.onDone,
    required this.onSeeRequests,
    super.key,
  });

  final FreezeState state;
  final ValueChanged<String> onSubmit;

  /// The member changed the reason (a refusal no longer applies).
  final VoidCallback onEdited;
  final VoidCallback onDone;
  final VoidCallback onSeeRequests;

  @override
  State<FreezeView> createState() => _FreezeViewState();
}

class _FreezeViewState extends State<FreezeView> {
  final _reason = TextEditingController();

  @override
  void dispose() {
    _reason.dispose();
    super.dispose();
  }

  bool get _valid => RequestText.reason(_reason.text).problem == null;

  void _send() {
    if (_valid && !widget.state.busy) widget.onSubmit(_reason.text);
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final palette = context.palette;
    final state = widget.state;
    if (state.done) {
      return AppScaffold(
        title: l10n.reqFreezeTitle,
        padBottom: false,
        body: RequestDone(
          body: l10n.reqDoneFreezeBody,
          onDone: widget.onDone,
          onSeeRequests: widget.onSeeRequests,
        ),
      );
    }
    final failure = state.failure;
    return AppScaffold(
      title: l10n.reqFreezeTitle,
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
                  l10n.reqFreezeBody,
                  key: const Key('freeze_body'),
                  style: AppTextStyles.body.copyWith(
                    color: palette.textSecondary,
                    height: 1.6,
                  ),
                ),
                SizedBox(height: AppDimens.md),
                AppTextField(
                  key: const Key('freeze_reason'),
                  label: l10n.reqReasonLabel,
                  controller: _reason,
                  helper: l10n.reqReasonHelper,
                  error: _valid ? null : l10n.reqErrReasonLong,
                  maxLength: RequestText.reasonMax,
                  textInputAction: TextInputAction.done,
                  onChanged: (_) {
                    widget.onEdited();
                    setState(() {});
                  },
                  onSubmitted: (_) => _send(),
                ),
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
                  key: const Key('freeze_send'),
                  label: state.busy ? l10n.reqSending : l10n.reqFreezeSend,
                  onPressed: _valid && !state.busy ? _send : null,
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}
