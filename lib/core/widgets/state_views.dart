import 'package:flutter/material.dart';
import 'package:gym_tracker/core/adaptive/adaptive.dart';
import 'package:gym_tracker/core/network/app_failure.dart';
import 'package:gym_tracker/core/theme/app_dimens.dart';
import 'package:gym_tracker/core/theme/app_palette.dart';
import 'package:gym_tracker/core/theme/app_text_styles.dart';
import 'package:gym_tracker/core/ui/app_ui.dart';
import 'package:gym_tracker/l10n/l10n.dart';

/// Loading / empty / error views every screen uses, so the states look the
/// same across the app (CLAUDE.md → every screen has all states).
/// How big [LoadingView] is, by where it shows.
enum LoadingSize {
  /// In a row, a list item or next to text.
  inline,

  /// Inside a card or a section of a screen.
  card,

  /// The whole screen (the default).
  screen,
}

/// The looping Azm logo animation (figures only, no text), with one
/// "Loading" label for screen readers. Reduce Motion shows the static logo.
/// The background is transparent: it shows whatever is behind it.
class LoadingView extends StatelessWidget {
  const new({this.size = LoadingSize.screen, super.key});

  final LoadingSize size;

  @override
  Widget build(BuildContext context) {
    final side = switch (size) {
      LoadingSize.inline => AppDimens.loadingInline,
      LoadingSize.card => AppDimens.loadingCard,
      LoadingSize.screen => AppDimens.loadingScreen,
    };
    return Center(
      child: AzmLogoAnimation(
        size: side,
        loop: true,
        brightness: Theme.of(context).brightness,
      ),
    );
  }
}

class EmptyView extends StatelessWidget {
  const new({
    required this.message,
    this.icon = Icons.inbox_outlined,
    this.detail,
    this.action,
    this.help,
    super.key,
  });

  final String message;
  final IconData icon;

  /// A second, smaller line: what to do or why it's empty.
  final String? detail;

  /// The way out of the empty state, e.g. "Start with the 5-day plan".
  final Widget? action;

  /// Help under the action ("Not sure what to do? Ask"); null: none.
  final Widget? help;

  @override
  Widget build(BuildContext context) {
    return _CenteredMessage(
      icon: icon,
      message: message,
      detail: detail,
      action: action,
      help: help,
    );
  }
}

class ErrorView extends StatelessWidget {
  const new({required this.failure, this.onRetry, this.help, super.key});

  final AppFailure failure;
  final VoidCallback? onRetry;

  /// Help under the retry button ("Not sure what to do? Ask"); null: none.
  final Widget? help;

  @override
  Widget build(BuildContext context) {
    return _CenteredMessage(
      icon: failure is NetworkFailure
          ? Icons.wifi_off_outlined
          : Icons.error_outline,
      message: failure.message(context.l10n),
      action: onRetry == null
          ? null
          : AdaptiveButton(onPressed: onRetry, child: Text(context.l10n.retry)),
      help: help,
    );
  }
}

class _CenteredMessage extends StatelessWidget {
  const new({
    required this.icon,
    required this.message,
    this.detail,
    this.action,
    this.help,
  });

  final IconData icon;
  final String message;
  final String? detail;
  final Widget? action;
  final Widget? help;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    // Scrolls when a small screen or a big font leaves too little room (the
    // help link under the action made it taller).
    return Center(
      child: SingleChildScrollView(
        padding: EdgeInsets.all(AppDimens.lg),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(icon, size: AppDimens.iconMd * 2, color: scheme.outline),
            SizedBox(height: AppDimens.md),
            Text(
              message,
              style: AppTextStyles.title,
              textAlign: TextAlign.center,
            ),
            if (detail != null) ...[
              SizedBox(height: AppDimens.sm),
              Text(
                detail!,
                style: AppTextStyles.body.copyWith(
                  color: context.palette.textSecondary,
                ),
                textAlign: TextAlign.center,
              ),
            ],
            if (action != null) ...[SizedBox(height: AppDimens.lg), action!],
            if (help != null) ...[SizedBox(height: AppDimens.sm), help!],
          ],
        ),
      ),
    );
  }
}

