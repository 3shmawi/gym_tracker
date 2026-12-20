import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:gym_tracker/core/adaptive/adaptive.dart';
import 'package:gym_tracker/core/network/app_failure.dart';
import 'package:gym_tracker/core/theme/app_dimens.dart';
import 'package:gym_tracker/core/theme/app_palette.dart';
import 'package:gym_tracker/core/theme/app_text_styles.dart';
import 'package:gym_tracker/core/ui/app_ui.dart';
import 'package:gym_tracker/core/widgets/state_views.dart';
import 'package:gym_tracker/features/gym/domain/entities/account_session.dart';
import 'package:gym_tracker/features/gym/domain/entities/checkin.dart';
import 'package:gym_tracker/features/gym/domain/entities/coach_fee.dart';
import 'package:gym_tracker/features/gym/domain/entities/coaching.dart';
import 'package:gym_tracker/features/gym/domain/entities/membership.dart';
import 'package:gym_tracker/features/gym/domain/usecases/refresh_memberships.dart';
import 'package:gym_tracker/features/gym/presentation/widgets/coach_profile_cards.dart';
import 'package:gym_tracker/features/gym/presentation/widgets/gym_labels.dart';
import 'package:gym_tracker/features/gym/presentation/widgets/workspace_tile.dart';
import 'package:gym_tracker/l10n/l10n.dart';

/// "My account" (design board 4, third phone): who is signed in, the gyms,
/// how to switch, and the two separate exits — sign out and delete account.
/// Pure UI.
///
/// [state] is the phone's copy of the gyms, so the screen opens offline; an
/// error carries an `AppFailure` for `ErrorView`.
class ProfileView extends StatelessWidget {
  const new({
    required this.session,
    required this.state,
    required this.onSwitch,
    required this.onSignOut,
    required this.onDelete,
    required this.onRetry,
    this.onAddEmail,
    this.onSoloImport,
    this.soloImported = false,
    this.onGymCard,
    this.gymCardLinked = false,
    this.onGymNews,
    this.onHome,
    this.bodyShare,
    this.gymNewsUnread = false,
    this.logos = const {},
    this.colors = const {},
    this.coachRequests,
    this.onCancelCoachRequest,
    this.onRetryCoachRequests,
    this.coach,
    this.coaching = const AsyncLoading(),
    this.onCoachSharing,
    this.onLeaveCoach,
    this.onRetryCoaching,
    this.checkin,
    this.onCheckin,
    this.messagesUnread,
    this.onMessages,
    this.coachFee,
    this.now,
    this.onRefresh,
    super.key,
  });

  /// Pull to refresh (null: not pullable).
  final Future<void> Function()? onRefresh;

  /// "My coaches" (the `online_coaching` flag): the person's requests to
  /// coaches. Null hides the section.
  final AsyncValue<List<CoachJoinRequest>>? coachRequests;
  final ValueChanged<CoachJoinRequest>? onCancelCoachRequest;
  final VoidCallback? onRetryCoachRequests;

  /// The coach card: set while the active workspace is a coach's space (and
  /// the flag is on). [coaching] is what the server says about it.
  final Membership? coach;
  final AsyncValue<CoachingInfo> coaching;
  final ValueChanged<bool>? onCoachSharing;
  final VoidCallback? onLeaveCoach;
  final VoidCallback? onRetryCoaching;

  /// The coach card's "Weekly check-in" row; null hides it.
  final AsyncValue<CheckinState>? checkin;
  final VoidCallback? onCheckin;

  /// The coach card's "Messages" row: how many of the coach's messages are
  /// unread. Null [onMessages] hides the row.
  final AsyncValue<int>? messagesUnread;
  final VoidCallback? onMessages;

  /// The date the coach recorded as paid until, for the one line under the
  /// check-in row; null (or no value) hides it.
  final AsyncValue<CoachFeeStatus?>? coachFee;
  final DateTime? now;

  /// Each gym's own colour for its letters, by gym id.
  final Map<String, Color> colors;

  /// Each gym's logo on the phone, by gym id (a gym not in it shows its
  /// letters).
  final Map<String, ImageProvider> logos;

