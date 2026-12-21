/// Text in a form that matches across spellings, for search. Typed text is
/// untrusted: it is only ever compared, never run or stored.
abstract final class TextNormalize {
  // Control characters (new lines, tabs, NUL, …) and the bidi
  // embedding/override/isolate marks that can flip how a text reads.
  static final _invisible = RegExp(
    r'[\x00-\x1F\x7F-\x9F\u200E\u200F\u202A-\u202E\u2066-\u2069]',
  );
  static final _spaces = RegExp(r'\s+');
  static final _diacritics = RegExp(r'[\u064B-\u065F\u0670\u0640]');

  /// [text] in a form that matches across spellings: one line, lower case,
  /// no Arabic diacritics or tatweel, alef / yaa / taa marbuta variants
  /// unified, runs of spaces as one.
  static String normalize(String text) => text
      .replaceAll(_invisible, ' ')
      .replaceAll(_spaces, ' ')
      .trim()
      .toLowerCase()
      .replaceAll(_diacritics, '')
      .replaceAll(RegExp('[أإآٱ]'), 'ا')
      .replaceAll('ى', 'ي')
      .replaceAll('ة', 'ه')
      .replaceAll('ؤ', 'و')
      .replaceAll('ئ', 'ي');
}
