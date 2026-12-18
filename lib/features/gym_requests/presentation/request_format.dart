import 'package:gym_tracker/features/gym_requests/domain/entities/member_request.dart';
import 'package:gym_tracker/features/gym_requests/domain/entities/pay_options.dart';
import 'package:gym_tracker/l10n/l10n.dart';
import 'package:intl/intl.dart' show DateFormat, NumberFormat;

/// "350 EGP" ("350 جنيه" in Arabic): whole pounds without decimals, else two.
String formatEgp(AppLocalizations l10n, double amount) {
  final locale = l10n.localeName;
  final whole = amount == amount.roundToDouble();
  final text =
      (whole
              ? NumberFormat.decimalPattern(locale)
              : NumberFormat('#,##0.00', locale))
          .format(amount);
  if (l10n.localeName != 'ar') return l10n.reqPriceEgp(text);
  // Arabic: the whole price is an isolate and its number a left-to-right
  // island, so next to a Latin package name it still reads "350 جنيه".
  return '\u2068${l10n.reqPriceEgp('\u2066$text\u2069')}\u2069';
}

/// A name typed by the gym ("1 month") keeps its own direction inside an
/// Arabic line: it never shows as "month 1".
String isolateName(String name) => '\u2068$name\u2069';

/// "90 days · 12 sessions": what a package gives (either part may be absent).
String packageDetail(AppLocalizations l10n, PayPackage package) {
  final parts = [
    if (package.days != null) l10n.reqPackageDays(package.days!),
    if (package.sessions != null) l10n.reqPackageSessions(package.sessions!),
  ];
  return parts.join(' · ');
}

String requestKindLabel(AppLocalizations l10n, RequestKind kind) =>
    switch (kind) {
      RequestKind.renew => l10n.reqKindRenew,
      RequestKind.freeze => l10n.reqKindFreeze,
    };

String requestStatusLabel(AppLocalizations l10n, RequestStatus status) =>
    switch (status) {
      RequestStatus.pending => l10n.reqStatusPending,
      RequestStatus.checking => l10n.reqStatusChecking,
      RequestStatus.accepted => l10n.reqStatusAccepted,
      RequestStatus.declined => l10n.reqStatusDeclined,
      RequestStatus.cancelled => l10n.reqStatusCancelled,
      RequestStatus.expired => l10n.reqStatusExpired,
      RequestStatus.done => l10n.reqStatusDone,
      RequestStatus.failed => l10n.reqStatusFailed,
      RequestStatus.closed => l10n.reqStatusClosed,
    };

String requestFailText(AppLocalizations l10n, RequestFail fail) =>
    switch (fail) {
      RequestFail.priceChanged => l10n.reqFailPriceChanged,
      RequestFail.packageUnavailable => l10n.reqFailPackageUnavailable,
      RequestFail.renewedMeanwhile => l10n.reqFailRenewedMeanwhile,
      RequestFail.notActive => l10n.reqFailNotActive,
      RequestFail.freezeLimit => l10n.reqFailFreezeLimit,
      RequestFail.customerGone => l10n.reqFailCustomerGone,
      RequestFail.other => l10n.reqFailOther,
    };

/// "Dec 3" (with the year when it is another one).
String requestDate(AppLocalizations l10n, DateTime at, DateTime now) {
  final local = at.toLocal();
  final locale = l10n.localeName;
  return local.year == now.year
      ? DateFormat.MMMd(locale).format(local)
      : DateFormat.yMMMd(locale).format(local);
}
