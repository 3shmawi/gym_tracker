import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

/// Static guards for the backend (docs/security.md → "Rules for new code").
/// The real proof is pgTAP in `supabase/tests/` and the Deno tests next to the
/// Edge Function; these keep a later migration or function from quietly
/// dropping the rules they rely on.
void main() {
  final migrations =
      Directory('supabase/migrations')
          .listSync()
          .whereType<File>()
          .where((f) => f.path.endsWith('.sql'))
          .toList()
        ..sort((a, b) => a.path.compareTo(b.path));
  final sql = migrations.map((f) => f.readAsStringSync()).join('\n');

  // Created before the gym tables; anyone may read it by design.
  const publicReadTables = {'app_versions'};

  final tables = RegExp(r'create table (?:if not exists )?public\.(\w+)')
      .allMatches(sql)
      .map((m) => m.group(1)!)
      .toSet();

  test('there are migrations for the tables this test knows about', () {
    expect(
      tables,
      containsAll([
        'gyms',
        'people',
        'memberships',
        'invites',
        'invite_attempts',
        'plans',
      ]),
    );
  });

  // The Supabase CLI keys a migration by the number before the first `_`.
  // Two files with one number: `db push` takes one as already applied and
  // skips it (seen 2026-12-07: two 0029 files from parallel PRs).
  test('every migration has its own number', () {
    final seen = <String, String>{};
    for (final file in migrations) {
      final name = file.uri.pathSegments.last;
      final number = name.split('_').first;
      expect(
        seen[number],
        isNull,
        reason: '$name and ${seen[number]} share $number: renumber the new one',
      );
      seen[number] = name;
    }
  });

  test('every table has RLS enabled', () {
    for (final table in tables) {
      expect(
        sql,
        contains('alter table public.$table enable row level security'),
        reason: '$table needs RLS',
      );
    }
  });

  test('every table has its pgTAP file', () {
    final tests = Directory('supabase/tests')
        .listSync()
        .whereType<File>()
        .map((f) => f.uri.pathSegments.last)
        .toList();
    for (final table in tables) {
      expect(
        tests.any((t) => t.startsWith('${table}_')),
        isTrue,
        reason: 'supabase/tests/${table}_rls.test.sql is missing',
      );
    }
  });

  test('anon and authenticated lose their default grants on every table', () {
    for (final table in tables.difference(publicReadTables)) {
      expect(
        sql,
        contains('revoke all on table public.$table from anon, authenticated'),
        reason: '$table keeps the default grants',
      );
    }
  });

  test('a security definer function pins its search_path', () {
    final functions = RegExp(
      r'create function ([\w.]+)\(.*?(?=create function |\Z)',
      dotAll: true,
    ).allMatches(sql);
    var definers = 0;
    for (final f in functions) {
      final body = f.group(0)!;
      if (!body.contains('security definer')) continue;
      definers++;
      expect(
        body,
        contains("set search_path = ''"),
        reason: '${f.group(1)} is security definer without a fixed search_path',
      );
    }
    expect(definers, greaterThan(10));
  });

  test('public functions that act as the table owner are closed to anon', () {
    final names = RegExp(r'create function (public\.\w+)\(')
        .allMatches(sql)
        .map((m) => m.group(1)!);
    final revokes = RegExp('revoke all on function[^;]*;')
        .allMatches(sql)
        .map((m) => m.group(0)!)
        .toList();
    for (final name in names) {
      expect(
        revokes.any((r) => r.contains('$name(') && r.contains('anon')),
        isTrue,
        reason: '$name must revoke execute from anon',
      );
    }
  });

  test(
    'the invite pepper is generated inside Postgres, never written down',
    () {
      final calls = RegExp(r'vault\.create_secret\(\s*([^,]+),');
      for (final m in calls.allMatches(sql)) {
        expect(
          m.group(1),
          contains('gen_random_bytes'),
          reason: 'a Vault secret in a migration must be random, not literal',
        );
      }
      // Only a hash is stored, and the code column does not exist.
      expect(sql, contains('code_hmac bytea not null unique'));
      expect(
        RegExp(r'\bcode text\b').hasMatch(
          sql.substring(
            sql.indexOf('create table public.invites'),
            sql.indexOf('alter table public.invites enable'),
          ),
        ),
        isFalse,
      );
    },
  );

  for (final name in ['redeem_invite', 'delete-account']) {
    group('Edge Function $name', () {
      final dir = Directory('supabase/functions/$name');
      // Its own files and the shared ones it imports.
      final sources =
          [
                ...dir.listSync().whereType<File>(),
                ...Directory('supabase/functions/_shared')
                    .listSync()
                    .whereType<File>(),
              ]
              .where(
                (f) => f.path.endsWith('.ts') && !f.path.endsWith('.test.ts'),
              )
              .toList();

      test('is deployed with JWT verification on', () {
        final config = File('supabase/config.toml').readAsStringSync();
        expect(
          config,
          matches(RegExp('\\[functions\\.$name\\][^\\[]*verify_jwt = true')),
        );
      });

      test('logs no request data, headers or tokens', () {
        for (final file in sources) {
          final text = file.readAsStringSync();
          expect(
            RegExp(r'console\.(log|info|debug|warn|trace|dir)').hasMatch(text),
            isFalse,
            reason: '${file.path} writes to the log',
          );
          // The only log lines are fixed texts plus a database error code.
          for (final m in RegExp(
            r'console\.error\(([^)]*)\)',
          ).allMatches(text)) {
            expect(
              m.group(1),
              isNot(matches(RegExp(r'\b(req|body|headers|code|token|ip)\b'))),
              reason: 'console.error must not print request data',
            );
          }
        }
      });

      test('reads no secret itself and does not widen access', () {
        for (final file in sources) {
          final text = file.readAsStringSync();
          expect(text, isNot(contains('Deno.env')), reason: file.path);
          expect(text, isNot(contains('Access-Control-Allow-Origin')));
          expect(text, isNot(contains('service_role')), reason: file.path);
        }
      });

      test('keeps its dependencies pinned and locked', () {
        final deno = File('${dir.path}/deno.json').readAsStringSync();
        expect(deno, matches(RegExp(r'npm:@supabase/server@\d+\.\d+\.\d+"')));
        expect(deno, matches(RegExp(r'jsr:@std/assert@\d+\.\d+\.\d+"')));
        expect(File('${dir.path}/deno.lock').existsSync(), isTrue);
      });
    });
  }

  // review_sign_in is public on purpose (verify_jwt = false: it runs before
  // any session exists), so it gets its own guards instead of the JWT ones.
  group('Edge Function review_sign_in', () {
    final dir = Directory('supabase/functions/review_sign_in');
    final sources =
        [
              ...dir.listSync().whereType<File>(),
              ...Directory('supabase/functions/_shared')
                  .listSync()
                  .whereType<File>(),
            ]
            .where(
              (f) => f.path.endsWith('.ts') && !f.path.endsWith('.test.ts'),
            )
            .toList();

    test('is public by design and registered in config.toml', () {
      final config = File('supabase/config.toml').readAsStringSync();
      expect(
        config,
        matches(
          RegExp(r'\[functions\.review_sign_in\][^\[]*verify_jwt = false'),
        ),
      );
    });

    test('logs only fixed result words, never request data', () {
      const words = 'ok|wrong|off|throttled|invalid|error';
      for (final file in sources) {
        final text = file.readAsStringSync();
        expect(
          RegExp(r'console\.(info|debug|warn|trace|dir|error)').hasMatch(text),
          isFalse,
          reason: '${file.path} writes to the log',
        );
        for (final m in RegExp(r'console\.log\(([^)]*)\)').allMatches(text)) {
          expect(
            m.group(1),
            matches(RegExp('^(word|"($words)")\$')),
            reason: '${file.path}: console.log must print a result word only',
          );
        }
      }
    });

    test('reads no secret itself and does not widen access', () {
      for (final file in sources) {
        final text = file.readAsStringSync();
        expect(text, isNot(contains('Deno.env')), reason: file.path);
        expect(text, isNot(contains('Access-Control-Allow-Origin')));
        expect(text, isNot(contains('service_role')), reason: file.path);
      }
    });

    test('only the database match can reach the session minting', () {
      final handler = File('${dir.path}/handler.ts').readAsStringSync();
      expect(RegExp(r'deps\.mint\(').allMatches(handler).length, 1);
      expect(handler, contains('case "ok":'));
    });

    test('keeps its dependencies pinned and locked', () {
      final deno = File('${dir.path}/deno.json').readAsStringSync();
      expect(deno, matches(RegExp(r'npm:@supabase/server@\d+\.\d+\.\d+"')));
      expect(deno, matches(RegExp(r'jsr:@std/assert@\d+\.\d+\.\d+"')));
      expect(File('${dir.path}/deno.lock').existsSync(), isTrue);
    });
  });

  test('the review sign-in tables only open to the secret-key functions', () {
    final migration = File('supabase/migrations/0034_review_sign_in.sql')
        .readAsStringSync();
    expect(tables, containsAll(['review_sign_in', 'review_sign_in_attempts']));
    expect(migration, isNot(contains('create policy')));
    expect(
      migration,
      contains(
        'grant execute on function public.review_sign_in_start(text),\n'
        '  public.review_sign_in_check(text, text, text) to service_role;',
      ),
    );
    // The code itself is never a column: only its HMAC.
    expect(RegExp(r'\bcode text\b').hasMatch(migration), isFalse);
  });

  // owner_api is public too (verify_jwt = false): a console session is not a
  // Supabase session. docs/security.md → "Owner console".
  group('Edge Function owner_api', () {
    final dir = Directory('supabase/functions/owner_api');
    // Its own files and the two shared ones it imports.
    final sources = [
      ...dir.listSync().whereType<File>().where(
        (f) => f.path.endsWith('.ts') && !f.path.endsWith('.test.ts'),
      ),
      File('supabase/functions/_shared/read_json_body.ts'),
      File('supabase/functions/_shared/read_body_bytes.ts'),
    ];
    String all() => sources.map((f) => f.readAsStringSync()).join('\n');
    final migration = [
      '0073_owner_console_sign_in.sql',
      '0074_owner_console_audit.sql',
      '0075_owner_console_limits.sql',
      '0076_owner_console_gyms.sql',
      '0078_owner_console_add_gym.sql',
    ].map((f) => File('supabase/migrations/$f').readAsStringSync()).join('\n');

    test('is public by design and registered in config.toml', () {
      final config = File('supabase/config.toml').readAsStringSync();
      expect(
        config,
        matches(RegExp(r'\[functions\.owner_api\][^\[]*verify_jwt = false')),
      );
    });

    test('logs only fixed words, never request data', () {
      const words =
          'ok|refused|throttled|invalid|no_session|blocked|error|mail_failed';
      for (final file in sources) {
        final text = file.readAsStringSync();
        expect(
          RegExp(r'console\.(info|debug|warn|trace|dir|error)').hasMatch(text),
          isFalse,
          reason: '${file.path} writes to the log',
        );
        for (final m in RegExp(r'console\.log\(([^)]*)\)').allMatches(text)) {
          expect(
            m.group(1),
            matches(RegExp('^(word|"($words)")\$')),
            reason: '${file.path}: console.log must print a fixed word only',
          );
        }
      }
    });

    test('only index.ts reads the environment, and only four names', () {
      for (final file in sources) {
        if (file.path.endsWith('index.ts')) continue;
        expect(
          file.readAsStringSync(),
          isNot(contains('Deno.env')),
          reason: file.path,
        );
      }
      final index = File('${dir.path}/index.ts').readAsStringSync();
      final names = RegExp(r'Deno\.env\.get\("(\w+)"\)')
          .allMatches(index)
          .toList();
      expect(names.length, 'Deno.env'.allMatches(index).length);
      expect(names.map((m) => m.group(1)).toSet(), {
        'OWNER_API_ENABLED',
        'OWNER_MAIL_KEY',
        'OWNER_MAIL_FROM',
        'DESK_ADMIN_TOKEN',
      });
    });

    test('answers one origin only and never reads a Supabase login', () {
      final text = all();
      expect(
        RegExp(r'https://[\w.-]+\.pages\.dev')
            .allMatches(text)
            .map((m) => m.group(0))
            .toSet(),
        {'https://azm-owner.pages.dev'},
      );
      expect(text, isNot(contains('"*"')));
      expect(text, isNot(contains("'*'")));
      expect(text, isNot(contains('_shared/cors.ts')));
      expect(text, isNot(contains('service_role')));
      expect(
        text,
        isNot(matches(RegExp('["\']authorization["\']', caseSensitive: false))),
      );
    });

    test('keeps its dependencies pinned and locked', () {
      final deno = File('${dir.path}/deno.json').readAsStringSync();
      expect(deno, matches(RegExp(r'npm:@supabase/server@\d+\.\d+\.\d+"')));
      expect(
        deno,
        matches(RegExp(r'npm:@simplewebauthn/server@\d+\.\d+\.\d+"')),
      );
      expect(deno, matches(RegExp(r'jsr:@std/assert@\d+\.\d+\.\d+"')));
      expect(File('${dir.path}/deno.lock').existsSync(), isTrue);
    });

    test('its database functions open to the secret key only', () {
      final code = migration
          .split('\n')
          .where((line) => !line.trimLeft().startsWith('--'))
          .join('\n');
      expect(code, isNot(contains('create policy')));
      final grants = RegExp(r'\bgrant\b[^;]*;').allMatches(code).toList();
      expect(grants, isNotEmpty);
      for (final grant in grants) {
        expect(grant.group(0), contains('to service_role'));
        expect(grant.group(0), isNot(contains('anon')));
        expect(grant.group(0), isNot(contains('authenticated')));
      }
    });

    test('calls only the public owner_console functions', () {
      final text = all();
      final called = RegExp('"(owner_[a-z_]+)"')
          .allMatches(text)
          .map((m) => m.group(1)!)
          .toSet();
      expect(called, isNotEmpty);
      // Making a code and lifting a block are for the SQL editor alone.
      for (final name in called) {
        expect(name, startsWith('owner_console_'));
        expect(migration, contains('create function public.$name('));
      }
    });

    test('the deploy turns the console off before anything can fail', () {
      final workflow = File('.github/workflows/supabase.yml')
          .readAsStringSync();
      final off = workflow.indexOf('- name: Turn the owner console off\n');
      final push = workflow.indexOf('- name: Push migrations\n');
      expect(off, isNonNegative);
      expect(off, lessThan(push));
      final step = workflow.substring(off, push);
      expect(
        step,
        contains(
          "if: steps.ref.outputs.ready == 'true' && "
          "vars.OWNER_API_ENABLED != 'true'\n",
        ),
      );
      expect(
        step,
        contains('run: supabase secrets set OWNER_API_ENABLED=false '),
      );
    });

    test('a bad mail value fails the deploy only after the switch is set', () {
      final workflow = File('.github/workflows/supabase.yml')
          .readAsStringSync();
      final start = workflow.indexOf('- name: Set the owner console keys\n');
      final step = workflow.substring(start);
      // The last step: its failure stops no other key.
      expect(start, isNonNegative);
      expect('- name: '.allMatches(step), hasLength(1));
      final set = step.indexOf('supabase secrets set --env-file');
      expect(set, isNonNegative);
      expect('exit 1'.allMatches(step), hasLength(1));
      expect(step.indexOf('exit 1'), greaterThan(set));
    });

    test('the hourly run fails when the console is on and cannot send', () {
      final workflow = File('.github/workflows/owner-mail.yml')
          .readAsStringSync();
      // Each of these branches ends the run with an error.
      for (final condition in [
        r'if [ -z "$ENV_PROD_JSON" ] || [ -z "$DESK_ADMIN_TOKEN" ]; then',
        r'if [ -z "$url" ]; then',
        '404)',
        r'if [ "$mail" != ready ]; then',
        r'if [ "${failed:-0}" -gt 0 ]; then',
        '*)',
      ]) {
        final start = workflow.indexOf(condition);
        expect(start, isNonNegative, reason: condition);
        final end = workflow.indexOf(RegExp(r'\n +(fi|;;)\n'), start);
        expect(
          workflow.substring(start, end),
          allOf(contains('::error::'), contains('exit 1')),
          reason: condition,
        );
      }
      expect(workflow, contains(r'if [ "$OWNER_API_ENABLED" != true ]; then'));
    });

    test('has a text for every kind of email', () {
      final check = RegExp(r'kind text not null check \(kind in \(([^)]*)\)')
          .firstMatch(migration)!
          .group(1)!;
      final mail = File('${dir.path}/mail.ts').readAsStringSync();
      final list = RegExp(r'MAIL_KINDS = \[([^\]]*)\]')
          .firstMatch(mail)!
          .group(1)!;
      Set<String?> words(String text, String quote) =>
          RegExp('$quote([a-z_]+)$quote')
              .allMatches(text)
              .map((m) => m.group(1))
              .toSet();
      expect(words(list, '"'), words(check, "'"));
    });
  });

  test('invite cards and function secrets cannot be committed by accident', () {
    final ignore = File('.gitignore').readAsStringSync();
    expect(ignore, contains('invites-*.pdf'));
    expect(ignore, contains('supabase/functions/.env'));
  });
}
