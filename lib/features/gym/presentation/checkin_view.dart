import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:gym_tracker/core/adaptive/adaptive.dart';
import 'package:gym_tracker/core/network/app_failure.dart';
import 'package:gym_tracker/core/theme/app_dimens.dart';
import 'package:gym_tracker/core/theme/app_palette.dart';
import 'package:gym_tracker/core/theme/app_text_styles.dart';
import 'package:gym_tracker/core/ui/app_ui.dart';
import 'package:gym_tracker/core/widgets/state_views.dart';
import 'package:gym_tracker/features/body/domain/entities/body_photo.dart';
import 'package:gym_tracker/features/body/domain/entities/body_units.dart';
import 'package:gym_tracker/features/body/presentation/body_format.dart';
import 'package:gym_tracker/features/body/presentation/widgets/body_photo_tile.dart';
import 'package:gym_tracker/features/gym/domain/entities/checkin.dart';
import 'package:gym_tracker/features/gym/presentation/checkin_format.dart';
import 'package:gym_tracker/features/gym/presentation/checkin_providers.dart';
import 'package:gym_tracker/features/gym/presentation/widgets/checkin_widgets.dart';
import 'package:gym_tracker/features/nutrition/domain/entities/nutrition_week.dart';
import 'package:gym_tracker/l10n/l10n.dart';

/// The weekly check-in: how the week was, a few optional scores, notes, the
/// latest measurement, and the earlier check-ins with the coach's replies.
/// Pure UI: [data] and callbacks.
///
/// Before the window opens and after it closes there is no form, only what
/// to expect; the earlier check-ins show in every case.
class CheckinView extends StatefulWidget {
  const new({
    required this.coachName,
    required this.data,
    required this.now,
    required this.onMood,
    required this.onEnergy,
    required this.onSleep,
    required this.onHunger,
    required this.onAdherence,
    required this.onNotes,
    required this.onShareBody,
    required this.onTogglePhoto,
    required this.loadPhotoBytes,
    required this.onDownloadPhoto,
    required this.onSubmit,
    required this.onRetry,
    required this.onRefresh,
    required this.onStopSharing,
    this.units = BodyUnits.metric,
    this.offline = false,
    this.onAddMeasurement,
    this.nutrition,
    this.onRemoveNutrition,
    super.key,
  });

  final String coachName;
  final AsyncValue<CheckinPageData> data;

  /// The phone's clock: before, inside or after the window.
  final DateTime now;
  final BodyUnits units;

  /// No connection: sending is off, the answers stay in the form.
  final bool offline;

  final ValueChanged<int> onMood;
  final ValueChanged<int?> onEnergy;
  final ValueChanged<int?> onSleep;
  final ValueChanged<int?> onHunger;
  final ValueChanged<int?> onAdherence;
  final ValueChanged<String> onNotes;
  final ValueChanged<bool> onShareBody;

  /// Picks or unpicks a photo of the measurement (by id).
  final ValueChanged<String> onTogglePhoto;

  /// The picture of a photo from this phone (or a downloaded copy).
  final Future<Uint8List?> Function(String id) loadPhotoBytes;

  /// Downloads a photo this phone doesn't have; true when it is there now.
  final Future<bool> Function(String id) onDownloadPhoto;
  final VoidCallback onSubmit;
  final VoidCallback onRetry;
  final Future<void> Function() onRefresh;

  /// Runs after the person confirmed.
  final ValueChanged<Checkin> onStopSharing;

  /// Opens the body screen; null hides the link.
  final VoidCallback? onAddMeasurement;

  /// The week's nutrition counts from this phone, shown until the check-in is
  /// sent; null hides the card.
  final NutritionWeekCounts? nutrition;

  /// Runs after the person confirmed; null (nutrition off) hides the counts
  /// of sent check-ins.
  final ValueChanged<Checkin>? onRemoveNutrition;

  @override
  State<CheckinView> createState() => _CheckinViewState();
}

