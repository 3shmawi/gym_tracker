import 'package:meta/meta.dart';

/// Where the member's subscription stands, as the gym's desk last said
/// (`desk_card_summary` on the server).
enum CardStatus {
  active,
  expired,
  frozen,
  notStarted,
  noSessions,

  /// No subscription at all, or a word this app does not know.
  none;

  static CardStatus fromName(Object? name) => switch (name) {
    'active' => CardStatus.active,
    'expired' => CardStatus.expired,
    'frozen' => CardStatus.frozen,
    'not_started' => CardStatus.notStarted,
    'no_sessions' => CardStatus.noSessions,
    _ => CardStatus.none,
  };

  /// The server's word, for the phone's copy.
  String get wire => switch (this) {
    CardStatus.notStarted => 'not_started',
    CardStatus.noSessions => 'no_sessions',
    _ => name,
  };
}

/// The member's gym card: the barcode printed on it, their name and a
/// summary of the subscription (docs/designs/gym_desk.md §6.14).
///
/// A name and a barcode: never log it, never send it to analytics or
/// monitoring.
@immutable
class GymCard {
  const new({
    required this.barcode,
    required this.name,
    this.packageName,
    this.endDate,
    this.sessionsLeft,
    this.status = CardStatus.none,
    this.asOf,
  });

  /// Reads the server's `my_gym_card` answer (`linked: true`) or the phone's
  /// copy ([toJson]). Wrong shapes throw `FormatException`; odd text is
  /// cleaned, never trusted.
  factory fromJson(Map<String, Object?> json) {
    final customer = json['customer'];
    if (customer is! Map<String, Object?>) {
      throw const FormatException('gym card without customer');
    }
    final barcode = customer['barcode'];
    if (barcode is! String || !_validBarcode(barcode)) {
      throw const FormatException('gym card without a usable barcode');
    }
    final name = clean(customer['name'], maxRunes: maxNameLength);
    if (name == null) throw const FormatException('gym card without name');
    final sub = json['subscription'];
    final summary = sub is Map<String, Object?> ? sub : null;
    final asOf = json['as_of'];
    return GymCard(
      barcode: barcode,
      name: name,
      packageName: clean(summary?['package'], maxRunes: maxPackageLength),
      endDate: _date(summary?['end_date']),
      sessionsLeft: _count(summary?['sessions_left']),
      status: CardStatus.fromName(summary?['status']),
      asOf: asOf is String ? DateTime.tryParse(asOf) : null,
    );
  }

  static const maxNameLength = 80;
  static const maxPackageLength = 80;
  static const maxBarcodeLength = 64;

  final String barcode;
  final String name;
  final String? packageName;

  /// The last day of the subscription (a date, no time), or null (frozen, or
  /// no subscription).
  final DateTime? endDate;

  /// Sessions still to use; null when the package does not count sessions.
  final int? sessionsLeft;
  final CardStatus status;

  /// When the gym's desk last synced with the server; null when it never
  /// has.
  final DateTime? asOf;

  /// Whether the Code 128 can be drawn (ASCII only); the QR holds anything.
  bool get barcodeIsAscii => barcode.codeUnits.every((u) => u >= 32 && u < 127);

  /// The shape `fromJson` reads back.
  Map<String, Object?> toJson() => {
    'customer': {'name': name, 'barcode': barcode},
    'subscription': {
      'package': packageName,
      'end_date': endDate == null ? null : _dateText(endDate!),
      'sessions_left': sessionsLeft,
      'status': status.wire,
    },
    'as_of': asOf?.toUtc().toIso8601String(),
  };

  static bool _validBarcode(String value) =>
      value.isNotEmpty &&
      value.length <= maxBarcodeLength &&
      value.trim() == value &&
      !value.codeUnits.any((u) => u < 32 || u == 127);

  /// [value] as one line of plain text: control and bidirectional-override
  /// characters removed, spaces collapsed, cut to [maxRunes]; null when
  /// nothing is left or it is not text.
  static String? clean(Object? value, {required int maxRunes}) {
    if (value is! String) return null;
    final text = String.fromCharCodes([
      for (final unit in value.codeUnits)
        if (_isUnsafe(unit)) 0x20 else unit,
    ]).replaceAll(RegExp(r'\s+'), ' ').trim();
    if (text.isEmpty) return null;
    final runes = text.runes.toList();
    return runes.length <= maxRunes
        ? text
        : String.fromCharCodes(runes.take(maxRunes)).trim();
  }

  // Control characters and the bidirectional formatting marks (ALM, zero
  // width and LRM/RLM, embeddings and overrides, isolates, BOM): a name must
  // not reorder what sits next to it.
  static bool _isUnsafe(int unit) =>
      unit < 0x20 ||
      (unit >= 0x7f && unit <= 0x9f) ||
      unit == 0x061c ||
      (unit >= 0x200b && unit <= 0x200f) ||
      (unit >= 0x202a && unit <= 0x202e) ||
      (unit >= 0x2060 && unit <= 0x2069) ||
      unit == 0xfeff;

  static final _datePattern = RegExp(r'^(\d{4})-(\d{2})-(\d{2})$');

  static DateTime? _date(Object? value) {
    if (value is! String) return null;
    final m = _datePattern.firstMatch(value);
    if (m == null) return null;
    final y = int.parse(m[1]!);
    final mo = int.parse(m[2]!);
    final d = int.parse(m[3]!);
    final date = DateTime(y, mo, d);
    // 2026-02-31 would roll over into March: not a date.
    return date.year == y && date.month == mo && date.day == d ? date : null;
  }

  static String _dateText(DateTime d) =>
      '${d.year.toString().padLeft(4, '0')}-'
      '${d.month.toString().padLeft(2, '0')}-'
      '${d.day.toString().padLeft(2, '0')}';

  static int? _count(Object? value) {
    if (value is int) return value < 0 ? 0 : value;
    if (value is double && value.isFinite && value == value.roundToDouble()) {
      return value < 0 ? 0 : value.toInt();
    }
    return null;
  }

  @override
  bool operator ==(Object other) =>
      other is GymCard &&
      other.barcode == barcode &&
      other.name == name &&
      other.packageName == packageName &&
      other.endDate == endDate &&
      other.sessionsLeft == sessionsLeft &&
      other.status == status &&
      other.asOf == asOf;

  @override
  int get hashCode => Object.hash(
    barcode,
    name,
    packageName,
    endDate,
    sessionsLeft,
    status,
    asOf,
  );

  /// Never print a card in a log: this is deliberately not its content.
  @override
  String toString() => 'GymCard(***)';
}

/// What the phone has to show: the card, and whether it comes from the
/// phone's copy because the server could not be reached.
@immutable
class CardLoad {
  const new linked(GymCard this.card, {this.fromCache = false, this.savedAt})
    : isLinked = true;

  const new notLinked()
    : card = null,
      fromCache = false,
      savedAt = null,
      isLinked = false;

  final bool isLinked;
  final GymCard? card;

  /// Shown from the phone's copy (offline or the server failed).
  final bool fromCache;

  /// When the phone saved that copy.
  final DateTime? savedAt;

  @override
  bool operator ==(Object other) =>
      other is CardLoad &&
      other.card == card &&
      other.fromCache == fromCache &&
      other.savedAt == savedAt;

  @override
  int get hashCode => Object.hash(card, fromCache, savedAt);
}
