import 'package:meta/meta.dart';

/// How a member pays a renewal outside Azm.
enum PayMethod {
  /// An InstaPay handle or link; the server's word is `instapay`.
  instapay,

  /// A mobile wallet number; the server's word is `wallet`.
  wallet,
}

/// A package the member can renew with: the gym's own text and price.
@immutable
class PayPackage {
  const new({
    required this.id,
    required this.name,
    required this.priceEgp,
    this.days,
    this.sessions,
  });

  /// The item of `my_gym_pay_options.packages`, or null when it has the wrong
  /// shape (so one odd item never hides the others).
  static PayPackage? tryParse(Object? json) {
    if (json is! Map) return null;
    final id = json['id'];
    final name = json['name'];
    final price = json['price'];
    final days = json['days'];
    final sessions = json['sessions'];
    if (id is! String || id.isEmpty || id.length > 64) return null;
    if (name is! String || name.trim().isEmpty || name.runes.length > 80) {
      return null;
    }
    if (price is! num || price < 0 || price > 100000000) return null;
    return PayPackage(
      id: id,
      name: name,
      priceEgp: price / 100,
      days: days is int && days > 0 ? days : null,
      sessions: sessions is int && sessions > 0 ? sessions : null,
    );
  }

  final String id;
  final String name;

  /// The price in pounds (the server holds piastres).
  final double priceEgp;
  final int? days;
  final int? sessions;

  @override
  bool operator ==(Object other) =>
      other is PayPackage &&
      other.id == id &&
      other.name == name &&
      other.priceEgp == priceEgp &&
      other.days == days &&
      other.sessions == sessions;

  @override
  int get hashCode => Object.hash(id, name, priceEgp, days, sessions);
}

/// What the member may do at one gym and how to pay it
/// (`my_gym_pay_options`, docs/designs/member_requests.md R2).
@immutable
class PayOptions {
  const new({
    required this.renewEnabled,
    required this.freezeEnabled,
    this.instapay,
    this.wallet,
    this.note,
    this.packages = const [],
  });

  /// The reply of `my_gym_pay_options`, or null when it has the wrong shape.
  static PayOptions? tryParse(Map<Object?, Object?> json) {
    final renew = json['renew_enabled'];
    final freeze = json['freeze_enabled'];
    if (renew is! bool || freeze is! bool) return null;
    final packages = json['packages'];
    return PayOptions(
      renewEnabled: renew,
      freezeEnabled: freeze,
      instapay: _text(json['instapay'], 80),
      wallet: _text(json['wallet'], 20),
      note: _text(json['note'], 200),
      packages: packages is List
          ? packages
                .map(PayPackage.tryParse)
                .whereType<PayPackage>()
                .toList(growable: false)
          : const [],
    );
  }

  static String? _text(Object? value, int maxRunes) {
    if (value is! String) return null;
    final text = value.trim();
    if (text.isEmpty || text.runes.length > maxRunes) return null;
    return text;
  }

  final bool renewEnabled;
  final bool freezeEnabled;

  /// An InstaPay handle or an `https://ipn.eg/…` link, as the owner typed it.
  final String? instapay;

  /// A wallet number (`01` and nine digits).
  final String? wallet;

  /// The owner's short instruction, plain text.
  final String? note;
  final List<PayPackage> packages;

  /// The ways to pay this gym takes, InstaPay first.
  List<PayMethod> get methods => [
    if (instapay != null) PayMethod.instapay,
    if (wallet != null) PayMethod.wallet,
  ];

  /// "Renew by transfer" is offered: the owner turned it on, there is a way
  /// to pay and a package to pick.
  bool get canRenew =>
      renewEnabled && methods.isNotEmpty && packages.isNotEmpty;

  /// The InstaPay value as a link the app may open, or null: only
  /// `https://ipn.eg/…` qualifies (see [ipnLink]).
  Uri? get instapayLink => instapay == null ? null : ipnLink(instapay!);

  @override
  bool operator ==(Object other) =>
      other is PayOptions &&
      other.renewEnabled == renewEnabled &&
      other.freezeEnabled == freezeEnabled &&
      other.instapay == instapay &&
      other.wallet == wallet &&
      other.note == note &&
      _same(other.packages, packages);

  static bool _same(List<PayPackage> a, List<PayPackage> b) {
    if (a.length != b.length) return false;
    for (var i = 0; i < a.length; i++) {
      if (a[i] != b[i]) return false;
    }
    return true;
  }

  @override
  int get hashCode =>
      Object.hash(renewEnabled, freezeEnabled, instapay, wallet, note);
}

/// [text] as a link the app may open, or null. The only link that opens is
/// `https://ipn.eg/…`: the scheme is https, the host is exactly `ipn.eg`
/// (not `ipn.eg.evil.com`, not `evil.com/ipn.eg`, not `ipn.eg@evil.com`), no
/// user info, no other port, and no space or control character anywhere.
Uri? ipnLink(String text) {
  const prefix = 'https://ipn.eg/';
  if (!text.startsWith(prefix) || text.length > 80) return null;
  // Visible ASCII only: no space, control, direction or look-alike letter.
  if (!RegExp(r'^[\x21-\x7E]+$').hasMatch(text) || text.contains(r'\')) {
    return null;
  }
  final uri = Uri.tryParse(text);
  if (uri == null) return null;
  final ok =
      uri.scheme == 'https' &&
      uri.host == 'ipn.eg' &&
      uri.userInfo.isEmpty &&
      (!uri.hasPort || uri.port == 443);
  return ok ? uri : null;
}
