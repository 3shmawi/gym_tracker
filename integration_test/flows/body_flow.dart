import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:gym_tracker/features/body/presentation/body_photo_picker.dart';
import 'package:gym_tracker/features/body/presentation/body_view.dart';
import 'package:gym_tracker/features/body/presentation/widgets/add_body_entry_sheet.dart';
import 'package:gym_tracker/features/workout/presentation/progress_view.dart';

import 'package:image/image.dart' as img;

import '../helpers/demo.dart';

/// Body progress (docs/features/body_progress.md): home menu → Progress →
/// the Body card (empty) → Body → Add measurement → 82.4 kg → More
/// measurements → waist 88 → Save → the chart and the entry → a second
/// weight, 81.6 with a progress photo (fake library) → the Photos screen →
/// Compare → switch the range → Settings → Body units `lb · in` → back
/// to Body: the weight is in lb.
/// Starts on the home screen with the 5-day plan and the `body_progress`
/// flag on.
/// A plain JPEG the fake photo library hands over.
Uint8List _photo(int shade) {
  final image = img.Image(width: 240, height: 320);
  img.fill(image, color: img.ColorRgb8(shade, 120, 200 - shade ~/ 2));
  return Uint8List.fromList(img.encodeJpg(image));
}

/// A photo library that has one picture; each pick is a different shade.
class _FakeLibrary implements BodyPhotoPicker {
  int _n = 0;

  @override
  Future<Uint8List?> pick(BodyPhotoSource source) async =>
      _photo(60 + 40 * _n++);
}

Future<void> bodyFlow(WidgetTester tester) async {
  bodyPhotoPickerOverride = _FakeLibrary();
  addTearDown(() => bodyPhotoPickerOverride = null);

  // Waits (up to 10 s) until [finder] can be tapped: a sheet closing and
  // the keyboard going down are animations the platform drives, so
  // pumpAndSettle can return before they end. On a timeout it says what
  // was in the way.
  Future<void> waitTappable(Finder finder) async {
    for (var i = 0; i < 100; i++) {
      if (tester.any(finder.hitTestable())) return;
      await tester.pump(const Duration(milliseconds: 100));
    }
    final view = tester.view;
    final size = view.physicalSize / view.devicePixelRatio;
    final rect = tester.any(finder) ? tester.getRect(finder.first) : null;
    fail(
      'Not tappable after 10 s: $finder. On screen: ${tester.any(finder)}, '
      'rect: $rect, screen: $size, keyboard inset: '
      '${view.viewInsets.bottom / view.devicePixelRatio}, '
      'sheet open: ${tester.any(find.byType(AddBodyEntrySheet))}.',
    );
  }

  Future<void> tap(Finder finder, [int pause = 900]) async {
    await tester.ensureVisible(finder.first);
    await tester.pumpAndSettle();
    await waitTappable(finder);
    await tester.tap(finder.hitTestable().first);
    await tester.pumpAndSettle();
    await beat(tester, pause);
  }

  // The sheet is gone and no field keeps the keyboard up.
  Future<void> closed() async {
    FocusManager.instance.primaryFocus?.unfocus();
    await tester.pumpAndSettle();
    expect(find.byType(AddBodyEntrySheet), findsNothing);
  }

  Future<void> type(String key, String text) async {
    await tester.enterText(find.byKey(Key(key)), text);
    await tester.pump();
    await beat(tester, 1000);
  }

  // Progress has the Body card; with no weight it invites.
  await tester.tap(find.byKey(const Key('home_menu_button')));
  await tester.pumpAndSettle();
  await tap(find.byKey(const Key('home_progress_button')), 1200);
  expect(find.byType(ProgressView), findsOneWidget);
  await tap(find.byKey(const Key('body_card')), 1200);
  expect(find.byType(BodyView), findsOneWidget);

  // The first weight, and a waist from the "more" group.
  await tap(find.byKey(const Key('body_add_button')), 1200);
  await type('body_field_weight', '82.4');
  await tap(find.byKey(const Key('body_more_toggle')));
  await type('body_field_waist', '88');
  await tap(find.byKey(const Key('body_save')), 1500);
  await closed();
  expect(find.byKey(const Key('body_latest')), findsOneWidget);
  expect(find.byKey(const Key('body_chart')), findsOneWidget);

  // A second weight with a progress photo from the library.
  await tap(find.byKey(const Key('body_add_button')), 1200);
  await type('body_field_weight', '81.6');
  await tap(find.byKey(const Key('body_add_photo')), 1200);
  await tap(find.text('Choose from library'), 1500);
  await tester.runAsync(() => Future<void>.delayed(const Duration(seconds: 2)));
  await tester.pumpAndSettle();
  expect(find.byKey(const Key('body_photo_new_0')), findsOneWidget);
  await tap(find.byKey(const Key('body_save')), 1500);
  await closed();
  expect(find.byKey(const Key('body_change')), findsOneWidget);
  expect(
    find.byWidgetPredicate((w) {
      final key = w.key;
      return key is ValueKey<String> &&
          key.value.startsWith('body_entry_photos_');
    }),
    findsOneWidget,
  );

  // The Photos screen, then Compare (a second photo on the first entry
  // would be needed for two days; one day shows the "need two" hint).
  await tap(find.byKey(const Key('body_photos_button')), 1500);
  expect(find.byKey(const Key('body_photos_compare')), findsOneWidget);
  await tap(find.byKey(const Key('body_photos_compare')), 1500);
  expect(find.byKey(const Key('body_compare_need_two')), findsOneWidget);
  await tester.tapAt(const Offset(4, 4));
  await tester.pumpAndSettle();
  await tester.pageBack();
  await tester.pumpAndSettle();

  // Another range.
  await tap(find.byKey(const Key('body_range_month')), 1200);
  await tap(find.byKey(const Key('body_range_threeMonths')), 1200);

  // Settings: body units to lb · in; Body shows pounds.
  await tester.pageBack();
  await tester.pumpAndSettle();
  await tester.pageBack();
  await tester.pumpAndSettle();
  await tester.tap(find.byKey(const Key('home_menu_button')));
  await tester.pumpAndSettle();
  await tap(find.byKey(const Key('home_settings_button')), 1200);
  await tap(find.byKey(const Key('settings_body_units')), 1000);
  await tap(find.byKey(const Key('settings_body_units_imperial')), 1500);
  await tester.pageBack();
  await tester.pumpAndSettle();
  await tester.tap(find.byKey(const Key('home_menu_button')));
  await tester.pumpAndSettle();
  await tap(find.byKey(const Key('home_progress_button')), 1000);
  await tap(find.byKey(const Key('body_card')), 1500);
  expect(find.textContaining('lb'), findsWidgets);
}
