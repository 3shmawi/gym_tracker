import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

/// Every string exists in English and Arabic, nothing is left empty, and
/// placeholders ({name}) match between the two languages. No key is defined
/// twice: JSON keeps only the last one, so the first text would never show.
void main() {
  Map<String, String> strings(String path) {
    final json =
        jsonDecode(File(path).readAsStringSync()) as Map<String, dynamic>;
    return {
      for (final entry in json.entries)
        if (!entry.key.startsWith('@')) entry.key: entry.value as String,
    };
  }

  Set<String> placeholders(String text) =>
      RegExp(r'\{(\w+)\}').allMatches(text).map((m) => m.group(1)!).toSet();

  /// Every top-level key in the raw text, in order. `jsonDecode` can't tell:
  /// it drops the earlier copy of a duplicate key.
  List<String> topLevelKeys(String source) {
    final keys = <String>[];
    var depth = 0;
    // Whole strings first, so a brace or colon inside a text is never counted.
    final tokens = RegExp(r'("(?:[^"\\]|\\.)*")(\s*:)?|[{}\[\]]');
    for (final token in tokens.allMatches(source)) {
      final string = token.group(1);
      if (string != null) {
        if (depth == 1 && token.group(2) != null) {
          keys.add(jsonDecode(string) as String);
        }
      } else if (token.group(0) == '{' || token.group(0) == '[') {
        depth++;
      } else {
        depth--;
      }
    }
    return keys;
  }

  List<String> duplicateKeys(String source) {
    final seen = <String>{};
    return [
      for (final key in topLevelKeys(source))
        if (!seen.add(key)) key,
    ];
  }

  final en = strings('lib/l10n/app_en.arb');
  final ar = strings('lib/l10n/app_ar.arb');

  test('Arabic has exactly the English keys', () {
    expect(ar.keys.toSet().difference(en.keys.toSet()), isEmpty);
    expect(en.keys.toSet().difference(ar.keys.toSet()), isEmpty);
  });

  for (final path in ['lib/l10n/app_en.arb', 'lib/l10n/app_ar.arb']) {
    test('no key is defined twice in $path', () {
      final source = File(path).readAsStringSync();
      final json = jsonDecode(source) as Map<String, dynamic>;
      // The scan saw the same keys as the JSON parser, so it missed none.
      expect(topLevelKeys(source).toSet(), json.keys.toSet());
      expect(duplicateKeys(source), isEmpty);
    });
  }

  test('the duplicate scan reads only top-level keys', () {
    expect(
      duplicateKeys(r'''
{
  "a": "first \"a\": {x}",
  "@a": {"description": "}", "placeholders": {"a": {}, "b": {}}},
  "b": "a",
  "@b": {"description": "again"},
  "a" : "second",
  "@a": {}
}'''),
      ['a', '@a'],
    );
  });

  test('no empty translations', () {
    final empty = [
      ...en.entries
          .where((e) => e.value.trim().isEmpty)
          .map((e) => 'en.${e.key}'),
      ...ar.entries
          .where((e) => e.value.trim().isEmpty)
          .map((e) => 'ar.${e.key}'),
    ];
    expect(empty, isEmpty);
  });

  test('placeholders match between languages', () {
    final mismatched = [
      for (final key in en.keys)
        if (ar.containsKey(key) &&
            !placeholders(en[key]!).containsAll(placeholders(ar[key]!)))
          key
        else if (ar.containsKey(key) &&
            !placeholders(ar[key]!).containsAll(placeholders(en[key]!)))
          key,
    ];
    expect(mismatched, isEmpty);
  });
}
