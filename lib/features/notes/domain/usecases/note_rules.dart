/// Why a typed note can't be saved.
enum NoteProblem { empty, tooLong, tooManyLines }

/// What a note may be (docs/designs/notes.md §1). Hostile text ("'; DROP
/// TABLE", `<script>`, emoji) is only ever stored and shown as text; what is
/// removed is what can hide or flip text: control characters (except the
/// new line) and the bidi embedding / override / isolate marks.
abstract final class NoteRules {
  /// Characters as the member sees them: code points (an emoji counts
  /// once), the same count the server's `char_length` makes.
  static const maxLength = 1000;
  static const maxLines = 20;

  /// Notes kept on one phone (all rows, so a write-delete loop can't grow
  /// it).
  static const maxNotes = 10000;

  static final _invisible = RegExp(
    r'[\x00-\x09\x0B-\x1F\x7F-\x9F\u200E\u200F\u202A-\u202E\u2066-\u2069]',
  );
  static final _id = RegExp(r'^[A-Za-z0-9_-]{1,64}$');

  /// [raw] with the invisible characters removed, Windows line ends made
  /// plain, and the ends trimmed.
  static String clean(String raw) => raw
      .replaceAll('\r\n', '\n')
      .replaceAll('\r', '\n')
      .replaceAll(_invisible, '')
      .trim();

  static int length(String body) => body.runes.length;

  static int lines(String body) => '\n'.allMatches(body).length + 1;

  /// The problem with [raw] once cleaned, or null when it can be saved.
  static NoteProblem? check(String raw) {
    final body = clean(raw);
    if (body.isEmpty) return NoteProblem.empty;
    if (length(body) > maxLength) return NoteProblem.tooLong;
    if (lines(body) > maxLines) return NoteProblem.tooManyLines;
    return null;
  }

  /// An exercise or day id the app may store (the server's pattern).
  static bool isId(String? id) => id != null && _id.hasMatch(id);
}
