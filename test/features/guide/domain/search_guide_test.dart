import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:gym_tracker/features/guide/domain/entities/guide_action.dart';
import 'package:gym_tracker/features/guide/domain/entities/guide_entry.dart';
import 'package:gym_tracker/features/guide/domain/usecases/search_guide.dart';
import 'package:gym_tracker/features/guide/presentation/guide_texts.dart';
import 'package:gym_tracker/l10n/l10n.dart';

void main() {
  final entries = [
    ...lookupAppLocalizations(const Locale('en')).guideEntries(),
    ...lookupAppLocalizations(const Locale('ar')).guideEntries(),
  ];
  final all = GuideAction.values.toSet();
  List<GuideAction> search(String q, [Set<GuideAction>? available]) =>
      SearchGuide.search(q, entries, available ?? all);

  test('"plan" finds the plan first', () {
    expect(search('plan').first, GuideAction.changePlan);
  });

  test('Arabic «الجدول» and «جدول» find the plan', () {
    expect(search('الجدول').first, GuideAction.changePlan);
    expect(search('جدول').first, GuideAction.changePlan);
    expect(search('غيّر جدولي').first, GuideAction.changePlan);
  });

  test('Franco "gadwal" finds the plan', () {
    expect(search('gadwal').first, GuideAction.changePlan);
    expect(search('GADWAL').first, GuideAction.changePlan);
  });

  test('both languages at once, in any app language', () {
    expect(search('dark mode'), contains(GuideAction.changeTheme));
    expect(search('الوضع الليلي').first, GuideAction.changeTheme);
    expect(search('language').first, GuideAction.changeLanguage);
    expect(search('اللغة').first, GuideAction.changeLanguage);
    expect(search('video'), contains(GuideAction.howToExercise));
    expect(search('ازاي اعمل تمرين'), contains(GuideAction.howToExercise));
  });

  test('a prefix of two letters or more counts for less', () {
    expect(search('prog'), contains(GuideAction.seeProgress));
    expect(search('p'), isEmpty, reason: 'one letter is not a prefix');
  });

  test('a whole word scores more than a prefix', () {
    final entries = [
      const GuideEntry(
        action: GuideAction.seeProgress,
        title: 'Progress',
        steps: '',
        keywords: ['stats'],
      ),
      const GuideEntry(
        action: GuideAction.changePlan,
        title: 'Planner',
        steps: '',
        keywords: ['plans'],
      ),
    ];
    expect(SearchGuide.search('plan', entries, all), [GuideAction.changePlan]);
    final both = [
      const GuideEntry(
        action: GuideAction.changePlan,
        title: 'Plans',
        steps: '',
        keywords: [],
      ),
      const GuideEntry(
        action: GuideAction.seeProgress,
        title: 'Plan',
        steps: '',
        keywords: [],
      ),
    ];
    expect(SearchGuide.search('plan', both, all), [
      GuideAction.seeProgress,
      GuideAction.changePlan,
    ]);
  });

  test('ties keep the enum order; at most five results', () {
    final tied = [
      for (final a in GuideAction.values.reversed)
        GuideEntry(action: a, title: 'same', steps: '', keywords: const []),
    ];
    final hits = SearchGuide.search('same', tied, all);
    expect(hits, GuideAction.values.take(5).toList());
  });

  test('an action with an entry per language adds both scores', () {
    final two = [
      const GuideEntry(
        action: GuideAction.changePlan,
        title: 'plan',
        steps: '',
        keywords: [],
      ),
      const GuideEntry(
        action: GuideAction.changePlan,
        title: 'plan',
        steps: '',
        keywords: [],
      ),
      const GuideEntry(
        action: GuideAction.seeProgress,
        title: 'plan',
        steps: '',
        keywords: [],
      ),
    ];
    expect(SearchGuide.search('plan', two, all), [
      GuideAction.changePlan,
      GuideAction.seeProgress,
    ]);
  });

  test('actions that are not available never show', () {
    expect(
      search('plan', {GuideAction.seeProgress}),
      isNot(contains(GuideAction.changePlan)),
    );
    expect(search('plan', const {}), isEmpty);
  });

  test('blank and empty queries find nothing', () {
    expect(search(''), isEmpty);
    expect(search('   \n\t '), isEmpty);
  });

  test('no match finds nothing', () {
    expect(search('zzzzqqq'), isEmpty);
  });

  test('only the first 300 characters count', () {
    final filler = 'x' * 300;
    expect(search('$filler plan'), isEmpty);
    expect(search('plan ${'y' * 100}').first, GuideAction.changePlan);
    final long = 'plan ${' ' * 295}zzzz plan';
    expect(search(long).first, GuideAction.changePlan);
  });

  test('hostile text is only compared', () {
    for (final q in [
      "'; DROP TABLE users; --",
      '<script>alert(1)</script>',
      '\u202Eplan',
      'pl\u202Ean',
      '😀' * 50,
      '\x00\x01\x02',
      'a' * 10000,
      'plan ' * 5000,
    ]) {
      expect(
        () => search(q),
        returnsNormally,
        reason: q.characters.take(20).toString(),
      );
    }
    // A bidi override inside the word does not hide it.
    expect(search('\u202Eplan').first, GuideAction.changePlan);
    expect(search('plan 😀').first, GuideAction.changePlan);
  });
}
