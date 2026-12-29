import 'dart:convert';
import 'dart:io';
import 'dart:ui';

import 'package:crypto/crypto.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:gym_tracker/features/body/presentation/body_consent_text.dart';
import 'package:gym_tracker/l10n/l10n.dart';

/// What a member agrees to is the text the server has the fingerprint of
/// (docs/designs/body_consent.md §5). A changed word fails here: publish a
/// new version in a new migration.
void main() {
  final sql = File('supabase/migrations/0081_body_consent_text.sql')
      .readAsStringSync();

  for (final locale in const ['ar', 'en']) {
    test('the $locale text matches the published fingerprint', () {
      final text = BodyConsentText.canonical(
        lookupAppLocalizations(Locale(locale)),
      );
      final sha = sha256.convert(utf8.encode(text)).toString();
      final row = RegExp(
        "\\('${BodyConsentText.version}', '$locale', '([0-9a-f]{64})'\\)",
      ).firstMatch(sql);
      expect(row?.group(1), sha, reason: 'sha256 of the $locale text: $sha');
    });
  }
}
