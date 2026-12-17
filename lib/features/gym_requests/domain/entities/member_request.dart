import 'package:meta/meta.dart';

enum RequestKind {
  renew,
  freeze;

  static RequestKind? fromWire(Object? word) => switch (word) {
    'renew' => RequestKind.renew,
    'freeze' => RequestKind.freeze,
    _ => null,
  };
}

/// Where a request is (docs/designs/member_requests.md R5).
enum RequestStatus {
  /// Waiting for the gym.
  pending,

  /// The gym is checking (it may have left a note).
  checking,

  /// The gym said yes; its desk applies it when it next syncs.
  accepted,
  declined,
  cancelled,
  expired,

  /// The desk applied it.
  done,

  /// The desk could not apply it.
  failed,

  /// The owner resolved it by hand.
  closed;

  static RequestStatus? fromWire(Object? word) => switch (word) {
    'pending' => RequestStatus.pending,
    'checking' => RequestStatus.checking,
    'accepted' => RequestStatus.accepted,
    'declined' => RequestStatus.declined,
    'cancelled' => RequestStatus.cancelled,
    'expired' => RequestStatus.expired,
    'done' => RequestStatus.done,
    'failed' => RequestStatus.failed,
    'closed' => RequestStatus.closed,
    _ => null,
  };
}

/// Why the gym's desk could not apply an accepted request (`fail_code`).
enum RequestFail {
  priceChanged,
  packageUnavailable,
  renewedMeanwhile,
  notActive,
  freezeLimit,
  customerGone,

  /// A word this app does not know: the generic text.
  other;

  static RequestFail fromWire(String word) => switch (word) {
    'price_changed' => RequestFail.priceChanged,
    'package_unavailable' => RequestFail.packageUnavailable,
    'renewed_meanwhile' => RequestFail.renewedMeanwhile,
    'not_active' => RequestFail.notActive,
    'freeze_limit' => RequestFail.freezeLimit,
    'customer_gone' => RequestFail.customerGone,
    _ => RequestFail.other,
  };
}

/// One request of the member, as `my_member_requests` lists it. Never has the
/// payer or the reference: the server does not send them back.
@immutable
class MemberRequest {
  const new({
    required this.id,
    required this.kind,
    required this.status,
    required this.createdAt,
    this.packageName,
    this.declineReason,
    this.checkingNote,
    this.fail,
  });

  /// The item of a `my_member_requests` reply, or null when it has the wrong
  /// shape (so one odd item never hides the others).
  static MemberRequest? tryParse(Object? json) {
    if (json is! Map) return null;
    final id = json['id'];
    final kind = RequestKind.fromWire(json['kind']);
    final status = RequestStatus.fromWire(json['status']);
    final at = json['created_at'];
    if (id is! String || id.isEmpty || id.length > 64) return null;
    if (kind == null || status == null || at is! String) return null;
    final when = DateTime.tryParse(at);
    if (when == null) return null;
    final fail = json['fail_code'];
    return MemberRequest(
      id: id,
      kind: kind,
      status: status,
      createdAt: when,
      packageName: _text(json['package_name'], 80),
      declineReason: _text(json['decline_reason'], 200),
      checkingNote: _text(json['checking_note'], 200),
      fail: fail is String && fail.isNotEmpty
          ? RequestFail.fromWire(fail)
          : null,
    );
  }

  static String? _text(Object? value, int maxRunes) {
    if (value is! String) return null;
    final text = value.trim();
    if (text.isEmpty) return null;
    return text.runes.length > maxRunes
        ? String.fromCharCodes(text.runes.take(maxRunes))
        : text;
  }

  final String id;
  final RequestKind kind;
  final RequestStatus status;
  final DateTime createdAt;

  /// The renewal's package, in the gym's own words.
  final String? packageName;

  /// The gym's reason for a decline, plain text.
  final String? declineReason;

  /// The gym's note while it checks, plain text.
  final String? checkingNote;
  final RequestFail? fail;

  /// The member may withdraw it (the server allows it from these two only).
  bool get canCancel =>
      status == RequestStatus.pending || status == RequestStatus.checking;

  /// Accepted, but the desk has not applied it yet.
  bool get waitingForDesk => status == RequestStatus.accepted && fail == null;

  /// Could not be applied: `failed`, or accepted with a reason the desk gave.
  bool get couldNotApply =>
      status == RequestStatus.failed ||
      (status == RequestStatus.accepted && fail != null);

  @override
  bool operator ==(Object other) =>
      other is MemberRequest &&
      other.id == id &&
      other.kind == kind &&
      other.status == status &&
      other.createdAt == createdAt &&
      other.packageName == packageName &&
      other.declineReason == declineReason &&
      other.checkingNote == checkingNote &&
      other.fail == fail;

  @override
  int get hashCode => Object.hash(
    id,
    kind,
    status,
    createdAt,
    packageName,
    declineReason,
    checkingNote,
    fail,
  );
}
