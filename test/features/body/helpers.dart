import 'package:flutter_test/flutter_test.dart';
import 'package:gym_tracker/core/network/result.dart';
import 'package:gym_tracker/features/body/domain/entities/body_entry.dart';
import 'package:gym_tracker/features/body/domain/entities/body_metric.dart';

T ok<T>(Result<T> r) => switch (r) {
  Success(:final value) => value,
  Failed(:final failure) => fail('expected success, got $failure'),
};

String uuid(int i) =>
    '00000000-0000-4000-8000-${i.toRadixString(16).padLeft(12, '0')}';

BodyEntry entry(
  int i, {
  double weight = 81.5,
  BodySource source = BodySource.self,
  DateTime? at,
  DateTime? updatedAt,
  String? note,
  Map<BodyMetric, double>? values,
}) {
  final t = at ?? DateTime.utc(2026, 12).add(Duration(days: i));
  return BodyEntry(
    id: uuid(i),
    measuredAt: t,
    source: source,
    values: values ?? {BodyMetric.weight: weight},
    note: note,
    createdAt: t,
    updatedAt: updatedAt ?? t,
    gymId: source == BodySource.gym ? 'gym-1' : null,
  );
}
