import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

/// The Azm Desk release pipeline (.github/workflows/desk-release.yml, spec
/// docs/designs/desk_releases.md, runbook docs/release.md -> "Desk releases").
/// The updater key is the one secret that can push code to every gym PC, so
/// these checks pin where it may exist: only the `sign` job, only through
/// `env:`, next to a lockfile of two packages and no install scripts. The
/// generic rules (pinned actions, no inline secrets, no `set -x`) are in
/// workflow_secrets_test.dart; zizmor runs on the file in CI.
void main() {
  String read(String path) => File(path).readAsStringSync();

  final workflow = read('.github/workflows/desk-release.yml');

  /// The file without comment-only lines (a comment may name a secret).
  final code = workflow
      .split('\n')
      .where((line) => !line.trimLeft().startsWith('#'))
      .join('\n');

  /// Job name -> its text (lines from `  name:` to the next job).
  Map<String, String> jobsOf(String text) {
    final lines = text.split('\n');
    final start = lines.indexOf('jobs:');
    if (start < 0) throw StateError('no jobs: section');
    final jobs = <String, StringBuffer>{};
    StringBuffer? current;
    for (final line in lines.skip(start + 1)) {
      final header = RegExp(r'^  ([a-z][\w-]*):\s*$').firstMatch(line);
      if (header != null) {
        current = jobs[header.group(1)!] = StringBuffer();
      }
      current?.writeln(line);
    }
    return {for (final e in jobs.entries) e.key: e.value.toString()};
  }

  /// A job's steps (each starts with `      - `).
  List<String> stepsOf(String job) {
    final steps = <StringBuffer>[];
    for (final line in job.split('\n')) {
      if (line.startsWith('      - ')) steps.add(StringBuffer());
      if (steps.isNotEmpty) steps.last.writeln(line);
    }
    return steps.map((s) => s.toString()).toList();
  }

  final jobs = jobsOf(code);

  test('four jobs: version, build, sign, publish', () {
    expect(jobs.keys, ['version', 'build', 'sign', 'publish']);
  });

  test('pull requests are a dry run: no sign, no publish, no secrets', () {
    expect(code, contains('on:\n  pull_request:'));
    expect(code, contains('  push:\n    branches: [main]'));
    expect(code, contains('workflow_dispatch:'));
    expect(code, isNot(contains('pull_request_target')));
    expect(code, isNot(contains('workflow_run')));
    const onlyMain =
        "github.event_name != 'pull_request' && github.ref == 'refs/heads/main'";
    expect(jobs['sign'], contains(onlyMain));
    expect(jobs['publish'], contains(onlyMain));
    // Nothing a PR run can reach reads a secret, an environment or writes.
    for (final name in ['version', 'build']) {
      expect(jobs[name], isNot(contains('secrets.')), reason: name);
      expect(jobs[name], isNot(contains('environment:')), reason: name);
    }
    // A PR never evaluates the real-config check, so it never uploads.
    final owner = stepsOf(jobs['version']!)
        .firstWhere((s) => s.contains('id: config'));
    expect(owner, contains("github.event_name != 'pull_request'"));
    expect(jobs['version'], contains("github.event_name == 'pull_request'"));
  });

  test('read-only by default; only publish may write', () {
    expect(code, contains('\npermissions:\n  contents: read\n'));
    expect(RegExp(r'contents:\s*write').allMatches(code), hasLength(1));
    expect(jobs['publish'], contains('contents: write'));
    expect(jobs['publish'], contains('actions: read'));
    for (final name in ['version', 'build', 'sign']) {
      expect(jobs[name], isNot(contains(': write')), reason: name);
    }
    expect(code, isNot(contains('id-token')));
    expect(code, isNot(contains('attestations')));
  });

  test('the updater key exists only in the sign job, only under env:', () {
    expect(code.replaceAll(jobs['sign']!, ''), isNot(contains('TAURI_')));
    for (final name in ['version', 'build', 'publish']) {
      expect(jobs[name], isNot(contains('TAURI_')), reason: name);
      expect(jobs[name], isNot(contains('secrets.')), reason: name);
      expect(jobs[name], isNot(contains('environment:')), reason: name);
    }
    final sign = jobs['sign']!;
    expect(sign, contains('environment: desk-release'));
    // Every use of a signing secret is a `NAME: ${{ secrets.NAME ... }}`
    // line in the `env:` block of a step.
    final uses = RegExp(r'^.*secrets\.TAURI_SIGNING_.*$', multiLine: true);
    for (final step in stepsOf(sign)) {
      for (final match in uses.allMatches(step)) {
        expect(
          match[0],
          matches(
            RegExp(
              r'^\s+(HAVE_)?(TAURI_SIGNING_PRIVATE_KEY(?:_PASSWORD)?|'
              r'HAVE_KEY|HAVE_PASSWORD): \$\{\{ secrets\.TAURI_SIGNING_'
              r"PRIVATE_KEY(?:_PASSWORD)? (?:!= '')?\s?\}\}$",
            ),
          ),
          reason: match[0],
        );
        expect(step, contains('    env:\n'), reason: step);
      }
    }
    // The steps that read the key: the presence check and the signing step.
    final withKey = stepsOf(sign).where((s) => s.contains('secrets.TAURI_'));
    expect(withKey, hasLength(2));
    expect(withKey.first, contains("!= ''"));
    expect(withKey.last, contains('tauri signer sign'));
    // The verification and the upload run with no secret at all.
    for (final step in stepsOf(sign)) {
      if (step.contains('desk_verify_sig.mjs') ||
          step.contains('upload-artifact')) {
        expect(step, isNot(contains('secrets.')), reason: step);
      }
    }
  });

  test('signing: own lockfile, no scripts, npm exec --no, no key on the '
      'command line', () {
    final sign = jobs['sign']!;
    expect(sign, contains('working-directory: dashboard/tools/desk-signer'));
    expect(sign, contains('npm ci --ignore-scripts'));
    final signStep = stepsOf(sign).firstWhere((s) => s.contains('signer sign'));
    expect(
      signStep,
      contains('working-directory: dashboard/tools/desk-signer'),
    );
    expect(signStep, contains('npm exec --no -- tauri signer sign'));
    expect(signStep, contains(r'--app-version "$VERSION"'));
    final command = signStep
        .split('\n')
        .firstWhere((l) => l.contains('signer'));
    for (final flag in RegExp(
      r'(?<=\s)-{1,2}[A-Za-z][\w-]*',
    ).allMatches(command)) {
      expect(flag[0], anyOf('--no', '--app-version'), reason: command);
    }
    expect(code, isNot(contains('--verbose')));
    expect(code, isNot(contains('--private-key')));
    // The key is never put in the environment file or written to a file.
    expect(jobs['sign'], isNot(contains('GITHUB_ENV')));
  });

  test('the verifier has no dependencies and runs after signing', () {
    final verifier = read('scripts/desk_verify_sig.mjs');
    final imports = RegExp(
      "^import .* from '([^']+)';",
      multiLine: true,
    ).allMatches(verifier).map((m) => m.group(1)!);
    expect(imports, isNotEmpty);
    for (final source in imports) {
      expect(source, startsWith('node:'));
    }
    final steps = stepsOf(jobs['sign']!);
    final signAt = steps.indexWhere((s) => s.contains('signer sign'));
    final verifyAt = steps.indexWhere((s) => s.contains('desk_verify_sig'));
    expect(signAt, isNonNegative);
    expect(verifyAt, greaterThan(signAt));
    expect(
      steps.indexWhere((s) => s.contains('upload-artifact')),
      greaterThan(verifyAt),
    );
  });

  test('the signer lockfile holds only the Tauri CLI, the same version as '
      'the dashboard, with a hash for every package', () {
    final signer = jsonDecode(
      read('dashboard/tools/desk-signer/package.json'),
    ) as Map<String, dynamic>;
    final dashboard =
        jsonDecode(read('dashboard/package.json')) as Map<String, dynamic>;
    final cli = (dashboard['devDependencies'] as Map)['@tauri-apps/cli'];
    expect(signer.containsKey('dependencies'), isFalse);
    expect(signer['devDependencies'], {'@tauri-apps/cli': cli});
    expect(cli, matches(RegExp(r'^\d+\.\d+\.\d+$')));
    final lock = jsonDecode(
      read('dashboard/tools/desk-signer/package-lock.json'),
    ) as Map<String, dynamic>;
    expect(lock['lockfileVersion'], 3);
    final packages = (lock['packages'] as Map<String, dynamic>)..remove('');
    expect(packages.keys, contains('node_modules/@tauri-apps/cli'));
    for (final entry in packages.entries) {
      expect(entry.key, startsWith('node_modules/@tauri-apps/cli'));
      final package = entry.value as Map<String, dynamic>;
      expect(package['integrity'], startsWith('sha512-'), reason: entry.key);
      expect(package['resolved'], startsWith('https://registry.npmjs.org/'));
    }
    final root = (lock['packages'] as Map)['node_modules/@tauri-apps/cli'];
    expect((root as Map)['version'], cli);
  });

  test('GitHub Releases: draft first, prerelease, never "Latest"', () {
    final calls = RegExp(
      r'^.*gh release (create|edit)\b.*$',
      multiLine: true,
    ).allMatches(code).map((m) => m[0]!).toList();
    expect(calls, hasLength(2));
    for (final call in calls) {
      expect(call, contains('--latest=false'), reason: call);
      expect(call, contains('--prerelease'), reason: call);
    }
    expect(
      calls.firstWhere((c) => c.contains('release create')),
      contains('--draft'),
    );
    expect(
      calls.firstWhere((c) => c.contains('release edit')),
      contains('--draft=false'),
    );
    expect(code, isNot(contains('--latest=true')));
    expect(
      code,
      isNot(matches(RegExp('gh release (delete|download).*--clobber'))),
    );
  });

  test('publish checks the repo is public and waits for the server deploy', () {
    final publish = jobs['publish']!;
    expect(publish, contains('--jq .visibility'));
    expect(publish, contains('gh run list --workflow supabase.yml'));
    expect(publish, contains(r'--commit "$SUPABASE_SHA"'));
    // The release is published only if the deploy succeeded.
    final order = [
      publish.indexOf('Server deploy first'),
      publish.indexOf('gh release create'),
    ];
    expect(order[0], isNonNegative);
    expect(order[1], greaterThan(order[0]));
  });

  test('no cache, no credentials on disk, pinned images and actions', () {
    expect(code, isNot(contains('actions/cache')));
    expect(
      code,
      isNot(matches(RegExp(r'^\s+cache(-dependency-path)?:', multiLine: true))),
    );
    final checkouts = RegExp('uses: actions/checkout@').allMatches(code).length;
    expect(checkouts, greaterThanOrEqualTo(4));
    expect(
      RegExp('persist-credentials: false').allMatches(code).length,
      checkouts,
    );
    final images = RegExp(r'runs-on: (\S+)').allMatches(code).map((m) => m[1]);
    expect(images.toSet(), {'ubuntu-24.04', 'windows-2025'});
    // Pinned to a commit, with the release it is in a comment.
    for (final line in code.split('\n').where((l) => l.contains('uses:'))) {
      expect(
        line,
        matches(RegExp(r'@[0-9a-f]{40} # v\d+\.\d+\.\d+$')),
        reason: line,
      );
    }
  });

  test('the build job has real config from variables and no secrets', () {
    final build = jobs['build']!;
    expect(build, contains('vars.DESK_SUPABASE_URL'));
    expect(build, contains('vars.DESK_SUPABASE_PUBLISHABLE_KEY'));
    expect(build, contains(r'^https://[a-z]{20}\.supabase\.co$'));
    expect(build, contains('sb_publishable_*'));
    expect(build, contains('AZM_DESK_VERSION'));
    expect(build, contains('--locked'));
    // Signing is the next job: the build never makes updater artifacts.
    expect(build, isNot(contains('createUpdaterArtifacts')));
    expect(build, contains('release verify-asset'));
    expect(build, contains('check_migrations.mjs'));
    expect(build, contains('--smoke-keep'));
    expect(build, contains('--smoke-upgrade'));
    expect(build, contains('retention-days: 1'));
  });

  test('missing owner setup is a notice, never a failure', () {
    final version = jobs['version']!;
    expect(version, contains('::notice title=Desk release not set up yet'));
    expect(version, contains('ready=false'));
    expect(version, isNot(contains('exit 1')));
    // Nothing is signed or published without it, and no artifact is made.
    expect(jobs['sign'], contains("needs.version.outputs.ready == 'true'"));
    expect(jobs['sign'], contains('::notice title=Desk release not signed'));
    expect(jobs['sign'], isNot(contains('exit 1')));
    expect(jobs['publish'], contains("needs.sign.outputs.signed == 'true'"));
    final upload = stepsOf(jobs['build']!)
        .firstWhere((s) => s.contains('upload-artifact'));
    expect(upload, contains("needs.version.outputs.ready == 'true'"));
  });

  test('update-selftest never appears outside a self-update test step', () {
    for (final step in jobs.values.expand(stepsOf)) {
      if (step.contains('update-selftest')) {
        expect(step, contains('Self-update test'));
      }
    }
    expect(
      read('dashboard/src-tauri/Cargo.toml'),
      isNot(contains('update-selftest')),
    );
  });

  test('Dependabot: updater-path packages never auto-merge, desk updates '
      'wait 7 days', () {
    final automerge = read('.github/workflows/dependabot-automerge.yml');
    for (final package in [
      'tauri',
      '@tauri-apps/',
      'reqwest',
      'rustls',
      'minisign',
    ]) {
      expect(automerge, contains(package), reason: package);
    }
    expect(automerge, contains('steps.meta.outputs.dependency-names'));
    expect(automerge, contains("steps.guard.outputs.manual != 'true'"));
    final dependabot = read('.github/dependabot.yml');
    final entries = dependabot
        .split(RegExp('^  - package-ecosystem: ', multiLine: true))
        .skip(1);
    final desk = <String>{};
    for (final entry in entries) {
      final directory = RegExp(r'directory: (\S+)').firstMatch(entry)![1]!;
      if (directory.startsWith('/dashboard')) {
        desk.add(directory);
        expect(
          entry,
          contains('cooldown:\n      default-days: 7'),
          reason: directory,
        );
      }
    }
    expect(desk, {
      '/dashboard',
      '/dashboard/src-tauri',
      '/dashboard/tools/desk-signer',
    });
  });

  test('the committed public key is the one the verifier reads', () {
    final config = jsonDecode(
      read('dashboard/src-tauri/tauri.conf.json'),
    ) as Map<String, dynamic>;
    final updater =
        (config['plugins'] as Map<String, dynamic>)['updater']
            as Map<String, dynamic>;
    expect(updater['pubkey'], isNotEmpty);
    final verifier = read('scripts/desk_verify_sig.mjs');
    expect(verifier, contains('plugins?.updater?.pubkey'));
  });
}
