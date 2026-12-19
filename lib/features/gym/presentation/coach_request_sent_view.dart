import 'package:flutter/material.dart';
import 'package:gym_tracker/core/adaptive/adaptive.dart';
import 'package:gym_tracker/core/network/app_failure.dart';
import 'package:gym_tracker/core/theme/app_dimens.dart';
import 'package:gym_tracker/core/theme/app_palette.dart';
import 'package:gym_tracker/core/theme/app_text_styles.dart';
import 'package:gym_tracker/core/ui/app_ui.dart';
import 'package:gym_tracker/core/widgets/state_views.dart';
import 'package:gym_tracker/features/gym/domain/entities/coach_request_name.dart';
import 'package:gym_tracker/features/gym/domain/entities/coaching.dart';
import 'package:gym_tracker/l10n/l10n.dart';

/// "Request sent to coach {name}": the coach's logo and name, what happens
/// next, a field for the name the coach will see, and Done. Pure UI.
///
/// [failure] is the last "Save name" that did not work (offline, server): it
/// shows under the field and tapping Save again retries. [saved] says the
/// name was saved; editing it again clears that.
class CoachRequestSentView extends StatefulWidget {
  const new({
    required this.request,
    required this.onSaveName,
    required this.onDone,
    this.initialName = '',
    this.saving = false,
    this.saved = false,
    this.failure,
    this.logo,
    this.color,
    this.onEdited,
    super.key,
  });

  final CoachRequest request;

  /// The name the app already knows for the person (may be empty).
  final String initialName;

  /// The cleaned name to save.
  final ValueChanged<String> onSaveName;
  final VoidCallback onDone;
  final bool saving;
  final bool saved;
  final AppFailure? failure;
  final ImageProvider? logo;

  /// The coach's own colour for the letters, if they chose one.
  final Color? color;

  /// The person changed the name (a "Saved" or an error no longer applies).
  final VoidCallback? onEdited;

  @override
  State<CoachRequestSentView> createState() => _CoachRequestSentViewState();
}

class _CoachRequestSentViewState extends State<CoachRequestSentView> {
  late final TextEditingController _controller;
  var _touched = false;

  @override
  void initState() {
    super.initState();
    _controller = TextEditingController(text: widget.initialName);
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  String? get _clean => CoachRequestName.tryClean(_controller.text);

  void _save() {
    setState(() => _touched = true);
    final name = _clean;
    if (name != null && !widget.saving) widget.onSaveName(name);
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final palette = context.palette;
    final failure = widget.failure;
    return AppScaffold(
      leading: const SizedBox.shrink(),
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
                SizedBox(height: AppDimens.lg),
                Center(
                  child: AppLogoTile(
                    initials: widget.request.initials,
                    size: 96,
                    image: widget.logo,
                    brandColor: widget.color,
                  ),
                ),
                SizedBox(height: AppDimens.sm2),
                Semantics(
                  header: true,
                  liveRegion: true,
                  child: Text(
                    l10n.coachRequestSentTitle(widget.request.coachName),
                    key: const Key('coach_sent_title'),
                    textAlign: TextAlign.center,
                    style: AppTextStyles.headline.copyWith(
                      color: palette.textPrimary,
                      fontWeight: FontWeight.w800,
                    ),
                  ),
                ),
                SizedBox(height: AppDimens.sm),
                Text(
                  l10n.coachRequestSentBody,
                  textAlign: TextAlign.center,
                  style: AppTextStyles.body.copyWith(
                    color: palette.textSecondary,
                    height: 1.6,
                  ),
                ),
                SizedBox(height: AppDimens.md),
                AppCard(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      AppTextField(
                        key: const Key('coach_name_field'),
                        label: l10n.coachNameLabel,
                        controller: _controller,
                        maxLength: CoachRequestName.maxLength,
                        textInputAction: TextInputAction.done,
                        error: _touched && _clean == null
                            ? l10n.coachNameInvalid
                            : null,
                        onChanged: (_) {
                          setState(() {});
                          widget.onEdited?.call();
                        },
                        onSubmitted: (_) => _save(),
                      ),
                      if (failure != null) ...[
                        SizedBox(height: AppDimens.sm),
                        Semantics(
                          liveRegion: true,
                          child: Text(
                            failure.message(l10n),
                            key: const Key('coach_name_failure'),
                            style: AppTextStyles.body.copyWith(
                              color: palette.error,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                        ),
                      ],
                      if (widget.saved && failure == null) ...[
                        SizedBox(height: AppDimens.sm),
                        Semantics(
                          liveRegion: true,
                          child: AppBanner(
                            key: const Key('coach_name_saved'),
                            icon: AdaptiveIcons.check(context),
                            text: l10n.coachNameSaved,
                          ),
                        ),
                      ],
                      SizedBox(height: AppDimens.sm),
                      AppSecondaryButton(
                        key: const Key('coach_name_save'),
                        label: widget.saving
                            ? l10n.coachNameSaving
                            : failure != null
                            ? l10n.retry
                            : l10n.coachNameSave,
                        onPressed: widget.saving ? null : _save,
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
          SafeArea(
            top: false,
            child: Padding(
              padding: EdgeInsetsDirectional.fromSTEB(
                AppDimens.md,
                AppDimens.sm,
                AppDimens.md,
                AppDimens.md,
              ),
              child: AppPrimaryButton(
                key: const Key('coach_sent_done'),
                label: l10n.commonDone,
                onPressed: widget.onDone,
              ),
            ),
          ),
        ],
      ),
    );
  }
}