  /// The "share body measurements" cards (`body_progress` flag on); null
  /// hides them.
  final Widget? bodyShare;

  final AccountSession session;
  final AsyncValue<GymSnapshot> state;

  /// "Add my solo history to my account": shown only when there is solo data
  /// to copy (null hides it); [soloImported] swaps it for a quiet line.
  final VoidCallback? onSoloImport;
  final bool soloImported;

  /// "Link my gym card" / "My gym card" (the `gym_card` flag, and only for a
  /// trainee): null hides the row. [gymCardLinked] says which words.
  final VoidCallback? onGymCard;
  final bool gymCardLinked;

  /// "Gym news" (any active trainee): null hides the row. [gymNewsUnread]
  /// shows the dot.
  final VoidCallback? onGymNews;

  /// Set when My account is the first page (opened from a notification or
  /// the gym card): the bar shows a back button to the home screen.
  final VoidCallback? onHome;
  final bool gymNewsUnread;
  final VoidCallback onSwitch;
  final VoidCallback onSignOut;
  final VoidCallback onDelete;
  final VoidCallback onRetry;

  /// Starts making an anonymous account permanent. Null hides the card.
  final Future<AppFailure?> Function(String email)? onAddEmail;

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final home = onHome;
    final scaffold = AppScaffold(
      title: l10n.profileTitle,
      leading: home == null
          ? null
          : AppIconButton(
              key: const Key('profile_home'),
              icon: AdaptiveIcons.back(context),
              tooltip: MaterialLocalizations.of(context).backButtonTooltip,
              onPressed: home,
            ),
      padBottom: false,
      body: switch (state) {
        AsyncLoading() => const LoadingView(),
        AsyncError(:final error) => ErrorView(
          failure: AppFailure.from(error),
          onRetry: onRetry,
        ),
        AsyncData(:final value) => _Content(
          session: session,
          snapshot: value,
          onSwitch: onSwitch,
          onSignOut: onSignOut,
          onDelete: onDelete,
          onAddEmail: onAddEmail,
          onSoloImport: onSoloImport,
          soloImported: soloImported,
          onGymCard: onGymCard,
          gymCardLinked: gymCardLinked,
          onGymNews: onGymNews,
          gymNewsUnread: gymNewsUnread,
          logos: logos,
          colors: colors,
          bodyShare: bodyShare,
          coachRequests: coachRequests,
          onCancelCoachRequest: onCancelCoachRequest,
          onRetryCoachRequests: onRetryCoachRequests,
          coach: coach,
          coaching: coaching,
          onCoachSharing: onCoachSharing,
          onLeaveCoach: onLeaveCoach,
          onRetryCoaching: onRetryCoaching,
          checkin: checkin,
          onCheckin: onCheckin,
          messagesUnread: messagesUnread,
          onMessages: onMessages,
          coachFee: coachFee,
          now: now,
          onRefresh: onRefresh,
        ),
      },
    );
    if (home == null) return scaffold;
    // The system back (Android) also goes home instead of leaving the app.
    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) home();
      },
      child: scaffold,
    );
  }
}

class _Content extends StatelessWidget {
  const new({
    required this.session,
    required this.snapshot,
    required this.onSwitch,
    required this.onSignOut,
    required this.onDelete,
    required this.onAddEmail,
    required this.onSoloImport,
    required this.soloImported,
    required this.onGymCard,
    required this.gymCardLinked,
    required this.onGymNews,
    required this.gymNewsUnread,
    required this.logos,
    required this.colors,
    required this.bodyShare,
    required this.coachRequests,
    required this.onCancelCoachRequest,
    required this.onRetryCoachRequests,
    required this.coach,
    required this.coaching,
    required this.onCoachSharing,
    required this.onLeaveCoach,
    required this.onRetryCoaching,
    required this.checkin,
    required this.onCheckin,
    required this.messagesUnread,
    required this.onMessages,
    required this.coachFee,
    required this.now,
    required this.onRefresh,
  });

