import 'dart:math';

/// Random (version 4) UUIDs, as lower-case text with dashes
/// (`xxxxxxxx-xxxx-4xxx-yxxx-xxxxxxxxxxxx`).
abstract final class Uuid {
  static final _secure = Random.secure();

  /// A new id; [random] only in tests.
  static String v4([Random? random]) {
    final r = random ?? _secure;
    final bytes = List<int>.generate(16, (_) => r.nextInt(256));
    bytes[6] = (bytes[6] & 0x0f) | 0x40;
    bytes[8] = (bytes[8] & 0x3f) | 0x80;
    final hex = [for (final b in bytes) b.toRadixString(16).padLeft(2, '0')];
    return '${hex.sublist(0, 4).join()}-${hex.sublist(4, 6).join()}-'
        '${hex.sublist(6, 8).join()}-${hex.sublist(8, 10).join()}-'
        '${hex.sublist(10).join()}';
  }

  static final _pattern = RegExp(
    r'^[0-9a-f]{8}-[0-9a-f]{4}-4[0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$',
  );

  /// Whether [text] is a UUID as [v4] makes them.
  static bool isV4(String text) => _pattern.hasMatch(text);
}
