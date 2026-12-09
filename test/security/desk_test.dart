import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

/// Azm Desk (dashboard/src-tauri/, docs/features/desk.md) is a Tauri 2 shell
/// of the dashboard. These checks pin the rules that keep it small and safe:
/// - a strict CSP, a frozen prototype, no global Tauri object, NSIS only;
/// - the window may only use `core:default`: the database and the secrets
///   are our own commands (src/db.rs, src/secrets.rs); no SQL plugin, shell,
///   updater or http plugin, no remote URLs;
/// - every Rust dependency is pinned to an exact version.
/// The built files are checked in CI by dashboard/scripts/check_dist.mjs
/// (--desk), and the binary by its --smoke mode.
void main() {
  const tauriDir = 'dashboard/src-tauri';

  String read(String path) => File(path).readAsStringSync();

  Map<String, dynamic> readJson(String path) =>
      jsonDecode(read(path)) as Map<String, dynamic>;

  final config = readJson('$tauriDir/tauri.conf.json');
  final app = config['app'] as Map<String, dynamic>;
  final security = app['security'] as Map<String, dynamic>;

  test('the desk CSP is strict', () {
    final csp = security['csp'] as String;
    expect(csp, contains("default-src 'self'"));
    expect(csp, isNot(contains('unsafe-')));
    expect(csp, isNot(contains('*')));
    final http = RegExp(r'http://[^\s;]*').allMatches(csp).map((m) => m[0]);
    expect(http.toSet(), {'http://ipc.localhost'});
    expect(csp, isNot(contains('https:')));
  });

  test('the prototype is frozen and there is no global Tauri object', () {
    expect(security['freezePrototype'], isTrue);
    expect(app['withGlobalTauri'] ?? false, isFalse);
  });

  test('the app is a Windows NSIS installer with its own identifier', () {
    final bundle = config['bundle'] as Map<String, dynamic>;
    expect(bundle['targets'], ['nsis']);
    expect(config['identifier'], 'com.mohager.azm.desk');
  });

  test('the main window may only use core:default', () {
    const allowed = {'core:default'};
    final files = Directory('$tauriDir/capabilities')
        .listSync()
        .whereType<File>()
        .where((f) => f.path.endsWith('.json'))
        .toList();
    expect(files, isNotEmpty);
    for (final file in files) {
      final capability = readJson(file.path);
      expect(capability.containsKey('remote'), isFalse, reason: file.path);
      final permissions = (capability['permissions'] as List).cast<Object>();
      for (final permission in permissions) {
        expect(allowed, contains(permission), reason: file.path);
      }
    }
  });

  test('no shell, updater or http plugin, and every crate is pinned', () {
    final toml = read('$tauriDir/Cargo.toml');
    for (final plugin in [
      'tauri-plugin-sql',
      'tauri-plugin-shell',
      'tauri-plugin-updater',
      'tauri-plugin-http',
    ]) {
      expect(toml, isNot(contains(plugin)), reason: plugin);
    }
    final sections = RegExp(
      r'^\[(?:build-)?dependencies\]\n((?:(?!\[).*\n?)*)',
      multiLine: true,
    ).allMatches(toml);
    expect(sections, isNotEmpty);
    for (final section in sections) {
      for (final line in section[1]!.split('\n')) {
        if (line.trim().isEmpty) continue;
        final version = RegExp(
          r'^[\w-]+\s*=\s*(?:\{[^}]*version\s*=\s*)?"([^"]+)"',
        ).firstMatch(line.trim());
        expect(version, isNotNull, reason: line);
        expect(version![1], startsWith('='), reason: line);
      }
    }
  });

  test('the database commands are read-only for queries and secrets are '
      'allow-listed', () {
    final db = read('$tauriDir/src/db.rs');
    expect(db, contains('read_only'));
    expect(db, contains('fn is_read_only'));
    final secrets = read('$tauriDir/src/secrets.rs');
    expect(secrets, contains('"desk_key", "backup_keys"'));
    expect(secrets, contains('unknown_secret'));
    final lib = read('$tauriDir/src/lib.rs');
    expect(lib, isNot(contains('tauri_plugin_')));
    final toml = read('$tauriDir/Cargo.toml');
    expect(toml, matches(RegExp(r'^keyring-core\s*=\s*"=', multiLine: true)));
    expect(
      toml,
      matches(
        RegExp(r'^windows-native-keyring-store\s*=\s*"=', multiLine: true),
      ),
    );
    // The generic `keyring` crate pulls the Linux Secret Service stack (zbus).
    expect(toml, isNot(matches(RegExp(r'^keyring\s*=', multiLine: true))));
    final db = read('$tauriDir/src/db.rs');
    expect(db, contains('PRAGMA query_only = ON'));
    expect(toml, matches(RegExp(r'^sha2\s*=\s*"=', multiLine: true)));
    expect(config.containsKey('plugins'), isFalse);
  });

  test('the desk CSP builder has no wildcard and no unsafe source', () {
    final lines = read('dashboard/build/deskCsp.ts').split('\n');
    final policy = lines.where((line) {
      final text = line.trimLeft();
      return text.startsWith('"') || text.startsWith('`');
    });
    expect(policy, isNotEmpty);
    for (final line in policy) {
      expect(line, isNot(contains('*')), reason: line);
      expect(line, isNot(contains('unsafe-')), reason: line);
    }
  });
}