  final AsyncValue<List<CoachJoinRequest>>? coachRequests;
  final ValueChanged<CoachJoinRequest>? onCancelCoachRequest;
  final VoidCallback? onRetryCoachRequests;
  final Membership? coach;
  final AsyncValue<CoachingInfo> coaching;
  final ValueChanged<bool>? onCoachSharing;
  final VoidCallback? onLeaveCoach;
  final VoidCallback? onRetryCoaching;
  final AsyncValue<CheckinState>? checkin;
  final VoidCallback? onCheckin;
  final AsyncValue<int>? messagesUnread;
  final VoidCallback? onMessages;
  final AsyncValue<CoachFeeStatus?>? coachFee;
  final DateTime? now;
  final Future<void> Function()? onRefresh;
  final Widget? bodyShare;
  final Map<String, Color> colors;

  final AccountSession session;
  final Map<String, ImageProvider> logos;
  final GymSnapshot snapshot;
  final VoidCallback? onSoloImport;
  final bool soloImported;
  final VoidCallback? onGymCard;
  final bool gymCardLinked;
  final VoidCallback? onGymNews;
  final bool gymNewsUnread;
  final VoidCallback onSwitch;
  final VoidCallback onSignOut;
  final VoidCallback onDelete;
  final Future<AppFailure?> Function(String email)? onAddEmail;

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final palette = context.palette;
    final active = activeMemberships(snapshot.memberships);
    final name = active
        .map((m) => m.displayName)
        .whereType<String>()
        .where((n) => n.trim().isNotEmpty)
        .firstOrNull;
    final summary = active.isEmpty
        ? l10n.profileNoGym
        : l10n.profileMemberOf(
            active.map((m) => workspaceTitle(l10n, m.gym)).join('، '),
          );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Expanded(
          child: AppRefreshable(
            onRefresh: onRefresh,
            child: ListView(
              physics: onRefresh == null ? null : AppRefreshable.physics,
              padding: EdgeInsetsDirectional.symmetric(
                horizontal: AppDimens.md,
              ),
              children: [
                // The person in the middle: a big avatar, the name under it,
                // then the gyms in small text.
                Padding(
                  key: const Key('profile_header'),
                  padding: EdgeInsetsDirectional.only(
                    top: AppDimens.sm,
                    bottom: AppDimens.md,
                  ),
                  child: Column(
                    children: [
                      _Avatar(name: name ?? session.email),
                      SizedBox(height: AppDimens.sm2),
                      if (name != null)
                        Text(
                          name,
                          textAlign: TextAlign.center,
                          style: AppTextStyles.title.copyWith(
                            color: palette.textPrimary,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                      SizedBox(height: AppDimens.xs),
                      Text(
                        summary,
                        textAlign: TextAlign.center,
                        style: AppTextStyles.caption.copyWith(
                          color: palette.textSecondary,
                        ),
                      ),
                    ],
                  ),
                ),
                AppCard(
                  child: Column(
                    children: [
                      for (final (i, m) in active.indexed)
                        AppListRow(
                          key: Key('profile_gym_${m.id}'),
                          leading: WorkspaceTile(
                            gym: m.gym,
                            colorIndex: i,
                            image: logos[m.gym.id],
                            brandColor: colors[m.gym.id],
                          ),
                          title: workspaceTitle(l10n, m.gym),
                          detail: roleLabel(l10n, m.role),
                          trailing: const _Chevron(),
                          onTap: onSwitch,
                        ),
                      AppListRow(
                        key: const Key('profile_switch'),
                        leading: const AppLogoTile.icon(Icons.swap_horiz),
                        title: l10n.profileSwitch,
                        divider: false,
                        trailing: const _Chevron(),
                        onTap: onSwitch,
                      ),
                    ],
                  ),
                ),
                SizedBox(height: AppDimens.sm2),
                ?bodyShare,
                if (coachRequests != null)
                  MyCoachesCard(
                    requests: coachRequests!,
                    onCancel: onCancelCoachRequest ?? (_) {},
                    onRetry: onRetryCoachRequests ?? () {},
                  ),
                if (coach != null)
                  CoachCard(
                    coach: coach!,
                    coaching: coaching,
                    logo: logos[coach!.gym.id],
                    color: colors[coach!.gym.id],
                    onSharing: onCoachSharing,
                    onLeave: onLeaveCoach ?? () {},
                    onRetry: onRetryCoaching ?? () {},
                    checkin: checkin,
                    onCheckin: onCheckin,
                    messagesUnread: messagesUnread,
                    onMessages: onMessages,
                    coachFee: coachFee,
                    now: now,
                  ),
                if (onGymCard != null) ...[
                  AppCard(
                    child: AppListRow(
                      key: const Key('profile_gym_card'),
                      leading: AppLogoTile.icon(AdaptiveIcons.gymCard(context)),
                      title: gymCardLinked
                          ? l10n.cardProfileOpen
                          : l10n.cardProfileLink,
                      divider: false,
                      trailing: const _Chevron(),
                      onTap: onGymCard,
                    ),
                  ),
                  SizedBox(height: AppDimens.sm2),
                ],
                if (onGymNews != null) ...[
                  AppCard(
                    child: AppListRow(
                      key: const Key('profile_gym_news'),
                      leading: AppLogoTile.icon(
                        AdaptiveIcons.megaphone(context),
                      ),
                      title: l10n.newsProfileRow,
                      divider: false,
                      trailing: Row(
                        mainAxisSize: MainAxisSize.min,
                        spacing: AppDimens.sm,
                        children: [
                          if (gymNewsUnread)
                            Semantics(
                              label: l10n.newsProfileUnread,
                              child: Container(
                                key: const Key('profile_gym_news_dot'),
                                width: AppDimens.sm,
                                height: AppDimens.sm,
                                decoration: BoxDecoration(
                                  color: palette.brand,
                                  shape: BoxShape.circle,
                                ),
                              ),
                            ),
                          const _Chevron(),
                        ],
                      ),
                      onTap: onGymNews,
                    ),
                  ),
                  SizedBox(height: AppDimens.sm2),
                ],
                if (onSoloImport != null || soloImported) ...[
                  AppCard(
                    child: soloImported
                        ? AppListRow(
                            key: const Key('profile_solo_done'),
                            leading: const AppLogoTile.icon(Icons.check),
                            title: l10n.soloProfileDone,
                            divider: false,
                          )
                        : AppListRow(
                            key: const Key('profile_solo_import'),
                            leading: const AppLogoTile.icon(
                              Icons.cloud_upload_outlined,
                            ),
                            title: l10n.soloProfileRow,
                            divider: false,
                            trailing: const _Chevron(),
                            onTap: onSoloImport,
                          ),
                  ),
                  SizedBox(height: AppDimens.sm2),
                ],
                if (onAddEmail != null && session.isAnonymous) ...[
                  _SecureCard(onAddEmail: onAddEmail!),
                  SizedBox(height: AppDimens.sm2),
                ],
                Padding(
                  padding: EdgeInsetsDirectional.symmetric(
                    horizontal: AppDimens.xs + 2,
                  ),
                  child: Text(
                    session.email == null
                        ? l10n.profileNoEmail
                        : l10n.profileSignedInAs(session.email!),
                    style: AppTextStyles.caption.copyWith(
                      color: palette.textSecondary,
                      height: 1.6,
                    ),
                  ),
                ),
              ],
            ),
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
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              spacing: AppDimens.sm2 - 2,
              children: [
                AppSecondaryButton(
                  key: const Key('profile_sign_out'),
                  icon: Icons.logout,
                  label: l10n.profileSignOut,
                  onPressed: onSignOut,
                ),
                AppDangerButton(
                  key: const Key('profile_delete'),
                  style: AppDangerStyle.outlined,
                  icon: Icons.delete_outline,
                  label: l10n.profileDelete,
                  onPressed: onDelete,
                ),
              ],
            ),
          ),
        ),
      ],
    );
  }
}