class _CheckinViewState extends State<CheckinView> {
  TextEditingController? _notes;

  @override
  void dispose() {
    _notes?.dispose();
    super.dispose();
  }

  /// The notes field starts from the form's notes (a sent check-in's) once
  /// the data is there; typing afterwards is the person's.
  TextEditingController _notesFor(CheckinPageData data) =>
      _notes ??= TextEditingController(text: data.form.notes);

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final data = widget.data;
    final value = data.value;
    return AppScaffold(
      title: l10n.checkinCardTitle,
      padBottom: false,
      body: switch (data) {
        AsyncData(:final value) => _content(context, value),
        AsyncError(:final error) when value == null => ErrorView(
          failure: AppFailure.from(error),
          onRetry: widget.onRetry,
        ),
        _ => const LoadingView(),
      },
    );
  }

  Widget _content(BuildContext context, CheckinPageData data) {
    final l10n = context.l10n;
    final phase = data.state.phaseAt(widget.now);
    final open = phase == CheckinPhase.open;
    final form = data.form;
    final sending = data.submit is CheckinSending;
    final draft = form.toDraft();
    final canSend =
        open &&
        draft.mood != null &&
        !form.notesInvalid &&
        !widget.offline &&
        !sending;
    final failure = switch (data.submit) {
      CheckinSendFailed(:final failure) => failure,
      _ => null,
    };
    final children = <Widget>[
      SizedBox(height: AppDimens.sm),
      ..._status(context, data, phase, failure),
      if (open) ..._form(context, data),
      _past(context, data),
    ];
    return AppPinnedActionBody(
      onRefresh: widget.onRefresh,
      action: open
          ? AppPrimaryButton(
              key: const Key('checkin_submit'),
              label: sending
                  ? l10n.checkinSending
                  : failure != null
                  ? l10n.retry
                  : data.state.submitted
                  ? l10n.checkinUpdate
                  : l10n.checkinSend,
              onPressed: canSend ? widget.onSubmit : null,
            )
          : null,
      children: [
        for (final child in children) ...[
          child,
          SizedBox(height: AppDimens.sm2),
        ],
      ],
    );
  }

  List<Widget> _status(
    BuildContext context,
    CheckinPageData data,
    CheckinPhase phase,
    AppFailure? failure,
  ) {
    final l10n = context.l10n;
    final palette = context.palette;
    final state = data.state;
    switch (phase) {
      case CheckinPhase.notYet:
        return [
          _StatusCard(
            key: const Key('checkin_not_yet'),
            icon: AdaptiveIcons.calendar(context),
            title: l10n.checkinNotYetTitle(
              CheckinFormat.weekday(l10n, state.due),
            ),
            body: l10n.checkinNotYetBody,
          ),
        ];
      case CheckinPhase.closed:
        return [
          _StatusCard(
            key: const Key('checkin_closed'),
            icon: AdaptiveIcons.calendar(context),
            title: l10n.checkinClosedTitle,
            body: l10n.checkinClosedBody(
              CheckinFormat.weekday(l10n, state.due),
            ),
          ),
        ];
      case CheckinPhase.open:
        final until = CheckinFormat.weekday(l10n, state.closesOn);
        return [
          if (widget.offline)
            Semantics(
              liveRegion: true,
              child: AppBanner(
                key: const Key('checkin_offline'),
                icon: AdaptiveIcons.offline(context),
                tone: AppBannerTone.warning,
                text: l10n.checkinOffline,
              ),
            ),
          if (failure != null)
            Semantics(
              liveRegion: true,
              child: AppBanner(
                key: const Key('checkin_failure'),
                icon: failure is NetworkFailure || failure is TimeoutFailure
                    ? AdaptiveIcons.offline(context)
                    : AdaptiveIcons.needsDesk(context),
                tone: failure is NetworkFailure || failure is TimeoutFailure
                    ? AppBannerTone.warning
                    : AppBannerTone.error,
                text: failure.message(l10n),
              ),
            )
          else if (state.submitted)
            Semantics(
              liveRegion: true,
              child: AppBanner(
                key: const Key('checkin_sent'),
                icon: AdaptiveIcons.check(context),
                text: l10n.checkinSentNote(until),
              ),
            ),
          Padding(
            padding: EdgeInsetsDirectional.symmetric(horizontal: AppDimens.xs),
            child: Text(
              l10n.checkinWhoSees(widget.coachName),
              key: const Key('checkin_who_sees'),
              style: AppTextStyles.caption.copyWith(
                color: palette.textSecondary,
              ),
            ),
          ),
        ];
    }
  }

  List<Widget> _form(BuildContext context, CheckinPageData data) {
    final l10n = context.l10n;
    final palette = context.palette;
    final form = data.form;
    final entry = data.entry;
    return [
      AppCard(
        key: const Key('checkin_mood_card'),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          spacing: AppDimens.sm2,
          children: [
            Row(
              children: [
                Expanded(
                  child: Semantics(
                    header: true,
                    child: Text(
                      l10n.checkinMoodTitle,
                      style: AppTextStyles.title.copyWith(
                        color: palette.textPrimary,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  ),
                ),
                if (form.mood != null)
                  Text(
                    CheckinFormat.mood(l10n, form.mood!),
                    key: const Key('checkin_mood_word'),
                    style: AppTextStyles.body.copyWith(
                      color: palette.textSecondary,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
              ],
            ),
            CheckinFaces(value: form.mood, onChanged: widget.onMood),
          ],
        ),
      ),
      ..._nutrition(data),
      AppCard(
        key: const Key('checkin_more_card'),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          spacing: AppDimens.md,
          children: [
            Semantics(
              header: true,
              child: Text(
                l10n.checkinMoreTitle,
                style: AppTextStyles.title.copyWith(
                  color: palette.textPrimary,
                  fontWeight: FontWeight.w700,
                ),
              ),
            ),
            CheckinScale(
              keyName: 'energy',
              label: l10n.checkinEnergy,
              hint: l10n.checkinEnergyHint,
              value: form.energy,
              onChanged: widget.onEnergy,
            ),
            CheckinScale(
              keyName: 'sleep',
              label: l10n.checkinSleep,
              hint: l10n.checkinSleepHint,
              value: form.sleep,
              onChanged: widget.onSleep,
            ),
            CheckinScale(
              keyName: 'hunger',
              label: l10n.checkinHunger,
              hint: l10n.checkinHungerHint,
              value: form.hunger,
              onChanged: widget.onHunger,
            ),
            CheckinPlanSlider(
              value: form.adherence,
              onChanged: widget.onAdherence,
            ),
          ],
        ),
      ),
      AppCard(
        key: const Key('checkin_notes_card'),
        child: AppTextField(
          key: const Key('checkin_notes'),
          label: l10n.checkinNotesLabel,
          helper: l10n.checkinNotesHelper,
          controller: _notesFor(data),
          maxLength: CheckinText.maxLength,
          minLines: 3,
          maxLines: 6,
          error: form.notesInvalid ? l10n.checkinNotesInvalid : null,
          onChanged: widget.onNotes,
        ),
      ),
      AppCard(
        key: const Key('checkin_body_card'),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          spacing: AppDimens.xs,
          children: [
            Semantics(
              header: true,
              child: Text(
                l10n.checkinBodyTitle,
                style: AppTextStyles.title.copyWith(
                  color: palette.textPrimary,
                  fontWeight: FontWeight.w700,
                ),
              ),
            ),
            if (entry != null)
              AppSwitchRow(
                key: const Key('checkin_share_body'),
                label: l10n.checkinBodyShare,
                detail: l10n.checkinBodyDetail(
                  CheckinFormat.day(l10n, entry.measuredAt.toLocal()),
                  BodyFormat.rowTitle(l10n, widget.units, entry),
                ),
                value: form.shareBody,
                onChanged: data.submit is CheckinSending
                    ? null
                    : (on) => widget.onShareBody(on),
              ),
            if (entry != null && form.shareBody && data.photos.isNotEmpty)
              _photos(context, data)
            else if (entry == null) ...[
              Text(
                l10n.checkinBodyNone,
                key: const Key('checkin_body_none'),
                style: AppTextStyles.body.copyWith(
                  color: palette.textSecondary,
                ),
              ),
              if (data.bodyWouldBeDropped)
                Text(
                  data.photosWouldBeDropped
                      ? '${l10n.checkinBodyDropped} '
                            '${l10n.checkinBodyDroppedPhotos}'
                      : l10n.checkinBodyDropped,
                  key: const Key('checkin_body_dropped'),
                  style: AppTextStyles.caption.copyWith(
                    color: palette.textSecondary,
                  ),
                ),
              if (widget.onAddMeasurement != null)
                AppSecondaryButton(
                  key: const Key('checkin_add_measurement'),
                  label: l10n.checkinBodyAdd,
                  onPressed: widget.onAddMeasurement,
                ),
            ],
          ],
        ),
      ),
    ];
  }

  /// Before the check-in is sent: the phone's counts. After: what the server
  /// stored, which can be removed; a sent check-in without them shows none.
  List<Widget> _nutrition(CheckinPageData data) {
    final sent = data.sent;
    final counts = data.state.submitted ? sent?.nutrition : widget.nutrition;
    final remove = widget.onRemoveNutrition;
    if (counts == null || (sent != null && remove == null)) return const [];
    return [
      AppCard(
        key: const Key('checkin_nutrition_card'),
        child: CheckinNutritionWeek(
          counts: counts,
          coachName: widget.coachName,
          onRemove: sent == null || remove == null ? null : () => remove(sent),
        ),
      ),
    ];
  }

  /// The photos of the shared measurement, to pick up to 3 for the coach.
  Widget _photos(BuildContext context, CheckinPageData data) {
    final l10n = context.l10n;
    final palette = context.palette;
    final locked = data.submit is CheckinSending;
    return Column(
      key: const Key('checkin_photos'),
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: AppDimens.xs,
      children: [
        Semantics(
          header: true,
          child: Text(
            l10n.checkinPhotosTitle,
            style: AppTextStyles.body.copyWith(
              color: palette.textPrimary,
              fontWeight: FontWeight.w700,
            ),
          ),
        ),
        Text(
          l10n.checkinPhotosHint,
          style: AppTextStyles.caption.copyWith(color: palette.textSecondary),
        ),
        // Three squares across the card, whatever its width.
        LayoutBuilder(
          builder: (context, box) {
            final gap = AppDimens.sm;
            final size = (box.maxWidth - 2 * gap) / CheckinDraft.maxPhotos;
            return Wrap(
              spacing: gap,
              runSpacing: gap,
              children: [
                for (final (i, p) in data.photos.indexed)
                  _PickablePhoto(
                    key: Key('checkin_photo_$i'),
                    photo: p,
                    size: size.floorToDouble(),
                    selected: data.form.photoIds.contains(p.id),
                    dateLabel: CheckinFormat.day(l10n, p.createdAt.toLocal()),
                    loadBytes: widget.loadPhotoBytes,
                    onDownload: widget.onDownloadPhoto,
                    onToggle: locked ? null : () => widget.onTogglePhoto(p.id),
                  ),
              ],
            );
          },
        ),
      ],
    );
  }

  Widget _past(BuildContext context, CheckinPageData data) {
    final l10n = context.l10n;
    final palette = context.palette;
    final past = data.past;
    return Column(
      key: const Key('checkin_past'),
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Semantics(
          container: true,
          child: AppSectionLabel(l10n.checkinPastTitle),
        ),
        SizedBox(height: AppDimens.sm),
        AppCard(
          child: past.isEmpty
              ? Text(
                  l10n.checkinPastEmpty,
                  key: const Key('checkin_past_empty'),
                  style: AppTextStyles.body.copyWith(
                    color: palette.textSecondary,
                  ),
                )
              : Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    for (final (i, c) in past.indexed)
                      PastCheckinTile(
                        key: Key('checkin_past_${c.id}'),
                        checkin: c,
                        coachName: widget.coachName,
                        divider: i < past.length - 1,
                        onStopSharing: widget.onStopSharing,
                        // This week's are on the form while it is open.
                        onRemoveNutrition:
                            data.state.phaseAt(widget.now) ==
                                    CheckinPhase.open &&
                                c.id == data.sent?.id
                            ? null
                            : widget.onRemoveNutrition,
                      ),
                  ],
                ),
        ),
      ],
    );
  }
}

