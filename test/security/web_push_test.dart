import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

/// Web Push for the owner's alerts (W7, docs/designs/gym_desk.md §6.15 and
/// "W7 decisions (Web Push)"). The proof of behaviour is in pgTAP
/// (`supabase/tests/push_subscriptions_rls.test.sql`), the Deno tests of `desk_api`
/// and the dashboard's tests; these keep a later change from quietly widening
/// the CSP, giving the service worker more power, opening the sender's
/// functions to signed-in users, or loosening the push workflow.
void main() {
  String read(String path) => File(path).readAsStringSync();

  final migration = read('supabase/migrations/0043_push_subscriptions.sql');

  test('the CSP gains only worker-src and manifest-src for our own origin', () {
    final headers = read('dashboard/build/headers.ts');
    expect(headers, contains(""""worker-src 'self'","""));
    expect(headers, contains(""""manifest-src 'self'","""));
    // Everything that decides where data may go is as before.
    expect(headers, contains(r"connect-src 'self' ${supabaseUrl} ${ws}"));
    expect(headers, contains("script-src 'self'"));
    expect(headers, contains("default-src 'self'"));
    expect(headers, contains("frame-src 'none'"));
    expect(headers, isNot(contains('unsafe-')));
    // No other worker or manifest source, anywhere.
    final workerLines = headers
        .split('\n')
        .where((l) => l.contains('worker-src') || l.contains('manifest-src'));
    for (final line in workerLines) {
      expect(line, isNot(contains('http')), reason: line);
      expect(line, isNot(contains('*')), reason: line);
    }
  });

  test('the service worker has no imports, no eval, no remote URL and no '
      'fetch handler', () {
    final sw = read('dashboard/public/sw.js');
    expect(sw, isNot(contains('importScripts')));
    expect(sw, isNot(contains('eval(')));
    expect(sw, isNot(contains('new Function')));
    expect(sw, isNot(matches(RegExp('https?://'))));
    expect(sw, isNot(matches(RegExp(r'''addEventListener\(\s*['"]fetch'''))));
    expect(sw, isNot(contains('onfetch')));
    expect(sw, isNot(contains('caches')));
    expect(sw, isNot(matches(RegExp(r'\bimport\s*[({]'))));
    // A tap opens only a gym's own pages of this origin.
    expect(
      sw,
      contains(r'/^\/g\/[0-9a-f-]{36}(\/(alerts|requests|week|members))?$/'),
    );
  });

  test('the manifest has no remote URL', () {
    final manifest = read('dashboard/public/manifest.webmanifest');
    expect(manifest, isNot(matches(RegExp('https?://'))));
    expect(manifest, contains('"display": "standalone"'));
  });

  test('push_claim and push_result are for the service role only', () {
    for (final fn in [
      r'push_claim\(int\)',
      r'push_result\(uuid\[\], uuid\[\]\)',
    ]) {
      final grants = RegExp(
        'grant execute on function[^;]*$fn[^;]*to ([^;]+);',
        caseSensitive: false,
      ).allMatches(migration).toList();
      expect(grants, isNotEmpty, reason: fn);
      for (final g in grants) {
        expect(g.group(1)!.trim(), 'service_role', reason: fn);
      }
      expect(
        RegExp(
          'revoke all on function[^;]*$fn[^;]*from public, anon, '
          'authenticated;',
          caseSensitive: false,
        ).hasMatch(migration),
        isTrue,
        reason: '$fn must revoke from public, anon and authenticated',
      );
    }
  });

  test('the subscriptions table is closed: RLS on, no insert or update policy, '
      'no grants to anon', () {
    expect(
      migration,
      contains(
        'alter table public.push_subscriptions enable row level security;',
      ),
    );
    expect(
      migration,
      contains(
        'revoke all on table public.push_subscriptions from anon, '
        'authenticated;',
      ),
    );
    expect(
      migration,
      contains(
        'grant select, delete on table public.push_subscriptions to '
        'authenticated;',
      ),
    );
    final policies = RegExp(
      r'create policy \w+ on public\.push_subscriptions\s+for (\w+)',
    ).allMatches(migration).map((m) => m.group(1)).toSet();
    expect(policies, {'select', 'delete'});
  });

  test('a notification never carries a name or a reason', () {
    final claim = migration.substring(
      migration.indexOf('create function public.push_claim'),
      migration.indexOf('create function public.push_result'),
    );
    // The returned columns: no staff name, reason or refs.
    final returns = claim.substring(0, claim.indexOf('language sql'));
    for (final word in ['staff_name', 'reason', 'refs']) {
      expect(returns, isNot(contains(word)), reason: word);
    }
    for (final file in [
      'supabase/functions/_shared/push_text.ts',
      'supabase/functions/desk_api/push.ts',
    ]) {
      final text = read(file);
      expect(text, isNot(contains('staff_name')), reason: file);
      expect(text, isNot(contains('staffName')), reason: file);
      expect(text, isNot(contains('.reason')), reason: file);
    }
  });

  test('the VAPID private key stays a function secret', () {
    // Read only in desk_api/web_push_admin.ts (desk_api and notify_members
    // send with it), set only by the deploy
    // workflow.
    final readers = <String>[];
    for (final dir in [
      'dashboard/src',
      'dashboard/public',
      'dashboard/build',
      'website',
      'lib',
      'supabase/functions',
    ]) {
      for (final e in Directory(dir).listSync(recursive: true)) {
        if (e is! File || e.path.contains('node_modules')) continue;
        if (!RegExp(r'\.(ts|tsx|js|mjs|html|dart)$').hasMatch(e.path)) continue;
        if (e.path.endsWith('.test.ts')) continue;
        if (read(e.path).contains('Deno.env.get("VAPID_PRIVATE_KEY")')) {
          readers.add(e.path);
        }
      }
    }
    expect(readers, ['supabase/functions/desk_api/web_push_admin.ts']);
    expect(
      read('dashboard/src/core/config.ts'),
      isNot(contains('VAPID_PRIVATE')),
    );
    final deploy = read('.github/workflows/supabase.yml');
    expect(deploy, contains('secrets.VAPID_PRIVATE_KEY'));
    expect(deploy, contains('scripts/mask_secrets.sh'));
    final gen = read('dashboard/tools/vapid-keys/gen.mjs');
    expect(gen, contains('mode: 0o600'));
    expect(gen, contains("flag: 'wx'"));
  });

  test('the push workflow is read-only, pinned, masks its token and prints '
      'only counts', () {
    final workflow = read('.github/workflows/desk-push.yml');
    expect(workflow, contains('permissions:\n  contents: read'));
    expect(workflow, isNot(contains('uses:')));
    expect(workflow, isNot(contains('pull_request_target')));
    expect(workflow, contains(r'::add-mask::$DESK_ADMIN_TOKEN'));
    expect(
      workflow,
      contains(r'DESK_ADMIN_TOKEN: ${{ secrets.DESK_ADMIN_TOKEN }}'),
    );
    expect(workflow, contains(r"-H @<(printf 'x-desk-admin: %s\n' "));
    expect(workflow, contains('::notice::'));
    expect(workflow, isNot(contains('set -x')));
    expect(workflow, isNot(contains('issues: write')));
    // The answer body goes to a file; only counts are echoed.
    expect(workflow, contains(r'-o "$out"'));
    expect(workflow, isNot(matches(RegExp(r'cat\s+"?\$out'))));
  });

  test('the admin route is as strict as the retention route', () {
    final handler = read('supabase/functions/desk_api/handler.ts');
    expect(handler, contains('admin_push'));
    expect(
      handler,
      contains('return await adminPush(req, deps, { cors: {} });'),
    );
    expect(handler, contains('ADMIN_TOKEN_MIN = 32'));
    expect(handler, contains('forbidden_origin'));
  });
}
