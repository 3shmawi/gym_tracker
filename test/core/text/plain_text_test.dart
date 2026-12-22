import 'package:flutter_test/flutter_test.dart';
import 'package:gym_tracker/core/text/plain_text.dart';

void main() {
  test('plain text, new lines included, up to the limit', () {
    expect(PlainText.isValidUpTo('Knees out\nPause 1 s', 200), isTrue);
    expect(PlainText.isValidUpTo('<script>alert(1)</script>', 200), isTrue);
    expect(PlainText.isValidUpTo('ع' * 200, 200), isTrue);
    expect(PlainText.isValidUpTo('😀' * 200, 200), isTrue);
    expect(PlainText.isValidUpTo('a' * 201, 200), isFalse);
    expect(PlainText.isValidUpTo('', 200), isFalse);
  });

  test('control and direction characters are refused', () {
    for (final c in ['\u0000', '\t', '\r', '\u007f', '\u0085', '\u2028']) {
      expect(PlainText.isValidUpTo('a${c}b', 200), isFalse, reason: c);
    }
    for (final c in ['\u200e', '\u202e', '\u2066', '\u2069']) {
      expect(PlainText.isValidUpTo('a${c}b', 200), isFalse, reason: c);
    }
  });
}
