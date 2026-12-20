import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:gym_tracker/core/network/app_failure.dart';
import 'package:gym_tracker/core/ui/app_ui.dart';
import 'package:gym_tracker/core/widgets/state_views.dart';
import 'package:gym_tracker/features/body/domain/entities/body_entry.dart';
import 'package:gym_tracker/features/body/domain/entities/body_metric.dart';
import 'package:gym_tracker/features/body/domain/entities/body_photo.dart';
import 'package:gym_tracker/features/body/domain/entities/body_units.dart';
import 'package:gym_tracker/features/body/presentation/body_photos_controller.dart';
import 'package:gym_tracker/features/body/presentation/body_photos_view.dart';
import 'package:gym_tracker/features/body/presentation/widgets/body_compare_sheet.dart';

import '../../../helpers/pump_app.dart';
import '../../../helpers/ui_check.dart';

final DateTime _now = DateTime.utc(2026, 12, 19, 12);

/// A 1×1 PNG: enough for `Image.memory` to decode.
final Uint8List _png = base64Decode(
  'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mNk+M9QDw'
  'ADhgGAWjR9awAAAABJRU5ErkJggg==',
);

BodyEntry _entry(String id, int daysAgo, double kg) {
  final t = _now.subtract(Duration(days: daysAgo));
  return BodyEntry(
    id: id,
    measuredAt: t,
    values: {BodyMetric.weight: kg},
    createdAt: t,
    updatedAt: t,
  );
}

BodyPhoto _photo(
  String id,
  String entryId,
  BodyPose pose, {
  bool local = true,
}) => BodyPhoto(
  id: id,
  entryId: entryId,
  pose: pose,
  createdAt: _now,
  hasLocalFile: local,
);

BodyPhotosData _data() => BodyPhotosData(
  photos: [
    _photo('p1', 'e1', BodyPose.front),
    _photo('p2', 'e1', BodyPose.side, local: false),
    _photo('p3', 'e2', BodyPose.front),
    _photo('p4', 'e3', BodyPose.front),
  ],
  entries: {
    'e1': _entry('e1', 0, 81),
    'e2': _entry('e2', 30, 83.5),
    'e3': _entry('e3', 90, 86),
  },
  units: BodyUnits.metric,
  now: _now,
);

Widget view(
  AsyncValue<BodyPhotosData> state, {
  VoidCallback? onRetry,
  Future<Uint8List?> Function(String id)? loadBytes,
  Future<bool> Function(String id)? onDownload,
  Future<bool> Function(String id)? onDelete,
  ValueChanged<BodyPose>? onCompared,
}) => BodyPhotosView(
  state: state,
  onRetry: onRetry ?? () {},
  loadBytes: loadBytes ?? (_) async => null,
  onDownload: onDownload ?? (_) async => false,
  onDelete: onDelete ?? (_) async => true,
  onCompared: onCompared,
);

