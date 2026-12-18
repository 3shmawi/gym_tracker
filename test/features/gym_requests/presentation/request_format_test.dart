import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:gym_tracker/features/gym_requests/presentation/request_format.dart';
import 'package:gym_tracker/l10n/gen/app_localizations.dart';

void main() {
  final en = lookupAppLocalizations(const Locale('en'));
  final ar = lookupAppLocalizations(const Locale('ar'));

  test('English price is plain text', () {
    expect(formatEgp(en, 350), '350 EGP');
    expect(formatEgp(en, 12.5), '12.50 EGP');
  });

  test(
    'Arabic price is isolated so it reads "350 جنيه" next to a Latin name',
    () {
      expect(formatEgp(ar, 350), '\u2068\u2066350\u2069 جنيه\u2069');
      final shown = 'basic · ${formatEgp(ar, 1250)}'.replaceAll(
        RegExp('[\u2066-\u2069]'),
        '',
      );
      expect(shown, 'basic · 1,250 جنيه');
    },
  );

  test('a typed name is isolated so "1 month" keeps its order', () {
    expect(isolateName('1 month'), '\u20681 month\u2069');
  });
}
