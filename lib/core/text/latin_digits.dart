/// Typed numbers with Western digits: Arabic-Indic and Eastern Arabic-Indic
/// digits become `0-9`, and `,` or `٫` become the decimal mark `.`. Everything
/// else is kept, so the caller still refuses what isn't a number.
String latinNumber(String text) {
  final out = StringBuffer();
  for (final c in text.runes) {
    if (c >= 0x0660 && c <= 0x0669) {
      out.writeCharCode(0x30 + c - 0x0660);
    } else if (c >= 0x06F0 && c <= 0x06F9) {
      out.writeCharCode(0x30 + c - 0x06F0);
    } else if (c == 0x2C || c == 0x066B) {
      out.write('.');
    } else {
      out.writeCharCode(c);
    }
  }
  return out.toString();
}