class _Chevron extends StatelessWidget {
  const new();

  @override
  Widget build(BuildContext context) => ExcludeSemantics(
    child: Icon(
      Icons.chevron_right,
      color: context.palette.textSecondary,
      textDirection: Directionality.of(context),
    ),
  );
}

/// The 64-px circle with the first letter of the name (design `.av`).
class _Avatar extends StatelessWidget {
  const new({required this.name});

  final String? name;

  @override
  Widget build(BuildContext context) {
    final side = AppDimens.scaled(96);
    final palette = context.palette;
    final letter = name == null || name!.trim().isEmpty
        ? null
        : String.fromCharCodes(name!.trim().runes.take(1)).toUpperCase();
    return ExcludeSemantics(
      child: SizedBox.square(
        dimension: side,
        child: DecoratedBox(
          decoration: BoxDecoration(
            shape: BoxShape.circle,
            gradient: LinearGradient(
              begin: AlignmentDirectional.topStart,
              end: AlignmentDirectional.bottomEnd,
              colors: [palette.brand, palette.brandDeep],
            ),
          ),
          child: Center(
            child: letter == null
                ? Icon(Icons.person, size: side * 0.5, color: palette.onBrand)
                : Text(
                    letter,
                    style: AppTextStyles.headline.copyWith(
                      color: palette.onBrand,
                      fontWeight: FontWeight.w800,
                      fontSize: side * 0.34,
                    ),
                  ),
          ),
        ),
      ),
    );
  }
}

