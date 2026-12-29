import 'package:gym_tracker/l10n/l10n.dart';

/// The consent screen's wording (docs/designs/body_consent.md §3.2). The
/// server holds the SHA-256 of [canonical] per language; a test compares
/// them, so a changed word needs a new [version] and a migration.
abstract final class BodyConsentText {
  static const version = '2026-12-29';

  /// The screen's words, one line each, in screen order.
  static String canonical(AppLocalizations l10n) => [
    l10n.bodyConsentTitle,
    l10n.bodyConsentIntro,
    l10n.bodyConsentKeepHeading,
    l10n.bodyConsentKeepText,
    l10n.bodyConsentWhyHeading,
    l10n.bodyConsentWhyText,
    l10n.bodyConsentWhoHeading,
    l10n.bodyConsentWhoText,
    l10n.bodyConsentWhereHeading,
    l10n.bodyConsentWhereText,
    l10n.bodyConsentLongHeading,
    l10n.bodyConsentLongText,
    l10n.bodyConsentWithdrawHeading,
    l10n.bodyConsentWithdrawText,
    l10n.bodyConsentKeepBody,
    l10n.bodyConsentKeepPhotos,
    l10n.bodyConsentAge,
    l10n.bodyConsentAgree,
    l10n.bodyConsentNotNow,
  ].join('\n');
}
