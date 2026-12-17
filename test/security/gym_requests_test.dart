import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

/// Member requests carry financial details (payer, transfer reference): they
/// go to the gym's server and nowhere else. These checks read the sources
/// (docs/features/member_requests.md, docs/security.md).
void main() {
  final files = Directory('lib/features/gym_requests')
      .listSync(recursive: true)
      .whereType<File>()
      .where((f) => f.path.endsWith('.dart'))
      .toList();

  String code(File f) => f
      .readAsStringSync()
      .split('\n')
      .where((l) => !l.trimLeft().startsWith('//'))
      .join('\n');

  test('the feature has sources to check', () {
    expect(files.length, greaterThan(10));
  });

  test('nothing is printed or logged', () {
    for (final f in files) {
      final text = code(f);
      for (final banned in [
        'print(',
        'debugPrint(',
        'developer.log(',
        'log(',
        'stdout',
      ]) {
        expect(text, isNot(contains(banned)), reason: '${f.path}: $banned');
      }
    }
  });

  test('analytics: three events, with only the kind as a property', () {
    final events = <String>{};
    final properties = <String>{};
    for (final f in files) {
      for (final m in RegExp(
        r"Analytics\.capture\(\s*'([a-z_]+)'(?:,\s*\{([^}]*)\})?",
      ).allMatches(code(f))) {
        events.add(m.group(1)!);
        for (final p in RegExp(
          r"(?:^|,)\s*'([a-z_]+)'\s*:",
        ).allMatches(m.group(2) ?? '')) {
          properties.add(p.group(1)!);
        }
      }
      // Every capture goes through the regex above (a literal event name).
      expect(
        RegExp(r'Analytics\.capture\(').allMatches(code(f)).length,
        RegExp(r"Analytics\.capture\(\s*'").allMatches(code(f)).length,
        reason: f.path,
      );
    }
    expect(events, {
      'member_request_created',
      'member_request_cancelled',
      'member_requests_viewed',
    });
    expect(properties, {'kind'});
  });

  test('payer and reference never reach monitoring', () {
    for (final f in files) {
      final text = code(f);
      for (final m in RegExp(
        r'Monitoring\.\w+\([^;]*;',
        dotAll: true,
      ).allMatches(text)) {
        expect(
          m.group(0),
          isNot(
            matches(RegExp('payer|reference|reason', caseSensitive: false)),
          ),
          reason: f.path,
        );
      }
    }
  });

  test('links open only in one place, and the app never dials or messages', () {
    for (final f in files) {
      final text = code(f);
      final isOpener = f.path.endsWith('gym_requests_providers.dart');
      expect(
        text.contains('launchUrl'),
        isOpener,
        reason: '${f.path}: launchUrl',
      );
      for (final banned in ['tel:', 'wa.me', 'sms:', 'mailto:', 'whatsapp']) {
        expect(text, isNot(contains(banned)), reason: '${f.path}: $banned');
      }
    }
  });
}
