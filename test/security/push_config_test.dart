import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

/// Push notifications for gym news (W8b, docs/decisions/push_notifications.md).
/// Firebase is allowed for Cloud Messaging only: no analytics, no config
/// files with keys, nothing but the two packages.
void main() {
  String read(String path) => File(path).readAsStringSync();

  test(
    'the only Firebase packages are firebase_core and firebase_messaging',
    () {
      final lines = read('pubspec.yaml').split('\n');
      final firebase = [
        for (final l in lines)
          if (RegExp(r'^\s{2}(firebase|cloud_firestore)\w*:').hasMatch(l))
            l.trim().split(':').first,
      ]..sort();
      expect(firebase, ['firebase_core', 'firebase_messaging']);
    },
  );

  test(
    'no Firebase config file is tracked (values come from the env file)',
    () {
      final tracked = Process.runSync('git', ['ls-files']).stdout as String;
      for (final path in tracked.split('\n')) {
        final name = path.split('/').last;
        expect(name, isNot('google-services.json'), reason: path);
        expect(name, isNot('GoogleService-Info.plist'), reason: path);
      }
      final gradle = [
        read('android/build.gradle.kts'),
        read('android/app/build.gradle.kts'),
      ].join('\n');
      expect(gradle, isNot(contains('com.google.gms.google-services')));
      expect(gradle, isNot(contains('firebase-bom')));
    },
  );

  test('the Android manifest turns off Firebase auto start and analytics', () {
    final manifest = read('android/app/src/main/AndroidManifest.xml');
    expect(manifest, contains('firebase_messaging_auto_init_enabled'));
    expect(
      RegExp(r'firebase_messaging_auto_init_enabled"\s+android:value="false"')
          .hasMatch(manifest),
      isTrue,
    );
    expect(
      RegExp(r'firebase_analytics_collection_enabled"\s+android:value="false"')
          .hasMatch(manifest),
      isTrue,
    );
    expect(manifest, isNot(contains('android:exported="true"\n')));
  });

  test('iOS: push entitlement, Info.plist keys, no plist with keys', () {
    final ent = read('ios/Runner/Runner.entitlements');
    expect(ent, contains('<key>aps-environment</key>'));
    final plist = read('ios/Runner/Info.plist');
    expect(
      RegExp(r'FirebaseMessagingInstallationIdEnabled</key>\s*<true/>')
          .hasMatch(plist),
      isTrue,
    );
    expect(
      RegExp(r'FirebaseMessagingAutoInitEnabled</key>\s*<false/>')
          .hasMatch(plist),
      isTrue,
    );
    expect(
      RegExp(r'UIBackgroundModes</key>\s*<array>[^]*?remote-notification')
          .hasMatch(plist),
      isTrue,
    );
    expect(File('ios/Runner/GoogleService-Info.plist').existsSync(), isFalse);
  });

  test('env/example.json lists the Firebase keys, all empty', () {
    final example =
        jsonDecode(read('env/example.json')) as Map<String, dynamic>;
    for (final key in [
      'FIREBASE_PROJECT_ID',
      'FIREBASE_MESSAGING_SENDER_ID',
      'FIREBASE_ANDROID_API_KEY',
      'FIREBASE_ANDROID_APP_ID',
      'FIREBASE_IOS_API_KEY',
      'FIREBASE_IOS_APP_ID',
    ]) {
      expect(example[key], '', reason: key);
    }
  });

  test('only the push adapter imports Firebase', () {
    for (final entity in Directory('lib').listSync(recursive: true)) {
      if (entity is! File || !entity.path.endsWith('.dart')) continue;
      if (entity.path.contains('/gen/')) continue;
      final importsFirebase = RegExp("import 'package:firebase_")
          .hasMatch(entity.readAsStringSync());
      expect(
        importsFirebase,
        entity.path == 'lib/core/push/firebase_messaging_adapter.dart',
        reason: entity.path,
      );
    }
  });

  test('notify_members is for signed-in owners and never logs a token', () {
    final config = read('supabase/config.toml');
    expect(
      RegExp(
        r'\[functions\.notify_members\]\s+enabled = true\s+verify_jwt = true',
      ).hasMatch(config),
      isTrue,
    );
    for (final f in Directory('supabase/functions/notify_members').listSync()) {
      if (f is! File ||
          !f.path.endsWith('.ts') ||
          f.path.endsWith('_test.ts')) {
        continue;
      }
      if (f.path.endsWith('testkit.ts')) continue;
      final text = f.readAsStringSync();
      expect(text, isNot(contains('console.log(token')), reason: f.path);
    }
  });
}
