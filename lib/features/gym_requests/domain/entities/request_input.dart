import 'package:gym_tracker/features/gym_requests/domain/entities/pay_options.dart';
import 'package:meta/meta.dart';

/// Why a typed value cannot be sent. Shown inline, before anything is sent.
enum InputProblem { empty, tooLong, badChars }

/// What the member types for a request: cleaned the way the server cleans
/// it, then checked against the same limits (docs/designs/member_requests.md
/// R3). Payer and reference are personal and financial data: they are never
/// logged, never sent to analytics and never put in an error.
abstract final class RequestText {
  static const payerMax = 60;
  static const referenceMax = 40;
  static const reasonMax = 200;

  /// Tabs and line breaks (they become spaces), then the control and
  /// direction characters the server strips (`private.request_clean`), then
  /// the ends trimmed.
  static String clean(String text) {
    final spaced = text.replaceAll(RegExp(r'[\t\r\n]'), ' ');
    final stripped = spaced.replaceAll(
      RegExp(
        r'[\x00-\x08\x0B-\x1F\x7F-\x9F\u061C\u200B-\u200F'
        r'\u202A-\u202E\u2060\u2066-\u2069\uFEFF]',
      ),
      '',
    );
    return stripped.replaceAll(RegExp(r'^ +| +$'), '');
  }

  /// The payer, cleaned, or the problem.
  static ({String? value, InputProblem? problem}) payer(String text) {
    final value = clean(text);
    if (value.isEmpty) return (value: null, problem: InputProblem.empty);
    if (value.runes.length > payerMax) {
      return (value: null, problem: InputProblem.tooLong);
    }
    return (value: value, problem: null);
  }

  static final RegExp _referenceChars = RegExp(r'^[A-Za-z0-9-]*$');

  /// The reference (empty is fine), or the problem. Never cleaned into
  /// something else: a reference with a space or a symbol is refused.
  static ({String? value, InputProblem? problem}) reference(String text) {
    final value = text.trim();
    if (value.runes.length > referenceMax) {
      return (value: null, problem: InputProblem.tooLong);
    }
    if (!_referenceChars.hasMatch(value)) {
      return (value: null, problem: InputProblem.badChars);
    }
    return (value: value, problem: null);
  }

  /// The freeze reason (empty is fine), cleaned, or the problem.
  static ({String? value, InputProblem? problem}) reason(String text) {
    final value = clean(text);
    if (value.runes.length > reasonMax) {
      return (value: null, problem: InputProblem.tooLong);
    }
    return (value: value, problem: null);
  }
}

/// A renewal as it is sent: the package and the way of paying by id, and the
/// two typed values, already checked. Build it with [tryBuild].
@immutable
class RenewInput {
  const new _({
    required this.packageId,
    required this.method,
    required this.payer,
    required this.reference,
  });

  /// Null when the payer or the reference does not pass [RequestText].
  static RenewInput? tryBuild({
    required String packageId,
    required PayMethod method,
    required String payer,
    required String reference,
  }) {
    final p = RequestText.payer(payer);
    final r = RequestText.reference(reference);
    if (p.value == null || r.value == null || packageId.isEmpty) return null;
    return RenewInput._(
      packageId: packageId,
      method: method,
      payer: p.value!,
      reference: r.value!,
    );
  }

  final String packageId;
  final PayMethod method;
  final String payer;
  final String reference;
}
