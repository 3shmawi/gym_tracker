import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

/// Azm Desk (dashboard/src-tauri/, docs/features/desk.md) is a Tauri 2 shell
/// of the dashboard. These checks pin the rules that keep it small and safe:
/// - a strict CSP, a frozen prototype, no global Tauri object, NSIS only;
/// - the window may only use `core:default`: the database and the secrets
///   are our own commands (src/db.rs, src/secrets.rs); no SQL plugin, shell,
///   or http plugin; the updater plugin is used from Rust only (update.rs);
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

  test('no shell or http plugin, the updater is pinned and Rust-only, and '
      'every crate is pinned', () {
    final toml = read('$tauriDir/Cargo.toml');
    for (final plugin in [
      'tauri-plugin-sql',
      'tauri-plugin-shell',
      'tauri-plugin-http',
    ]) {
      expect(toml, isNot(contains(plugin)), reason: plugin);
    }
    expect(
      toml,
      matches(
        RegExp(
          r'^tauri-plugin-updater\s*=\s*\{[^}]*version\s*=\s*"=2\.14\.1"',
          multiLine: true,
        ),
      ),
    );
    // The window has no updater API: no JS package, no capability.
    expect(read('dashboard/package.json'), isNot(contains('plugin-updater')));
    // The feed is called by our own code and the plugin is handed the answer
    // with no headers: the desk key never reaches the download host.
    final update = read('$tauriDir/src/update.rs');
    expect(update, contains('restore_update'));
    // Headers are set only on our own feed call, never on the plugin.
    final code = update.split('#[cfg(test)]').first;
    expect(code, isNot(contains('.headers(')));
    for (final line in code.split('\n').where((l) => l.contains('.header('))) {
      expect(line, anyOf(contains('x-desk-key'), contains('content-type')));
    }
    expect(update, isNot(contains('println!')));
    expect(update, isNot(contains('eprintln!')));
    final sections = RegExp(
      r'^\[(?:build-|target\..+\.)?dependencies\]\n((?:(?!\[).*\n?)*)',
      multiLine: true,
    ).allMatches(toml);
    expect(sections, isNotEmpty);
    for (final section in sections) {
      for (final line in section[1]!.split('\n')) {
        if (line.trim().isEmpty || line.trim().startsWith('#')) continue;
        final version = RegExp(
          r'^[\w-]+\s*=\s*(?:\{[^}]*version\s*=\s*)?"([^"]+)"',
        ).firstMatch(line.trim());
        expect(version, isNotNull, reason: line);
        expect(version![1], startsWith('='), reason: line);
      }
    }
  });

  test('open_whatsapp is our own command: windows-sys pinned, no opener '
      'plugin, the capability stays core:default', () {
    final toml = read('$tauriDir/Cargo.toml');
    expect(
      toml,
      matches(
        RegExp(
          r'^windows-sys\s*=\s*\{[^}]*version\s*=\s*"=0\.101\.0"',
          multiLine: true,
        ),
      ),
    );
    for (final plugin in ['tauri-plugin-opener', 'tauri-plugin-shell']) {
      expect(toml, isNot(contains(plugin)), reason: plugin);
    }
    expect(read('dashboard/package.json'), isNot(contains('plugin-opener')));
    final rs = read('$tauriDir/src/whatsapp.rs');
    expect(rs, contains('ShellExecuteW'));
    expect(rs, contains('#[cfg(windows)]'));
    expect(rs, isNot(contains('println!')));
    expect(rs, isNot(contains('eprintln!')));
    expect(rs, isNot(contains('log::')));
    expect(read('$tauriDir/src/lib.rs'), contains('whatsapp::open_whatsapp'));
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
    final plugins = RegExp(r'tauri_plugin_\w+')
        .allMatches(lib)
        .map((m) => m[0]);
    expect(plugins.toSet(), {'tauri_plugin_updater'});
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
    expect(db, contains('PRAGMA query_only = ON'));
    expect(toml, matches(RegExp(r'^sha2\s*=\s*"=', multiLine: true)));
  });

  test('the only plugin config is the updater: a public key, signed '
      'versions, no endpoints, no downgrades, nothing dangerous', () {
    // docs/designs/desk_releases.md: the installers are signed and the
    // public key is committed. The feed URL is per build (the generated
    // desk.gen.conf.json, dashboard/build/deskConfig.ts), never committed.
    final plugins = config['plugins'] as Map<String, dynamic>;
    expect(plugins.keys, ['updater']);
    final updater = plugins['updater'] as Map<String, dynamic>;
    expect(updater['pubkey'], isA<String>());
    final pubkey = (updater['pubkey'] as String).trim();
    expect(pubkey, isNotEmpty);
    // base64 of the minisign public key file: a comment line, then
    // base64('Ed' + key id + 32 key bytes). Until the owner sets the real key
    // (docs/release.md -> "Desk releases", step 6) it is the marked
    // placeholder, which the release workflow reports and does not ship.
    final text = utf8.decode(base64.decode(pubkey));
    expect(text, startsWith('untrusted comment:'));
    if (!text.contains('AZM-PLACEHOLDER')) {
      final key = base64.decode(text.split('\n')[1]);
      expect(key.length, 42);
      expect(utf8.decode(key.sublist(0, 2)), 'Ed');
    }
    expect(updater['requireSignedVersion'], isTrue);
    expect(
      (updater['windows'] as Map<String, dynamic>)['installMode'],
      'passive',
    );
    expect(updater.containsKey('endpoints'), isFalse);
    expect(updater.containsKey('allowDowngrades'), isFalse);
    expect(updater.keys.where((k) => k.startsWith('dangerous')), isEmpty);
    expect(updater.keys.toSet(), {'pubkey', 'requireSignedVersion', 'windows'});
    final bundle = config['bundle'] as Map<String, dynamic>;
    // Signing is a separate job: the build job never makes updater artifacts.
    expect(bundle['createUpdaterArtifacts'] ?? false, isFalse);
  });

  test('backups: sealed with an authenticated header, keys stay in Rust, '
      'the webview names no path', () {
    final backup = read('$tauriDir/src/backup.rs');
    expect(backup, contains('aad'));
    expect(backup, contains(r'^\d{13}\.azmbak$'));
    expect(backup, contains('XChaCha20Poly1305'));
    expect(backup, contains('decrypt_failed'));
    expect(backup, contains('MAX_PLAIN_BYTES'));
    final lib = read('$tauriDir/src/lib.rs');
    for (final command in [
      'backup_snapshot_make',
      'backup_take',
      'backup_restore_snapshot',
      'backup_local_make',
      'backup_local_list',
      'backup_local_restore',
    ]) {
      expect(lib, contains('backup::$command'), reason: command);
    }
    // The restore command takes a validated name, never a path.
    final restore = RegExp(r'pub async fn backup_local_restore\((?:.|\n)*?\n\}')
        .firstMatch(backup)!;
    expect(restore[0], contains('valid_name'));
    expect(restore[0], contains('name: String'));
    expect(restore[0], isNot(contains('PathBuf')));
    // No backup command hands a key or a path to the webview.
    expect(backup, isNot(contains('pub fn backup_keys')));
    final toml = read('$tauriDir/Cargo.toml');
    for (final crate in ['zstd', 'chacha20poly1305', 'getrandom', 'base64']) {
      final pinned = RegExp(
        '^$crate\\s*=\\s*(\\{[^}]*version\\s*=\\s*)?"=',
        multiLine: true,
      );
      expect(toml, matches(pinned), reason: crate);
    }
  });

  test('staff PINs: Argon2id in Rust, 6 ASCII digits, the webview is '
      'locked out of staff_pins', () {
    final toml = read('$tauriDir/Cargo.toml');
    expect(toml, matches(RegExp(r'^argon2\s*=\s*"=', multiLine: true)));
    final pin = read('$tauriDir/src/pin.rs');
    expect(pin, contains('Argon2id'));
    expect(pin, contains('pin.len() == 6'));
    expect(pin, contains('is_ascii_digit'));
    expect(pin, contains('19_456'));
    final db = read('$tauriDir/src/db.rs');
    expect(db, contains('forbidden_table'));
    expect(db, contains('fn forbidden'));
    final lib = read('$tauriDir/src/lib.rs');
    for (final command in [
      'pin_set',
      'pin_verify',
      'pin_has',
      'pin_clear',
      'db_integrity_check',
    ]) {
      expect(lib, contains('pin::$command'), reason: command);
    }
    final migration = read('$tauriDir/migrations/0003_staff_pins_lock.sql');
    expect(migration, contains('lock_level'));
  });

  test('the retention workflow is read-only, masks its token and the admin '
      'route is off without one', () {
    final workflow = read('.github/workflows/desk-retention.yml');
    expect(workflow, contains('permissions:\n  contents: read'));
    expect(workflow, contains('issues: write'));
    expect(workflow, isNot(contains('actions/checkout')));
    expect(workflow, contains(r'::add-mask::$DESK_ADMIN_TOKEN'));
    expect(workflow, isNot(contains(r'${{ secrets.DESK_ADMIN_TOKEN }}"')));
    final handler = read('supabase/functions/desk_api/handler.ts');
    expect(handler, contains('ADMIN_TOKEN_MIN = 32'));
    expect(handler, contains('forbidden_origin'));
    final deploy = read('.github/workflows/supabase.yml');
    expect(deploy, contains('scripts/mask_secrets.sh'));
    expect(deploy, contains('umask 077'));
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
