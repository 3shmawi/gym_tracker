import 'package:meta/meta.dart';

/// What the desk said about the subscription when the request was made
/// (`checkin_requests.hint`, from the last sync). The desk decides for real
/// when it records the check-in.
enum CheckinHint {
  /// The subscription is valid: "You're in".
  active,

  /// Ended, frozen, not started, no sessions left or none at all: "see the
  /// desk".
  ended;

  static CheckinHint fromWire(Object? hint) =>
      hint == 'active' ? CheckinHint.active : CheckinHint.ended;
}

/// The server's answer to a check-in request.
@immutable
class CheckinResult {
  const new({required this.alreadyIn, this.hint = CheckinHint.ended});

  /// Reads `{ok:true, status:'pending', hint}` or
  /// `{ok:true, status:'already_in'}`. Anything else is a `FormatException`.
  factory fromJson(Map<String, Object?> json) => switch (json['status']) {
    'already_in' => const CheckinResult(alreadyIn: true),
    'pending' => CheckinResult(
      alreadyIn: false,
      hint: CheckinHint.fromWire(json['hint']),
    ),
    _ => throw const FormatException('unexpected check-in status'),
  };

  /// There was already a request or a check-in today.
  final bool alreadyIn;
  final CheckinHint hint;

  @override
  bool operator ==(Object other) =>
      other is CheckinResult &&
      other.alreadyIn == alreadyIn &&
      other.hint == hint;

  @override
  int get hashCode => Object.hash(alreadyIn, hint);
}
