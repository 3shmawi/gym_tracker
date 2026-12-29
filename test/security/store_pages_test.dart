import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:gym_tracker/core/legal/legal.dart';

/// The privacy policy, terms and delete-account pages must keep telling the
/// truth about gym accounts (App Review and Google Play read them), in both
/// languages (docs/decisions/gym_accounts.md §8–§9).
void main() {
  String page(String name) => File('website/$name').readAsStringSync();

  String section(String html, String lang) {
    final start = html.indexOf('<div data-lang="$lang">');
    expect(start, isNonNegative, reason: lang);
    final end = lang == 'en'
        ? html.indexOf('<div data-lang="ar">')
        : html.indexOf('</article>');
    return html.substring(start, end);
  }

  test('every page carries its last change date, in both languages', () {
    // The privacy policy last changed 2026-12-29 (the separate consent for
    // measurements and progress photos, and withdrawing it; before that,
    // 2026-12-26, the meals a client
    // ticks and the week's day counts a coach sees; before that, 2026-12-25,
    // nutrition targets and daily answers;
    // before that, 2026-12-23, cardio time and distance
    // among the backed-up workout data; before that, 2026-12-22, a captain's
    // or coach's note and target weight in the plan; 2026-12-21, pictures a gym
    // uploads; the AI guide in Help:
    // questions go to Google Gemini after the member allows it; before that,
    // 2026-12-20, online coaching: what a
    // client pays the coach, recorded by the coach; messages with the coach;
    // photos picked for a check-in; before that, weekly check-ins and a shared
    // body measurement, body progress: measurements and progress photos;
    // before that the coach-space phone and join requests); it must equal
    // ConsentStore.current, so a change asks members to agree again. The
    // terms: 2026-12-21 (pictures a gym uploads; before that messages with
    // your coach and the online coaching section).
    for (final (name, date) in [
      ('privacy.html', '2026-12-29'),
      ('terms.html', '2026-12-21'),
      ('gym-terms.html', '2026-12-28'),
    ]) {
      expect(RegExp(date).allMatches(page(name)).length, 2, reason: name);
    }
  });

  test('a changed privacy policy asks members to agree again', () {
    // ConsentStore.current is the version members agree to in the app.
    expect(
      RegExp(ConsentStore.current).allMatches(page('privacy.html')).length,
      2,
      reason: 'bump ConsentStore.current with the policy date',
    );
  });

  test('nutrition is described in the privacy and delete pages, in both '
      'languages', () {
    final privacy = page('privacy.html');
    final delete = page('delete-account.html');
    for (final phrase in [
      'Nutrition targets',
      'only after you say yes',
      'not even the earlier ones',
      'only if you turn on backup or share them with your coach',
      'aged 18 or over',
      'not medical advice',
      'Never used for ads',
    ]) {
      expect(section(privacy, 'en'), contains(phrase), reason: phrase);
    }
    for (final phrase in [
      'أهداف التغذية',
      'بعد ما توافق',
      'ولا حتى الأيام القديمة',
      'فعّلت النسخ الاحتياطي أو شاركتها مع مدرّبك',
      '18 سنة أو أكتر',
      'مش نصيحة طبية',
      'مش بتُستخدم في إعلانات أبداً',
    ]) {
      expect(section(privacy, 'ar'), contains(phrase), reason: phrase);
    }
    expect(section(delete, 'en'), contains('daily nutrition answers'));
    expect(section(delete, 'en'), contains('nutrition targets they set'));
    expect(section(delete, 'ar'), contains('إجاباتك اليومية عن التغذية'));
    expect(section(delete, 'ar'), contains('أهداف التغذية اللي حددها'));
  });

  test('online coaching is described in both pages, in both languages', () {
    final privacy = page('privacy.html');
    final terms = page('terms.html');
    for (final phrase in [
      'Online coaching',
      'join request',
      '90 days',
      'phone number',
      'not shared with anyone else',
      'Weekly check-ins',
      'one body measurement',
      'stop sharing',
      'Messages with your coach',
      'not end-to-end encrypted',
      'only to answer a report',
      '30 days',
    ]) {
      expect(section(privacy, 'en'), contains(phrase), reason: phrase);
    }
    for (final phrase in [
      'التدريب أونلاين',
      'طلب انضمام',
      '90 يوم',
      'رقم التليفون',
      'المتابعة الأسبوعية',
      'قياس واحد للجسم',
      'الرسايل مع المدرّب',
      'مش مشفّرة من طرف لطرف',
    ]) {
      expect(section(privacy, 'ar'), contains(phrase), reason: phrase);
    }
    for (final phrase in [
      'Online coaching',
      'responsible for the advice',
      'not medical advice',
      'not a party',
      '18 or over',
      'close a coach space',
      'Messages with your coach',
      'within 24 hours',
      'Links in messages are not clickable',
    ]) {
      expect(section(terms, 'en'), contains(phrase), reason: phrase);
    }
    for (final phrase in [
      'التدريب أونلاين',
      'مسؤول',
      'نصيحة طبية',
      'مش طرف',
      '18 سنة',
      'الرسايل مع المدرّب',
      '24 ساعة',
      'مش بتتفتح بالضغط',
    ]) {
      expect(section(terms, 'ar'), contains(phrase), reason: phrase);
    }
  });

  group('privacy policy', () {
    final html = page('privacy.html');

    test('English says everything the decision doc promised', () {
      final en = section(html, 'en');
      for (final phrase in [
        'Gym accounts',
        'display name',
        'workouts you log <em>in that gym</em>',
        'cannot see workouts you logged on your own',
        'random account id and a random install id',
        'no password, email or phone',
        'camera is used on your phone only',
        'not recorded, stored or sent',
        'one-way hash',
        '7 days',
        'hashed network address for 30 days',
        'Leaving a gym',
        'hidden is not deleted',
        'under 18',
        'guardian',
        'Cloudflare',
        'Turnstile',
        'Cloudflare Turnstile Privacy Addendum',
        'https://www.cloudflare.com/en-gb/turnstile-privacy-policy/',
        'Progress your captain sees',
        'how many workouts you did each week',
        'which planned exercises you skipped',
        'your level and streak',
        'never calculated from workouts you log on your own',
        'The app tells you this when you join',
        'Profile → Delete account',
        'Supabase',
        'PostHog',
        'Sentry',
      ]) {
        expect(en, contains(phrase), reason: phrase);
      }
    });

    test('Arabic covers the same ground', () {
      final ar = section(html, 'ar');
      for (final phrase in [
        'حسابات الجيم',
        'الاسم الذي أعطوه لك',
        'داخل ذلك الجيم',
        'رقم تثبيت عشوائي',
        'ليس له كلمة مرور',
        'الكاميرا على هاتفك فقط',
        'لا تُسجَّل الصور',
        'بصمة (hash)',
        '7 أيام',
        '30 يوماً',
        'مغادرة الجيم',
        'والإخفاء ليس حذفاً',
        '18 عاماً',
        'ولي الأمر',
        'Cloudflare',
        'Turnstile',
        'ملحق خصوصية Cloudflare Turnstile',
        'https://www.cloudflare.com/en-gb/turnstile-privacy-policy/',
        'تقدّمك الذي يراه الكابتن',
        'عدد تمارينك كل أسبوع',
        'التمارين المخططة التي تخطيتها',
        'مستواك وسلسلة أسابيعك',
        'ولا يُحسب أبداً من تمارين سجلتها وحدك',
        'حذف الحساب',
      ]) {
        expect(ar, contains(phrase), reason: phrase);
      }
    });

    test('Move games: the camera stays on the phone, ML Kit is named', () {
      // docs/designs/move_games.md §11; store/privacy_forms.md.
      final en = section(html, 'en');
      for (final phrase in [
        'Move games (camera)',
        'front camera to count your reps',
        'never recorded, saved or sent',
        'neither are the body positions',
        'Only the number of reps you choose to save is kept',
        'after you tap "Start camera"',
        'count by hand',
        'the microphone is never used',
        'Google ML Kit',
        'a random identifier for this installation',
        'never sends the image',
        'the QR scanner uses ML Kit',
        'https://developers.google.com/ml-kit/terms',
        'never images, body positions',
      ]) {
        expect(en, contains(phrase), reason: phrase);
      }
      final ar = section(html, 'ar');
      for (final phrase in [
        'ألعاب الحركة (الكاميرا)',
        'لعدّ تكراراتك',
        'لا تُسجَّل ولا تُحفظ ولا تُرسل أبداً',
        'وكذلك أوضاع الجسم',
        'لا يُحفظ إلا عدد التكرارات',
        '«شغّل الكاميرا»',
        'العدّ يدوياً',
        'لا يُستخدم الميكروفون',
        'Google ML Kit',
        'معرّفاً عشوائياً لهذا التثبيت',
        'لا يرسل أبداً الصورة',
        'ماسح رمز QR',
        'https://developers.google.com/ml-kit/terms',
      ]) {
        expect(ar, contains(phrase), reason: phrase);
      }
    });

    test('the two languages list the same number of items', () {
      for (final tag in ['<h2>', '<li>']) {
        expect(
          tag.allMatches(section(html, 'en')).length,
          tag.allMatches(section(html, 'ar')).length,
          reason: tag,
        );
      }
    });

    test('still says nothing is sold and nothing is used for ads', () {
      expect(
        section(html, 'en'),
        contains('do not sell your personal information'),
      );
      expect(section(html, 'ar'), contains('لا نبيع معلوماتك الشخصية'));
    });
  });

  group('terms', () {
    final html = page('terms.html');

    test('both languages cover gym accounts', () {
      expect(section(html, 'en'), contains('Gym accounts'));
      expect(section(html, 'en'), contains('expires after 7 days'));
      expect(section(html, 'en'), contains('under 18'));
      expect(section(html, 'ar'), contains('حسابات الجيم'));
      expect(section(html, 'ar'), contains('7 أيام'));
      expect(section(html, 'ar'), contains('18 عاماً'));
    });

    test('both languages say how to train safely', () {
      final en = section(html, 'en');
      expect(en, contains('Training safely'));
      expect(en, contains('not medical advice'));
      expect(en, contains('stop if anything hurts'));
      expect(en, contains('Move games'));
      final ar = section(html, 'ar');
      expect(ar, contains('التمرين بأمان'));
      expect(ar, contains('ليس نصيحة طبية'));
      expect(ar, contains('توقّف إذا شعرت بأي ألم'));
      expect(ar, contains('ألعاب الحركة'));
    });
  });

  group('pilot terms for gyms', () {
    final html = page('gym-terms.html');

    test('the page and the published version are the same date', () {
      expect(
        File('supabase/migrations/0079_gym_terms_pilot.sql').readAsStringSync(),
        contains("values ('2026-12-28')"),
      );
    });

    test('both languages say the same promises', () {
      final en = section(html, 'en');
      final ar = section(html, 'ar');
      for (final (inEnglish, inArabic) in [
        ('90 days', '90 يوماً'),
        ('under 18', 'دون 18 عاماً'),
        ('outside Egypt', 'خارج مصر'),
        ('a copy', 'نسخة'),
        ('charged automatically', 'تلقائياً'),
      ]) {
        expect(en, contains(inEnglish));
        expect(ar, contains(inArabic));
      }
      expect('<h2>'.allMatches(en).length, 10);
      expect('<h2>'.allMatches(ar).length, 10);
    });
  });

  group('delete account page (Apple 5.1.1(v), Google Play)', () {
    final html = page('delete-account.html');

    test('names the in-app path and the no-email route, in both languages', () {
      final en = section(html, 'en');
      expect(en, contains('Settings → My account'));
      expect(en, contains('Delete account'));
      expect(en, contains('no email'));
      expect(en, contains("gym owner's email"));
      expect(en, contains('within 30 days'));
      expect(en, contains('only owner'));
      final ar = section(html, 'ar');
      expect(ar, contains('الإعدادات ← حسابي'));
      expect(ar, contains('حذف الحساب'));
      expect(ar, contains('بريد مالك جيمك'));
      expect(ar, contains('30 يوماً'));
    });

    test('the Google Play deletion URL still exists in the app docs', () {
      expect(
        File('docs/release.md').readAsStringSync(),
        contains('https://azmm.pages.dev/delete-account.html'),
      );
    });
  });

  test('the pages load nothing new from third parties', () {
    for (final name in [
      'privacy.html',
      'terms.html',
      'gym-terms.html',
      'delete-account.html',
    ]) {
      final hosts = RegExp('(?:src|href)="(https?://[^"/]+)')
          .allMatches(page(name))
          .map((m) => m.group(1)!)
          .toSet();
      expect(
        hosts.difference({
          'https://fonts.googleapis.com',
          'https://fonts.gstatic.com',
          // A plain link to Cloudflare's Turnstile Privacy Addendum.
          'https://www.cloudflare.com',
          // A plain link to Cloudinary's privacy policy (exercise pictures).
          'https://cloudinary.com',
          // Plain links that YouTube's Developer Policies require.
          'https://policies.google.com',
          'https://www.youtube.com',
          // A plain link to the ML Kit terms (Move games, the QR scanner).
          'https://developers.google.com',
        }),
        isEmpty,
        reason: name,
      );
    }
  });

  group('landing page and store links', () {
    const iosLink = 'https://apps.apple.com/app/id6829371666';
    const playLink =
        'https://play.google.com/store/apps/details?id=com.mohager.azm';

    test('index and join use the real store links', () {
      for (final name in ['index.html', 'join.html']) {
        final html = page(name);
        expect(html, contains(iosLink), reason: name);
        expect(html, contains(playLink), reason: name);
      }
      expect(page('index.html'), contains('app-id=6829371666'));
    });

    test('no placeholder app id anywhere in website/', () {
      for (final entity in Directory('website').listSync(recursive: true)) {
        if (entity is! File) continue;
        final path = entity.path;
        if (!RegExp(r'\.(html|js|css|json|txt)$').hasMatch(path) &&
            !path.endsWith('_headers') &&
            !path.endsWith('_redirects')) {
          continue;
        }
        expect(
          entity.readAsStringSync(),
          isNot(contains('YOUR_APP_ID')),
          reason: path,
        );
      }
    });

    test('every image has alt, width and height; files exist', () {
      final html = page('index.html');
      final images = RegExp('<img [^>]*>').allMatches(html).toList();
      expect(images, isNotEmpty);
      for (final m in images) {
        final tag = m.group(0)!;
        expect(tag, contains(RegExp(r'\salt="')), reason: tag);
        expect(tag, contains(RegExp(r'\swidth="\d+"')), reason: tag);
        expect(tag, contains(RegExp(r'\sheight="\d+"')), reason: tag);
        final src = RegExp('src="([^"]+)"').firstMatch(tag)!.group(1)!;
        expect(File('website/$src').existsSync(), isTrue, reason: src);
      }
    });

    test('shots are small and the page has no inline script or style', () {
      for (final f in Directory('website/assets/shots').listSync()) {
        expect((f as File).lengthSync(), lessThan(120 * 1024), reason: f.path);
      }
      final html = page('index.html');
      expect(RegExp(r'<script(?![^>]*\bsrc=)[^>]*>').hasMatch(html), isFalse);
      expect(RegExp('<style[ >]').hasMatch(html), isFalse);
      expect(RegExp(r'\sstyle\s*=').hasMatch(html), isFalse);
      expect(RegExp(r'\son[a-z]+\s*=').hasMatch(html), isFalse);
      expect(html, contains('https://azmm.pages.dev/assets/shots/og.jpg'));
    });

    test('every English text on the landing page has an Arabic twin', () {
      final html = page('index.html');
      expect(
        RegExp('<span data-lang="en">').allMatches(html).length,
        RegExp('<span data-lang="ar">').allMatches(html).length,
      );
      expect(
        RegExp('<img data-lang="en"').allMatches(html).length,
        RegExp('<img data-lang="ar"').allMatches(html).length,
      );
    });
  });
}
