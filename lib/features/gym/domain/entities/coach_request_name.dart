/// The name a person gives a coach with a join request: 1 to 40 characters
/// once trimmed, no control characters (the server's rule, `bad_name`) and no
/// text-direction controls (they could make the coach read another name).
abstract final class CoachRequestName {
  static const maxLength = 40;

  static final _control = RegExp(
    r'[\u0000-\u001F\u007F-\u009F\u200E\u200F\u202A-\u202E\u2066-\u2069]',
  );

  /// [raw] trimmed, or null when it is not a name the app will send.
  static String? tryClean(String? raw) {
    if (raw == null) return null;
    final text = raw.trim();
    if (text.isEmpty || text.runes.length > maxLength) return null;
    if (_control.hasMatch(text)) return null;
    return text;
  }
}
