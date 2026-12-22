/// What the server accepts as plain text (`private.plain_text_ok`, migration
/// 0060): messages, check-in notes and a coach's note on an exercise.
abstract final class PlainText {
  /// Control characters the server refuses (`[[:cntrl:]]` without `\n`): the
  /// C0 range, DEL, the C1 range and the two Unicode line separators.
  static bool _control(int c) =>
      (c < 0x20 && c != 0x0a) ||
      c == 0x7f ||
      (c >= 0x80 && c <= 0x9f) ||
      c == 0x2028 ||
      c == 0x2029;

  /// `U+200E`, `U+200F`, `U+202A..U+202E`, `U+2066..U+2069`.
  static bool _bidi(int c) =>
      c == 0x200e ||
      c == 0x200f ||
      (c >= 0x202a && c <= 0x202e) ||
      (c >= 0x2066 && c <= 0x2069);

  /// A control or direction-control character (a new line is neither).
  static bool isHidden(int c) => _control(c) || _bidi(c);

  /// 1 to [max] characters (runes), none of them hidden.
  static bool isValidUpTo(String text, int max) {
    final length = text.runes.length;
    if (length < 1 || length > max) return false;
    return !text.runes.any(isHidden);
  }
}