void main() {
  group(BodyPhotosView, () {
    testWidgets('loading', (tester) async {
      await tester.pumpApp(view(const AsyncLoading()));
      expect(find.byType(LoadingView), findsOneWidget);
      expect(find.byKey(const Key('body_photos_compare')), findsNothing);
    });

    testWidgets('empty: says photos stay on the phone, no Compare', (
      tester,
    ) async {
      await tester.pumpApp(
        view(
          AsyncData(
            BodyPhotosData(
              photos: const [],
              entries: const {},
              units: BodyUnits.metric,
              now: _now,
            ),
          ),
        ),
      );
      expect(find.text(l10nEn.bodyPhotosEmptyTitle), findsOneWidget);
      expect(find.text(l10nEn.bodyPhotosEmptyDetail), findsOneWidget);
      expect(find.byKey(const Key('body_photos_compare')), findsNothing);
    });

    testWidgets('error: a retry button that calls back', (tester) async {
      var retried = 0;
      await tester.pumpApp(
        view(
          const AsyncError(BodyUnavailableFailure(), StackTrace.empty),
          onRetry: () => retried++,
        ),
      );
      expect(find.byType(ErrorView), findsOneWidget);
      await tester.tap(find.text(l10nEn.retry));
      expect(retried, 1);
    });

    testWidgets('photos are grouped by day, newest first, with the weight', (
      tester,
    ) async {
      await tester.pumpApp(view(AsyncData(_data())));
      await tester.pump();
      expect(find.byKey(const Key('body_photos_day_0')), findsOneWidget);
      expect(find.byKey(const Key('body_photos_day_1')), findsOneWidget);
      expect(find.byKey(const Key('body_photos_day_2')), findsOneWidget);
      expect(find.byKey(const Key('body_photo_p1')), findsOneWidget);
      expect(find.byKey(const Key('body_photo_p2')), findsOneWidget);
      // Two photos on the newest day.
      expect(
        find.descendant(
          of: find.byKey(const Key('body_photos_day_0')),
          matching: find.byType(InkWell),
        ),
        findsNWidgets(2),
      );
      expect(find.textContaining('81.0'), findsOneWidget);
      expect(find.byKey(const Key('body_photos_compare')), findsOneWidget);
    });

    testWidgets('a photo that is not on this phone says so; tap downloads', (
      tester,
    ) async {
      final downloaded = <String>[];
      var have = false;
      await tester.pumpApp(
        view(
          AsyncData(_data()),
          loadBytes: (id) async => id == 'p2' && have ? _png : null,
          onDownload: (id) async {
            downloaded.add(id);
            have = true;
            return true;
          },
        ),
      );
      await tester.pump();
      expect(find.text(l10nEn.bodyPhotosOnOtherPhone), findsOneWidget);
      expect(find.text(l10nEn.bodyPhotosTapToLoad), findsNWidgets(3));
      await tester.runAsync(() async {
        await tester.tap(find.byKey(const Key('body_photo_p2')));
        await Future<void>.delayed(const Duration(milliseconds: 100));
      });
      await tester.pump();
      expect(downloaded, ['p2']);
      await tester.pump(const Duration(milliseconds: 500));
      expect(find.byKey(const Key('body_photo_zoom')), findsOneWidget);
    });

    testWidgets('a failed download shows nothing new and can be retried', (
      tester,
    ) async {
      var downloads = 0;
      await tester.pumpApp(
        view(
          AsyncData(_data()),
          onDownload: (id) async {
            downloads++;
            return false;
          },
        ),
      );
      await tester.pump();
      await tester.tap(find.byKey(const Key('body_photo_p2')));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('body_photo_zoom')), findsNothing);
      await tester.tap(find.byKey(const Key('body_photo_p2')));
      await tester.pumpAndSettle();
      expect(downloads, 2);
    });

    testWidgets('the viewer zooms and deletes only after a confirmation', (
      tester,
    ) async {
      final deleted = <String>[];
      await tester.pumpApp(
        view(
          AsyncData(_data()),
          loadBytes: (id) async => _png,
          onDelete: (id) async {
            deleted.add(id);
            return true;
          },
        ),
      );
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 50)),
      );
      await tester.pump();
      await tester.tap(find.byKey(const Key('body_photo_p1')));
      await tester.pumpAndSettle();
      expect(find.byType(InteractiveViewer), findsOneWidget);
      await tester.tap(find.byKey(const Key('body_photo_delete')));
      await tester.pumpAndSettle();
      expect(find.text(l10nEn.bodyPhotoDeleteTitle), findsOneWidget);
      expect(deleted, isEmpty);

      // Backing out keeps it.
      await tester.tapAt(const Offset(4, 4));
      await tester.pumpAndSettle();
      expect(deleted, isEmpty);
      expect(find.byType(InteractiveViewer), findsOneWidget);

      await tester.tap(find.byKey(const Key('body_photo_delete')));
      await tester.pumpAndSettle();
      await tester.tap(find.text(l10nEn.bodyPhotoDelete).last);
      await tester.pumpAndSettle();
      expect(deleted, ['p1']);
      expect(find.byType(InteractiveViewer), findsNothing);
    });

    testWidgets('a delete that fails keeps the viewer open', (tester) async {
      await tester.pumpApp(
        view(
          AsyncData(_data()),
          loadBytes: (id) async => _png,
          onDelete: (id) async => false,
        ),
      );
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 50)),
      );
      await tester.pump();
      await tester.tap(find.byKey(const Key('body_photo_p1')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('body_photo_delete')));
      await tester.pumpAndSettle();
      await tester.tap(find.text(l10nEn.bodyPhotoDelete).last);
      await tester.pumpAndSettle();
      expect(find.byType(InteractiveViewer), findsOneWidget);
      expect(
        tester.widget<InteractiveViewer>(find.byType(InteractiveViewer)),
        isNotNull,
      );
    });

    testWidgets('Compare defaults to the oldest and newest day of the pose', (
      tester,
    ) async {
      final compared = <BodyPose>[];
      await tester.pumpApp(view(AsyncData(_data()), onCompared: compared.add));
      await tester.pump();
      await tester.tap(find.byKey(const Key('body_photos_compare')));
      await tester.pumpAndSettle();
      expect(find.byType(BodyCompareSheet), findsOneWidget);
      expect(find.byKey(const Key('body_compare_left')), findsOneWidget);
      expect(find.byKey(const Key('body_compare_right')), findsOneWidget);
      expect(find.byKey(const Key('body_compare_need_two')), findsNothing);
      // Front has three days; the weight of each end is shown.
      expect(find.textContaining('86.0'), findsWidgets);
      expect(find.textContaining('81.0'), findsWidgets);
      expect(compared, [BodyPose.front]);
    });

    testWidgets('a pose with one day asks for a second photo', (tester) async {
      await tester.pumpApp(view(AsyncData(_data())));
      await tester.pump();
      await tester.tap(find.byKey(const Key('body_photos_compare')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('body_compare_pose_side')));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('body_compare_need_two')), findsOneWidget);
    });
  });

  screensUiTests({
    'body_photos_empty': () => view(
      AsyncData(
        BodyPhotosData(
          photos: const [],
          entries: const {},
          units: BodyUnits.metric,
          now: _now,
        ),
      ),
    ),
    'body_photos_error': () =>
        view(const AsyncError(BodyUnavailableFailure(), StackTrace.empty)),
    // No picture bytes: the tiles are the quiet placeholders, so the
    // screenshots never depend on image decoding.
    'body_photos_data': () => view(AsyncData(_data())),
    // The compare sheet: the oldest and the newest front photo, with the
    // weight of each day (no picture bytes: quiet placeholders).
    'body_photos_compare': () => AppScaffold(
      body: BodyCompareSheet(
        days: _data().days,
        units: BodyUnits.metric,
        loadBytes: (_) async => null,
      ),
    ),
  });
}
