import 'dart:async';
import 'dart:typed_data';

import 'package:flutter/cupertino.dart' show CupertinoActionSheet;
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:gym_tracker/core/network/app_failure.dart';
import 'package:gym_tracker/core/network/result.dart';
import 'package:gym_tracker/core/ui/app_ui.dart';
import 'package:gym_tracker/features/body/data/body_photo_processor.dart';
import 'package:gym_tracker/features/body/domain/entities/body_entry.dart';
import 'package:gym_tracker/features/body/domain/entities/body_metric.dart';
import 'package:gym_tracker/features/body/domain/entities/body_photo.dart';
import 'package:gym_tracker/features/body/domain/entities/body_units.dart';
import 'package:gym_tracker/features/body/presentation/body_photo_changes.dart';
import 'package:gym_tracker/features/body/presentation/body_photo_picker.dart';
import 'package:gym_tracker/features/body/presentation/widgets/add_body_entry_sheet.dart';

import '../../../helpers/pump_app.dart';

final DateTime _now = DateTime(2026, 12, 19, 12);

typedef _Saved = ({
  Map<BodyMetric, double> values,
  DateTime at,
  String? note,
  BodyPhotoChanges photos,
});

/// Gives the bytes it was told to, or fails like the plugin does.
class _FakePicker implements BodyPhotoPicker {
  Uint8List? bytes = Uint8List.fromList([1, 2, 3]);
  Object? throws;
  final asked = <BodyPhotoSource>[];

  @override
  Future<Uint8List?> pick(BodyPhotoSource source) async {
    asked.add(source);
    final error = throws;
    if (error != null) {
      // A fake can throw anything, as a plugin might.
      // ignore: only_throw_errors
      throw error;
    }
    return bytes;
  }
}

