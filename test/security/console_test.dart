import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

/// The owner console (console/, docs/features/owner_console.md) is a private
/// site of its own. These checks pin what keeps it apart and quiet:
/// - no other build links to it or names its function;
/// - nothing is stored but language and theme; no HTML injection, no logging;
/// - a CSP that reaches one Edge Function, with Trusted Types;
/// - one origin, the same as the server's;
/// - no invisible direction characters ("Trojan Source", CVE-2021-42574).
/// The built files are checked in CI by console/scripts/check_dist.mjs.
void main() {
  String read(String path) => File(path).readAsStringSync();
  String unix(String path) => path.replaceAll(r'\', '/');

  const built = {
    'node_modules',
    'dist',
    'dist-desk',
    'target',
    'gen',
    'build',
    '.gradle',
    'Pods',
    'ephemeral',
    '.symlinks',
  };

  /// Text files under [dir], leaving out what a build or an install made.
  Iterable<File> sources(String dir, {Set<String> skip = built}) sync* {
    for (final entry in Directory(dir).listSync(followLinks: false)) {
      final name = entry.uri.pathSegments.lastWhere((s) => s.isNotEmpty);
      if (entry is Directory && !skip.contains(name)) {
        yield* sources(entry.path, skip: skip);
      } else if (entry is File &&
          RegExp(
            r'\.(ts|tsx|mjs|js|json|css|html|dart|arb|yaml|xml|plist|kt|kts'
            r'|swift|gradle|rs|toml|entitlements|txt|md)$'
            r'|_headers$|_redirects$',
          ).hasMatch(name)) {
        yield entry;
      }
    }
  }

  test('no other app, site or build names the console', () {
    final names = RegExp('azm-owner|AZM_OWNER_CONSOLE|owner_api');
    for (final dir in [
      'website',
      'lib',
      'dashboard',
      'android',
      'ios',
      'macos',
      'windows',
      'linux',
      'web',
    ]) {
      if (!Directory(dir).existsSync()) continue;
      for (final file in sources(dir)) {
        final path = unix(file.path);
        // The dashboard's build check is what looks for these names.
        if (path == 'dashboard/scripts/check_dist.mjs') continue;
        expect(names.hasMatch(file.readAsStringSync()), isFalse, reason: path);
      }
    }
    expect(
      read('dashboard/scripts/check_dist.mjs'),
      contains('AZM_OWNER_CONSOLE|azm-owner'),
    );
  });

  test('stores only language and theme, injects no HTML, logs nothing', () {
    for (final file in sources('console/src')) {
      final path = unix(file.path);
      final text = file.readAsStringSync();
      for (final banned in [
        'sessionStorage',
        'indexedDB',
        '.cookie',
        'innerHTML',
        'outerHTML',
        'insertAdjacentHTML',
        'dangerouslySetInnerHTML',
        'eval(',
        'window.console',
        'globalThis.console',
        'serviceWorker',
        'dashboard/',
        'supabase/functions',
      ]) {
        // Comments may name where a rule comes from.
        final code = text
            .split('\n')
            .where((l) => !RegExp(r'^\s*(//|/\*|\*)').hasMatch(l))
            .join('\n');
        expect(code, isNot(contains(banned)), reason: '$path: $banned');
      }
      expect(
        text,
        isNot(matches(RegExp(r'(?<![\w.])console\.\w'))),
        reason: '$path writes to the log',
      );
      if (path != 'console/src/core/prefs.ts') {
        expect(text, isNot(contains('localStorage')), reason: path);
      }
    }
  });

  test('depends on the two packages it needs and no more', () {
    final package = read('console/package.json');
    final dependencies = RegExp(r'"dependencies": \{([^}]*)\}')
        .firstMatch(package)![1]!;
    expect(
      RegExp('"([^"]+)":').allMatches(dependencies).map((m) => m[1]).toSet(),
      {'@simplewebauthn/browser', 'preact'},
    );
    expect(dependencies, contains('"@simplewebauthn/browser": "14.2.0"'));
  });

  test('the CSP reaches one function and uses Trusted Types', () {
    final headers = read('console/build/headers.ts');
    for (final rule in [
      "default-src 'none'",
      "script-src 'self'",
      "style-src 'self'",
      "img-src 'self'",
      "font-src 'self'",
      r'connect-src ${apiBase(supabaseUrl)}',
      "object-src 'none'",
      "base-uri 'none'",
      "form-action 'none'",
      "frame-ancestors 'none'",
      "frame-src 'none'",
      "worker-src 'none'",
      "manifest-src 'none'",
      "require-trusted-types-for 'script'",
      "trusted-types 'none'",
      'upgrade-insecure-requests',
      'Strict-Transport-Security: max-age=31536000',
      '! Access-Control-Allow-Origin',
      'publickey-credentials-get=(self)',
      'publickey-credentials-create=(self)',
    ]) {
      expect(headers, contains(rule), reason: rule);
    }
    for (final loose in ['unsafe-', 'data:', 'blob:', 'sentry']) {
      expect(headers, isNot(contains(loose)), reason: loose);
    }
    expect(
      read('console/src/core/config.ts'),
      contains(r'`${supabaseUrl}/functions/v1/owner_api/`'),
    );
    final html = read('console/index.html');
    expect(html, contains('noindex, nofollow'));
    expect(html, contains('<meta name="referrer" content="no-referrer">'));
    expect(html, isNot(contains('<style')));
  });

  test("the console's origin is the server's", () {
    String origin(String path) =>
        RegExp("ORIGIN = [\"'](https://[^\"']+)[\"'];")
            .firstMatch(read(path))![1]!;
    expect(
      origin('console/src/core/origin.ts'),
      origin('supabase/functions/owner_api/handler.ts'),
    );
  });

  test('only one public value configures it, and env files stay out', () {
    final keys = RegExp(
      '^([A-Z_]+)=',
      multiLine: true,
    ).allMatches(read('console/.env.example')).map((m) => m.group(1));
    expect(keys, ['VITE_SUPABASE_URL']);
    final ignore = read('console/.gitignore');
    for (final entry in [
      '.env',
      '.env.*',
      'node_modules/',
      'dist/',
      'shots/',
    ]) {
      expect(ignore, contains(entry), reason: '$entry must be ignored');
    }
  });

  test('no invisible direction characters in the console source', () {
    final hidden = RegExp(
      '[\u061C\u200B-\u200F\u202A-\u202E\u2060\u2066-\u2069\uFEFF]',
    );
    final files = sources(
      'console',
      skip: {
        'node_modules',
        'dist',
        '.build',
        'shots',
        'test-results',
        'playwright-report',
      },
    );
    var checked = 0;
    for (final file in files) {
      if (file.path.endsWith('.txt')) continue;
      checked++;
      expect(
        hidden.hasMatch(file.readAsStringSync()),
        isFalse,
        reason: '${file.path} has an invisible direction character',
      );
    }
    expect(checked, greaterThan(30));
  });
}