/// "Secure your account": add an email to an anonymous account.
class _SecureCard extends StatelessWidget {
  const new({required this.onAddEmail});

  final Future<AppFailure?> Function(String email) onAddEmail;

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final palette = context.palette;
    return AppCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: AppDimens.sm,
        children: [
          Semantics(
            header: true,
            child: Text(
              l10n.profileSecureTitle,
              style: AppTextStyles.body.copyWith(
                color: palette.textPrimary,
                fontWeight: FontWeight.w700,
              ),
            ),
          ),
          Text(
            l10n.profileSecureBody,
            style: AppTextStyles.caption.copyWith(
              color: palette.textSecondary,
              height: 1.6,
            ),
          ),
          AppSecondaryButton(
            key: const Key('profile_add_email'),
            icon: Icons.mail_outline,
            label: l10n.profileAddEmail,
            onPressed: () => showAppSheet<void>(
              context: context,
              builder: (_) => AddEmailSheet(onAddEmail: onAddEmail),
            ),
          ),
        ],
      ),
    );
  }
}

/// Asks for an email and sends the confirmation link. Only the shape of the
/// address is checked here; the server decides the rest.
class AddEmailSheet extends StatefulWidget {
  const new({required this.onAddEmail, super.key});

  final Future<AppFailure?> Function(String email) onAddEmail;

  @override
  State<AddEmailSheet> createState() => _AddEmailSheetState();
}

class _AddEmailSheetState extends State<AddEmailSheet> {
  final _controller = TextEditingController();
  bool _busy = false;
  bool _touched = false;
  String? _sentTo;
  AppFailure? _failure;

  static const maxLength = 254;
  // The HTML living standard's address shape, ASCII only: letters, digits and
  // the few punctuation marks a local part may have, then dotted labels.
  static final _shape = RegExp(
    r'''^[a-zA-Z0-9.!#$%&'*+/=?^_`{|}~-]+@'''
    '[a-zA-Z0-9](?:[a-zA-Z0-9-]{0,61}[a-zA-Z0-9])?'
    r'(?:\.[a-zA-Z0-9](?:[a-zA-Z0-9-]{0,61}[a-zA-Z0-9])?)+$',
  );

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  String get _email => _controller.text.trim();
  bool get _valid => _email.length <= maxLength && _shape.hasMatch(_email);