void main() {
  final saved = <_Saved>[];
  var deleted = 0;

  setUp(() {
    saved.clear();
    deleted = 0;
  });

  Widget sheet({
    BodyUnits units = BodyUnits.metric,
    BodyEntry? initial,
    AppFailure? failure,
    BodyPhotoPicker? picker,
    List<BodyPhoto> existing = const [],
    Future<Result<Uint8List>> Function(Uint8List)? process,
  }) => AppScaffold(
    body: AddBodyEntrySheet(
      units: units,
      now: _now,
      initial: initial,
      photoPicker: picker,
      existingPhotos: existing,
      loadPhoto: (id) async => null,
      processPhoto: process ?? (raw) async => Success(raw),
      onSave: (values, at, note, photos) async {
        saved.add((values: values, at: at, note: note, photos: photos));
        return failure;
      },
      onDelete: initial == null
          ? null
          : () async {
              deleted++;
              return null;
            },
    ),
  );

  Finder field(BodyMetric m) => find.byKey(Key('body_field_${m.name}'));
  Future<void> type(WidgetTester tester, Finder f, String text) async {
    await tester.enterText(
      find.descendant(of: f, matching: find.byType(TextField)),
      text,
    );
    await tester.pump();
  }

  bool canSave(WidgetTester tester) {
    final button = tester.widget<AppPrimaryButton>(
      find.byKey(const Key('body_save')),
    );
    return button.onPressed != null;
  }

  group(AddBodyEntrySheet, () {
    testWidgets('Save waits for a valid weight, then saves it', (tester) async {
      await tester.pumpApp(sheet());
      expect(canSave(tester), isFalse);
      await type(tester, field(BodyMetric.weight), '82.4');
      expect(canSave(tester), isTrue);
      await tester.tap(find.byKey(const Key('body_save')));
      await tester.pumpAndSettle();
      expect(saved.single.values, {BodyMetric.weight: 82.4});
      expect(saved.single.at, _now);
      expect(saved.single.note, isNull);
    });

    for (final (name, text) in [
      ('letters', 'abc'),
      ('an exponent', '1e9'),
      ('a negative number', '-5'),
      ('two decimal marks', '81.5.5'),
      ('too many digits', '0.12345678'),
      ('markup', '<script>alert(1)</script>'),
      ('an injection-like string', "81'; drop table body_entries;--"),
      ('infinity', 'Infinity'),
      ('not a number', 'NaN'),
      ('above the range', '500'),
      ('below the range', '3'),
    ]) {
      testWidgets('refuses $name in the weight', (tester) async {
        await tester.pumpApp(sheet());
        await type(tester, field(BodyMetric.weight), text);
        expect(canSave(tester), isFalse);
        expect(find.byKey(const Key('body_save_error')), findsNothing);
        expect(saved, isEmpty);
      });
    }

    testWidgets('says why: not a number, too many digits, out of range', (
      tester,
    ) async {
      await tester.pumpApp(sheet());
      await type(tester, field(BodyMetric.weight), 'abc');
      expect(find.text(l10nEn.bodyErrNumber), findsOneWidget);
      await type(tester, field(BodyMetric.weight), '0.12345678');
      expect(find.text(l10nEn.bodyErrTooLong), findsOneWidget);
      await type(tester, field(BodyMetric.weight), '500');
      expect(
        find.text('Between \u206620 kg\u2069 and \u2066400 kg\u2069'),
        findsOneWidget,
      );
    });

    testWidgets('the Arabic range message has a space after "و", no ".0"', (
      tester,
    ) async {
      await tester.pumpApp(sheet(), locale: const Locale('ar'));
      await type(tester, field(BodyMetric.weight), '500');
      final message = find.byWidgetPredicate(
        (w) =>
            w is Text &&
            (w.data ?? '').startsWith('بين ') &&
            (w.data ?? '').contains(' و '),
      );
      expect(message, findsOneWidget);
      final text = tester.widget<Text>(message).data!;
      expect(text, isNot(contains('.0')));
      expect(text, contains('\u206620'));
      expect(text, contains('\u2066400'));
    });

    testWidgets('Save stays visible and tappable with the keyboard up', (
      tester,
    ) async {
      tester.view.viewInsets = const FakeViewPadding(bottom: 300);
      addTearDown(tester.view.resetViewInsets);
      await tester.pumpApp(sheet());
      await type(tester, field(BodyMetric.weight), '80');
      final save = tester.getRect(find.byKey(const Key('body_save')));
      final screen = tester.view.physicalSize / tester.view.devicePixelRatio;
      expect(
        save.bottom,
        lessThanOrEqualTo(screen.height - 300 / tester.view.devicePixelRatio),
      );
      await tester.tap(find.byKey(const Key('body_save')));
      await tester.pumpAndSettle();
      expect(saved, hasLength(1));
    });

    testWidgets('accepts Arabic-Indic digits and the Arabic decimal mark', (
      tester,
    ) async {
      await tester.pumpApp(sheet(), locale: const Locale('ar'));
      await type(tester, field(BodyMetric.weight), '٨١٫٥');
      expect(canSave(tester), isTrue);
      await tester.tap(find.byKey(const Key('body_save')));
      await tester.pumpAndSettle();
      expect(saved.single.values, {BodyMetric.weight: 81.5});
    });

    testWidgets('accepts a comma as the decimal mark', (tester) async {
      await tester.pumpApp(sheet());
      await type(tester, field(BodyMetric.weight), '81,5');
      await tester.tap(find.byKey(const Key('body_save')));
      await tester.pumpAndSettle();
      expect(saved.single.values, {BodyMetric.weight: 81.5});
    });

    testWidgets('pounds are typed and kept as kilograms', (tester) async {
      await tester.pumpApp(sheet(units: BodyUnits.imperial));
      await type(tester, field(BodyMetric.weight), '180');
      await tester.tap(find.byKey(const Key('body_save')));
      await tester.pumpAndSettle();
      expect(saved.single.values[BodyMetric.weight], 81.647);
    });

    testWidgets('more measurements and InBody numbers open and save', (
      tester,
    ) async {
      await tester.pumpApp(sheet());
      expect(field(BodyMetric.waist), findsNothing);
      await tester.tap(find.byKey(const Key('body_more_toggle')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('body_inbody_toggle')));
      await tester.pumpAndSettle();
      for (final m in [...BodyMetricGroupsForTest.all]) {
        expect(field(m), findsOneWidget, reason: m.name);
      }
      await type(tester, field(BodyMetric.waist), '88');
      await type(tester, field(BodyMetric.bodyWater), '45');
      // No weight is needed: any valid number saves.
      expect(canSave(tester), isTrue);
      await tester.ensureVisible(find.byKey(const Key('body_save')));
      await tester.tap(find.byKey(const Key('body_save')));
      await tester.pumpAndSettle();
      expect(saved.single.values, {
        BodyMetric.waist: 88,
        BodyMetric.bodyWater: 45,
      });
    });

    testWidgets('a whole-number metric refuses decimals', (tester) async {
      await tester.pumpApp(sheet());
      await tester.tap(find.byKey(const Key('body_inbody_toggle')));
      await tester.pumpAndSettle();
      await type(tester, field(BodyMetric.visceralFat), '8.5');
      expect(find.text(l10nEn.bodyErrWhole), findsOneWidget);
      await type(tester, field(BodyMetric.weight), '80');
      expect(canSave(tester), isFalse);
      await type(tester, field(BodyMetric.visceralFat), '8');
      expect(canSave(tester), isTrue);
    });

    testWidgets('one bad field blocks Save even when another is fine', (
      tester,
    ) async {
      await tester.pumpApp(sheet());
      await tester.tap(find.byKey(const Key('body_more_toggle')));
      await tester.pumpAndSettle();
      await type(tester, field(BodyMetric.weight), '80');
      await type(tester, field(BodyMetric.waist), '5');
      expect(canSave(tester), isFalse);
      await type(tester, field(BodyMetric.waist), '88');
      expect(canSave(tester), isTrue);
    });

    testWidgets('a note of ten thousand characters is refused', (tester) async {
      await tester.pumpApp(sheet());
      await type(tester, field(BodyMetric.weight), '80');
      await tester.enterText(
        find.descendant(
          of: find.byKey(const Key('body_note_field')),
          matching: find.byType(TextField),
        ),
        'x' * 10000,
      );
      await tester.pump();
      expect(find.text(l10nEn.bodyErrNoteLong), findsOneWidget);
      expect(find.text('10000/200'), findsOneWidget);
      expect(canSave(tester), isFalse);
      expect(saved, isEmpty);
    });

    testWidgets('a note with control characters is refused', (tester) async {
      await tester.pumpApp(sheet());
      await type(tester, field(BodyMetric.weight), '80');
      await tester.enterText(
        find.descendant(
          of: find.byKey(const Key('body_note_field')),
          matching: find.byType(TextField),
        ),
        'a\u0000b',
      );
      await tester.pump();
      expect(find.text(l10nEn.bodyErrNoteInvalid), findsOneWidget);
      expect(canSave(tester), isFalse);
    });

    testWidgets('a note is trimmed and sent with the entry', (tester) async {
      await tester.pumpApp(sheet());
      await type(tester, field(BodyMetric.weight), '80');
      await tester.enterText(
        find.descendant(
          of: find.byKey(const Key('body_note_field')),
          matching: find.byType(TextField),
        ),
        '  after training  ',
      );
      await tester.pump();
      await tester.tap(find.byKey(const Key('body_save')));
      await tester.pumpAndSettle();
      expect(saved.single.note, 'after training');
    });

    testWidgets('an earlier day can be picked, a later one cannot', (
      tester,
    ) async {
      await tester.pumpApp(sheet());
      await type(tester, field(BodyMetric.weight), '80');
      expect(find.text('Dec 19, 2026'), findsOneWidget);

      // Tomorrow is not selectable: the date stays.
      await tester.tap(find.byKey(const Key('body_date_row')));
      await tester.pumpAndSettle();
      await tester.tap(find.text('20'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('OK'));
      await tester.pumpAndSettle();
      expect(find.text('Dec 19, 2026'), findsOneWidget);

      // An earlier day is.
      await tester.tap(find.byKey(const Key('body_date_row')));
      await tester.pumpAndSettle();
      await tester.tap(find.text('15'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('OK'));
      await tester.pumpAndSettle();
      expect(find.text('Dec 15, 2026'), findsOneWidget);
      await tester.tap(find.byKey(const Key('body_save')));
      await tester.pumpAndSettle();
      expect(saved.single.at, DateTime(2026, 12, 15, 12));
    });

    testWidgets('a failed save shows why and keeps what was typed', (
      tester,
    ) async {
      await tester.pumpApp(sheet(failure: const BodyLimitFailure()));
      await type(tester, field(BodyMetric.weight), '80');
      await tester.tap(find.byKey(const Key('body_save')));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('body_save_error')), findsOneWidget);
      expect(find.text(l10nEn.bodyLimitReached), findsOneWidget);
      expect(find.byType(AddBodyEntrySheet), findsOneWidget);
      expect(canSave(tester), isTrue);
    });

    testWidgets('edit: shows the entry, keeps a field left alone exact', (
      tester,
    ) async {
      final entry = BodyEntry(
        id: 'a',
        measuredAt: DateTime.utc(2026, 12, 10, 8),
        values: const {BodyMetric.weight: 81.647, BodyMetric.waist: 88},
        note: 'Morning',
        createdAt: DateTime.utc(2026, 12, 10),
        updatedAt: DateTime.utc(2026, 12, 10),
      );
      await tester.pumpApp(sheet(initial: entry));
      expect(find.text(l10nEn.bodyEditMeasurement), findsOneWidget);
      // The groups with values are open.
      expect(field(BodyMetric.waist), findsOneWidget);
      await tester.enterText(
        find.descendant(
          of: find.byKey(const Key('body_note_field')),
          matching: find.byType(TextField),
        ),
        'Evening',
      );
      await tester.pump();
      await tester.ensureVisible(find.byKey(const Key('body_save')));
      await tester.tap(find.byKey(const Key('body_save')));
      await tester.pumpAndSettle();
      expect(saved.single.values, {
        BodyMetric.weight: 81.647,
        BodyMetric.waist: 88,
      });
      expect(saved.single.note, 'Evening');
    });

    testWidgets('edit: Delete asks first, then deletes', (tester) async {
      final entry = BodyEntry(
        id: 'a',
        measuredAt: DateTime.utc(2026, 12, 10, 8),
        values: const {BodyMetric.weight: 81},
        createdAt: DateTime.utc(2026, 12, 10),
        updatedAt: DateTime.utc(2026, 12, 10),
      );
      await tester.pumpApp(sheet(initial: entry));
      await tester.ensureVisible(find.byKey(const Key('body_delete')));
      await tester.tap(find.byKey(const Key('body_delete')));
      await tester.pumpAndSettle();
      expect(find.text(l10nEn.bodyDeleteTitle), findsOneWidget);
      expect(deleted, 0);
      await tester.tap(find.byKey(const Key('plan_delete_confirm')));
      await tester.pumpAndSettle();
      expect(deleted, 1);
    });

    testWidgets('a new entry has no Delete', (tester) async {
      await tester.pumpApp(sheet());
      expect(find.byKey(const Key('body_delete')), findsNothing);
    });
  });

  group('progress photos', () {
    late _FakePicker picker;
    setUp(() => picker = _FakePicker());

    Future<void> addPhoto(
      WidgetTester tester, {
      String from = 'Choose from library',
    }) async {
      await tester.ensureVisible(find.byKey(const Key('body_add_photo')));
      await tester.tap(find.byKey(const Key('body_add_photo')));
      await tester.pumpAndSettle();
      await tester.tap(find.text(from));
      await tester.pumpAndSettle();
    }

    testWidgets('no picker: no photo section at all', (tester) async {
      await tester.pumpApp(sheet());
      expect(find.byKey(const Key('body_add_photo')), findsNothing);
    });

    testWidgets('the button says the photos stay on this phone', (
      tester,
    ) async {
      await tester.pumpApp(sheet(picker: picker));
      expect(find.text(l10nEn.bodyPhotosAddButton), findsOneWidget);
      expect(
        l10nEn.bodyPhotosAddButton,
        'Add progress photos · only on this phone',
      );
    });

    testWidgets('Take photo / Choose from library ask the right source', (
      tester,
    ) async {
      await tester.pumpApp(sheet(picker: picker));
      await addPhoto(tester, from: 'Take photo');
      await addPhoto(tester);
      expect(picker.asked, [BodyPhotoSource.camera, BodyPhotoSource.library]);
    });

    testWidgets('iOS: a Cupertino action sheet with a Cancel button', (
      tester,
    ) async {
      // The app theme is cached across tests, so pin the platform here.
      await tester.pumpApp(
        Builder(
          builder: (context) => Theme(
            data: Theme.of(context).copyWith(platform: TargetPlatform.iOS),
            child: sheet(picker: picker),
          ),
        ),
      );
      await tester.ensureVisible(find.byKey(const Key('body_add_photo')));
      await tester.tap(find.byKey(const Key('body_add_photo')));
      await tester.pumpAndSettle();
      expect(find.byType(CupertinoActionSheet), findsOneWidget);
      await tester.tap(find.text(l10nEn.commonCancel));
      await tester.pumpAndSettle();
      expect(picker.asked, isEmpty);
      await tester.tap(find.byKey(const Key('body_add_photo')));
      await tester.pumpAndSettle();
      await tester.tap(find.text(l10nEn.bodyPhotoTake));
      await tester.pumpAndSettle();
      expect(picker.asked, [BodyPhotoSource.camera]);
    }, variant: TargetPlatformVariant.only(TargetPlatform.iOS));

    testWidgets('backing out of the action sheet or the picker adds nothing', (
      tester,
    ) async {
      await tester.pumpApp(sheet(picker: picker));
      await tester.ensureVisible(find.byKey(const Key('body_add_photo')));
      await tester.tap(find.byKey(const Key('body_add_photo')));
      await tester.pumpAndSettle();
      // Tap outside the sheet.
      await tester.tapAt(const Offset(4, 4));
      await tester.pumpAndSettle();
      expect(picker.asked, isEmpty);
      picker.bytes = null;
      await addPhoto(tester);
      expect(find.byKey(const Key('body_photo_new_0')), findsNothing);
    });

    testWidgets('a picked photo shows with a pose and a remove button', (
      tester,
    ) async {
      await tester.pumpApp(sheet(picker: picker));
      await addPhoto(tester);
      expect(find.byKey(const Key('body_photo_new_0')), findsOneWidget);
      // The first photo starts as Front; the next ones take the next pose.
      final front = tester.widget<AppChoiceChip>(
        find.byKey(const Key('body_photo_1_pose_front')),
      );
      expect(front.selected, isTrue);
      await addPhoto(tester);
      expect(
        tester
            .widget<AppChoiceChip>(
              find.byKey(const Key('body_photo_2_pose_side')),
            )
            .selected,
        isTrue,
      );
      // The remove button is a 48 x 48 target with a label.
      final size = tester.getSize(find.byKey(const Key('body_photo_remove_1')));
      expect(size.width, greaterThanOrEqualTo(48));
      expect(size.height, greaterThanOrEqualTo(48));
      expect(find.bySemanticsLabel(l10nEn.bodyPhotoRemove), findsWidgets);
    });

    testWidgets('the remove button sits on the thumbnail corner and removes', (
      tester,
    ) async {
      await tester.pumpApp(sheet(picker: picker));
      await addPhoto(tester);
      final remove = find.byKey(const Key('body_photo_remove_1'));
      final size = tester.getSize(remove);
      expect(size.width, greaterThanOrEqualTo(48));
      expect(size.height, greaterThanOrEqualTo(48));
      // The pose chips are under the thumbnail, not beside it.
      final block = tester.getRect(find.byKey(const Key('body_photo_new_0')));
      final chip = tester.getRect(
        find.byKey(const Key('body_photo_1_pose_front')),
      );
      expect(chip.top, greaterThan(tester.getRect(remove).center.dy));
      expect(block.contains(chip.center), isTrue);
      await tester.ensureVisible(remove);
      await tester.tap(remove);
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('body_photo_new_0')), findsNothing);
    });

    testWidgets('three photos at most: the button goes, a line says why', (
      tester,
    ) async {
      await tester.pumpApp(sheet(picker: picker));
      for (var i = 0; i < 3; i++) {
        await addPhoto(tester);
      }
      expect(find.byKey(const Key('body_add_photo')), findsNothing);
      expect(find.text(l10nEn.bodyPhotosMost), findsOneWidget);
      // Removing one brings the button back.
      await tester.ensureVisible(find.byKey(const Key('body_photo_remove_2')));
      await tester.tap(find.byKey(const Key('body_photo_remove_2')));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('body_add_photo')), findsOneWidget);
    });

    testWidgets('saving gives the photos with the poses picked', (
      tester,
    ) async {
      await tester.pumpApp(sheet(picker: picker));
      await type(tester, field(BodyMetric.weight), '80');
      await addPhoto(tester);
      await addPhoto(tester);
      await tester.ensureVisible(
        find.byKey(const Key('body_photo_2_pose_other')),
      );
      await tester.tap(find.byKey(const Key('body_photo_2_pose_other')));
      await tester.pump();
      await tester.ensureVisible(find.byKey(const Key('body_save')));
      await tester.tap(find.byKey(const Key('body_save')));
      await tester.pumpAndSettle();
      expect(saved.single.photos.add.map((p) => p.pose), [
        BodyPose.front,
        BodyPose.other,
      ]);
      expect(saved.single.photos.removeIds, isEmpty);
    });

    testWidgets('a photo that can not be used says so and adds nothing', (
      tester,
    ) async {
      await tester.pumpApp(
        sheet(
          picker: picker,
          process: (_) async => const Failed(BodyPhotoInvalidFailure()),
        ),
      );
      await addPhoto(tester);
      expect(find.text(l10nEn.bodyPhotoInvalid), findsOneWidget);
      expect(find.byKey(const Key('body_photo_new_0')), findsNothing);
    });

    testWidgets('a picker that refuses (too big) says the photo is invalid', (
      tester,
    ) async {
      picker.throws = const BodyPhotoRejected('size');
      await tester.pumpApp(sheet(picker: picker));
      await addPhoto(tester);
      expect(find.text(l10nEn.bodyPhotoInvalid), findsOneWidget);
    });

    testWidgets('no camera permission: a plain message, never the error', (
      tester,
    ) async {
      picker.throws = Exception('PlatformException /var/mobile/secret/path');
      await tester.pumpApp(sheet(picker: picker));
      await addPhoto(tester, from: 'Take photo');
      expect(find.text(l10nEn.bodyPhotoPickFailed), findsOneWidget);
      expect(find.textContaining('secret'), findsNothing);
    });

    testWidgets('shows progress while the photo is prepared', (tester) async {
      final gate = Completer<Result<Uint8List>>();
      await tester.pumpApp(sheet(picker: picker, process: (_) => gate.future));
      await tester.ensureVisible(find.byKey(const Key('body_add_photo')));
      await tester.tap(find.byKey(const Key('body_add_photo')));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Choose from library'));
      await tester.pump();
      await tester.pump();
      expect(find.byKey(const Key('body_photo_preparing')), findsOneWidget);
      expect(find.text(l10nEn.bodyPhotoPreparing), findsOneWidget);
      gate.complete(Success(Uint8List(1)));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('body_photo_preparing')), findsNothing);
      expect(find.byKey(const Key('body_photo_new_0')), findsOneWidget);
    });

    testWidgets('edit: existing photos show, remove is saved as an id, '
        'and they count toward the 3', (tester) async {
      final existing = [
        for (var i = 1; i <= 2; i++)
          BodyPhoto(
            id: 'p$i',
            entryId: 'a',
            pose: i == 1 ? BodyPose.front : BodyPose.side,
            createdAt: DateTime.utc(2026, 12, 10, i),
          ),
      ];
      final entry = BodyEntry(
        id: 'a',
        measuredAt: DateTime.utc(2026, 12, 10, 8),
        values: const {BodyMetric.weight: 81},
        createdAt: DateTime.utc(2026, 12, 10),
        updatedAt: DateTime.utc(2026, 12, 10),
      );
      await tester.pumpApp(
        sheet(initial: entry, picker: picker, existing: existing),
      );
      expect(find.byKey(const Key('body_photo_existing_p1')), findsOneWidget);
      expect(find.byKey(const Key('body_photo_existing_p2')), findsOneWidget);
      await addPhoto(tester);
      expect(find.byKey(const Key('body_add_photo')), findsNothing);
      // Remove the first saved photo (its row is the first remove button).
      await tester.ensureVisible(find.byKey(const Key('body_photo_remove_1')));
      await tester.tap(find.byKey(const Key('body_photo_remove_1')));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('body_photo_existing_p1')), findsNothing);
      await tester.ensureVisible(find.byKey(const Key('body_save')));
      await tester.tap(find.byKey(const Key('body_save')));
      await tester.pumpAndSettle();
      expect(saved.single.photos.removeIds, {'p1'});
      expect(saved.single.photos.add, hasLength(1));
    });

    testWidgets('the Date row puts the date at the END of the row', (
      tester,
    ) async {
      await tester.pumpApp(sheet(picker: picker));
      final row = tester.getRect(find.byKey(const Key('body_date_row')));
      final value = tester.getRect(find.byKey(const Key('body_date_value')));
      // LTR: the value's right edge is the row's right edge.
      expect(value.right, closeTo(row.right, 1));
      final label = tester.getRect(find.text(l10nEn.bodyDate));
      expect(value.left, greaterThan(label.right));
    });
  });
}

/// Every metric of the "more" and "InBody" groups, for the open-both test.
abstract final class BodyMetricGroupsForTest {
  static const List<BodyMetric> all = [
    BodyMetric.bodyFat,
    BodyMetric.muscle,
    BodyMetric.waist,
    BodyMetric.chest,
    BodyMetric.hips,
    BodyMetric.arm,
    BodyMetric.thigh,
    BodyMetric.neck,
    BodyMetric.bodyWater,
    BodyMetric.visceralFat,
    BodyMetric.bmr,
    BodyMetric.inbodyScore,
  ];
}