class _StatusCard extends StatelessWidget {
  const new({
    required this.icon,
    required this.title,
    required this.body,
    super.key,
  });

  final IconData icon;
  final String title;
  final String body;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    return AppCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: AppDimens.sm,
        children: [
          Center(child: AppOrb(icon: icon, size: 56)),
          Semantics(
            header: true,
            liveRegion: true,
            child: Text(
              title,
              textAlign: TextAlign.center,
              style: AppTextStyles.title.copyWith(
                color: palette.textPrimary,
                fontWeight: FontWeight.w700,
              ),
            ),
          ),
          Text(
            body,
            textAlign: TextAlign.center,
            style: AppTextStyles.body.copyWith(
              color: palette.textSecondary,
              height: 1.6,
            ),
          ),
        ],
      ),
    );
  }
}

/// A photo of the measurement that can be picked: the tile with a check badge
/// when picked. The whole square is the touch target.
class _PickablePhoto extends StatelessWidget {
  const new({
    required this.photo,
    required this.size,
    required this.selected,
    required this.dateLabel,
    required this.loadBytes,
    required this.onDownload,
    required this.onToggle,
    super.key,
  });

  final BodyPhoto photo;
  final double size;
  final bool selected;
  final String dateLabel;
  final Future<Uint8List?> Function(String id) loadBytes;
  final Future<bool> Function(String id) onDownload;
  final VoidCallback? onToggle;

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final palette = context.palette;
    final pose = BodyFormat.poseName(l10n, photo.pose);
    final side = size < AppDimens.minTouchTarget
        ? AppDimens.minTouchTarget
        : size;
    return Semantics(
      button: true,
      selected: selected,
      enabled: onToggle != null,
      label: selected
          ? l10n.checkinPhotoSelected(pose)
          : l10n.checkinPhotoNotSelected(pose),
      onTap: onToggle,
      excludeSemantics: true,
      child: SizedBox(
        width: side,
        height: side,
        child: Stack(
          fit: StackFit.expand,
          children: [
            BodyPhotoTile(
              photo: photo,
              size: side,
              dateLabel: dateLabel,
              loadBytes: loadBytes,
              onDownload: onDownload,
              onOpen: (_) => onToggle?.call(),
            ),
            IgnorePointer(
              child: DecoratedBox(
                decoration: BoxDecoration(
                  borderRadius: BorderRadius.circular(AppDimens.radiusSm),
                  border: Border.all(
                    color: selected ? palette.brand : palette.fillSubtle,
                    width: selected ? 3 : 1,
                  ),
                ),
              ),
            ),
            if (selected)
              PositionedDirectional(
                top: AppDimens.xs,
                end: AppDimens.xs,
                child: IgnorePointer(
                  child: DecoratedBox(
                    decoration: BoxDecoration(
                      color: palette.brand,
                      shape: BoxShape.circle,
                    ),
                    child: Padding(
                      padding: EdgeInsetsDirectional.all(AppDimens.scaled(2)),
                      child: Icon(
                        AdaptiveIcons.check(context),
                        size: AppDimens.scaled(16),
                        color: palette.onBrand,
                      ),
                    ),
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }
}