  Future<void> _send() async {
    setState(() => _touched = true);
    if (!_valid || _busy) return;
    final email = _email;
    setState(() {
      _busy = true;
      _failure = null;
    });
    final failure = await widget.onAddEmail(email);
    if (!mounted) return;
    setState(() {
      _busy = false;
      _failure = failure;
      _sentTo = failure == null ? email : null;
    });
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final palette = context.palette;
    return Padding(
      padding: EdgeInsetsDirectional.fromSTEB(
        AppDimens.md,
        0,
        AppDimens.md,
        AppDimens.md + MediaQuery.viewInsetsOf(context).bottom,
      ),
      child: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          spacing: AppDimens.sm2,
          children: [
            Semantics(
              header: true,
              child: Text(
                l10n.profileSecureTitle,
                style: AppTextStyles.title.copyWith(color: palette.textPrimary),
              ),
            ),
            if (_sentTo != null)
              Semantics(
                liveRegion: true,
                child: AppBanner(
                  key: const Key('add_email_sent'),
                  icon: Icons.mark_email_read_outlined,
                  text: l10n.profileEmailSent(_sentTo!),
                ),
              )
            else ...[
              AppTextField(
                key: const Key('add_email_field'),
                label: l10n.profileEmailLabel,
                controller: _controller,
                textDirection: TextDirection.ltr,
                keyboardType: TextInputType.emailAddress,
                autofillHints: const [AutofillHints.email],
                textInputAction: TextInputAction.send,
                error: _touched && !_valid ? l10n.profileEmailInvalid : null,
                onChanged: (_) => setState(() {}),
                onSubmitted: (_) => _send(),
              ),
              if (_failure != null)
                Semantics(
                  liveRegion: true,
                  child: Text(
                    _failure!.message(l10n),
                    style: AppTextStyles.body.copyWith(color: palette.error),
                  ),
                ),
              AppPrimaryButton(
                key: const Key('add_email_send'),
                label: l10n.profileEmailSend,
                onPressed: _busy ? null : _send,
              ),
            ],
          ],
        ),
      ),
    );
  }
}

/// What the person chose in the sign-out question.
enum SignOutAnswer { stay, signOut, signOutAndRemove }

/// "Sign out?" (design board 4, fourth phone). Returns true to sign out. The
/// safe action (stay) is the green button.
Future<bool> confirmSignOut(BuildContext context) async =>
    await askSignOut(context) == SignOutAnswer.signOut;

/// The sign-out question. With [canRemove] (backup is on and everything is
/// backed up) a third choice erases the training from this phone; the default
/// keeps it; [backupOn] makes the note say where the training stands.
Future<SignOutAnswer> askSignOut(
  BuildContext context, {
  bool canRemove = false,
  bool backupOn = false,
}) async {
  final l10n = context.l10n;
  final palette = context.palette;
  final result = await showDialog<SignOutAnswer>(
    context: context,
    builder: (dialog) => Dialog(
      backgroundColor: palette.surfaceSolid,
      insetPadding: EdgeInsets.all(AppDimens.lg),
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(AppDimens.scaled(30)),
      ),
      child: SingleChildScrollView(
        padding: EdgeInsetsDirectional.fromSTEB(
          AppDimens.scaled(20),
          AppDimens.scaled(22),
          AppDimens.scaled(20),
          AppDimens.md,
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          spacing: AppDimens.sm2,
          children: [
            Semantics(
              header: true,
              child: Text(
                l10n.signOutTitle,
                style: AppTextStyles.title.copyWith(
                  color: palette.textPrimary,
                  fontWeight: FontWeight.w700,
                ),
              ),
            ),
            Text(
              l10n.signOutBody,
              style: AppTextStyles.body.copyWith(
                color: palette.textSecondary,
                fontSize: AppDimens.scaled(14.5),
                height: 1.65,
              ),
            ),
            AppBanner(
              icon: Icons.warning_amber_rounded,
              tone: AppBannerTone.warning,
              text: backupOn && !canRemove
                  ? l10n.signOutNotBackedUp
                  : l10n.signOutSoloNote,
            ),
            AppPrimaryButton(
              key: const Key('sign_out_stay'),
              label: l10n.signOutStay,
              onPressed: () => Navigator.of(dialog).pop(SignOutAnswer.stay),
            ),
            AppDangerButton(
              key: const Key('sign_out_confirm'),
              style: AppDangerStyle.outlined,
              label: l10n.signOutConfirm,
              onPressed: () => Navigator.of(dialog).pop(SignOutAnswer.signOut),
            ),
            if (canRemove)
              AppDangerButton(
                key: const Key('sign_out_remove'),
                style: AppDangerStyle.outlined,
                label: l10n.signOutRemove,
                onPressed: () =>
                    Navigator.of(dialog).pop(SignOutAnswer.signOutAndRemove),
              ),
          ],
        ),
      ),
    ),
  );
  return result ?? SignOutAnswer.stay;
}