/// User-facing message for a failure, in the current language.
extension AppFailureMessage on AppFailure {
  String message(AppLocalizations l10n) => switch (this) {
    NetworkFailure() => l10n.errorNetwork,
    TimeoutFailure() => l10n.errorTimeout,
    UnauthorizedFailure() => l10n.errorUnauthorized,
    NotFoundFailure() => l10n.errorNotFound,
    ValidationFailure() => l10n.errorValidation,
    InviteFailure(:final problem) => switch (problem) {
      InviteProblem.invalid => l10n.joinInvalidInline,
      InviteProblem.expired => l10n.joinExpiredTitle,
      InviteProblem.used => l10n.joinUsedTitle,
      InviteProblem.conflict => l10n.joinConflictTitle,
      InviteProblem.throttled => l10n.joinThrottledTitle,
    },
    GuideFailure(:final problem) => switch (problem) {
      GuideProblem.signedOut => l10n.guideAiSignedOut,
      GuideProblem.quota => l10n.guideAiQuota,
      GuideProblem.busy => l10n.guideAiBusy,
      GuideProblem.region => l10n.guideAiRegion,
      GuideProblem.unavailable => l10n.guideAiUnavailable,
      GuideProblem.failed => l10n.guideAiFailed,
    },
    CoachRequestFailure(:final problem) => switch (problem) {
      CoachRequestProblem.requestsFull => l10n.coachRequestsFull,
      CoachRequestProblem.tooManyRequests => l10n.coachTooManyRequests,
    },
    AuthCodeFailure(:final problem) => switch (problem) {
      AuthCodeProblem.wrongOrExpired => l10n.backupCodeWrong,
      AuthCodeProblem.tooMany => l10n.backupTooMany,
      AuthCodeProblem.emailTaken => l10n.backupEmailTaken,
    },
    GymCardFailure(:final problem) => switch (problem) {
      GymCardProblem.invalidCode => l10n.cardErrInvalidCode,
      GymCardProblem.expired => l10n.cardErrExpired,
      GymCardProblem.used => l10n.cardErrUsed,
      GymCardProblem.notMember => l10n.cardErrNotMember,
      GymCardProblem.alreadyLinked => l10n.cardErrAlreadyLinked,
      GymCardProblem.cardTaken => l10n.cardErrCardTaken,
      GymCardProblem.notLinked => l10n.cardErrNotLinked,
      GymCardProblem.tooManyAttempts => l10n.cardErrTooMany,
    },
    MemberRequestFailure(:final problem) => switch (problem) {
      MemberRequestProblem.noCard => l10n.cardErrNotLinked,
      MemberRequestProblem.notEnabled => l10n.reqErrNotEnabled,
      MemberRequestProblem.limitOpen => l10n.reqErrLimitOpen,
      MemberRequestProblem.limitDaily => l10n.reqErrLimitDaily,
      MemberRequestProblem.packageUnavailable => l10n.reqErrPackageUnavailable,
      MemberRequestProblem.badMethod => l10n.reqErrBadMethod,
      MemberRequestProblem.badPayer => l10n.reqErrBadPayer,
      MemberRequestProblem.badReference => l10n.reqErrBadReference,
      MemberRequestProblem.badReason => l10n.reqErrBadReason,
      MemberRequestProblem.notActive => l10n.reqErrNotActive,
      MemberRequestProblem.notFound => l10n.reqErrNotFound,
      MemberRequestProblem.notOpen => l10n.reqErrNotOpen,
      MemberRequestProblem.alreadyDecided => l10n.reqErrAlreadyDecided,
      MemberRequestProblem.badText => l10n.reqErrBadText,
    },
    CheckinFailure(:final problem) => switch (problem) {
      CheckinProblem.closed => l10n.checkinErrClosed,
      CheckinProblem.tooMany => l10n.checkinErrTooMany,
      CheckinProblem.invalidEntry => l10n.checkinErrInvalidEntry,
      CheckinProblem.photosMissing => l10n.checkinErrPhotosMissing,
    },
    MessageFailure(:final problem) => switch (problem) {
      MessageProblem.muted => l10n.messagesErrMuted,
      MessageProblem.rateLimited => l10n.messagesErrRateLimited,
      MessageProblem.tooLate => l10n.messagesErrTooLate,
      MessageProblem.invalid => l10n.messagesErrInvalid,
      MessageProblem.notFound => l10n.messagesErrNotFound,
    },
    LastOwnerFailure() => l10n.errorLastOwner,
    PlanChangedFailure() => l10n.errorPlanChanged,
    NotesFailure(:final problem) => switch (problem) {
      NotesProblem.unavailable => l10n.notesUnavailable,
      NotesProblem.limitReached => l10n.notesLimitReached,
    },
    BodyUnavailableFailure() => l10n.bodyUnavailable,
    BodyConsentFailure(:final problem) => switch (problem) {
      BodyConsentProblem.outdated => l10n.bodyConsentErrOutdated,
      BodyConsentProblem.notReady => l10n.bodyConsentErrNotReady,
      BodyConsentProblem.tooMany => l10n.bodyConsentErrTooMany,
      BodyConsentProblem.required => l10n.bodyConsentErrRequired,
    },
    NutritionUnavailableFailure() => l10n.nutritionUnavailable,
    BodyLimitFailure() => l10n.bodyLimitReached,
    BodyGymEntryFailure() => l10n.bodyGymEntryLocked,
    BodyPhotoInvalidFailure() => l10n.bodyPhotoInvalid,
    BodyPhotoLimitFailure() => l10n.bodyPhotoLimit,
    ServerFailure() || UnknownFailure() => l10n.errorUnknown,
  };
}
