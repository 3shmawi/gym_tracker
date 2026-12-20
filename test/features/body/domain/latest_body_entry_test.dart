import 'package:flutter_test/flutter_test.dart';
import 'package:gym_tracker/core/network/app_failure.dart';
import 'package:gym_tracker/features/body/domain/entities/body_entry.dart'
    show BodySource;
import 'package:gym_tracker/features/body/domain/usecases/latest_body_entry.dart';

import '../../../helpers/memory_body.dart';
import '../helpers.dart';

void main() {
  final now = DateTime.utc(2026, 12, 19, 12);

  test('the newest measurement of the last 10 days', () async {
    final repo = MemoryBodyRepository();
    for (final e in [
      entry(1, at: DateTime.utc(2026, 12, 12)),
      entry(2, at: DateTime.utc(2026, 12, 17)),
      entry(3, at: DateTime.utc(2026, 12, 15)),
    ]) {
      await repo.upsert(e);
    }
    expect((await LatestBodyEntry(repo)(now))?.id, uuid(2));
  });

  test('nothing in the last 10 days: null', () async {
    final repo = MemoryBodyRepository();
    await repo.upsert(entry(1, at: DateTime.utc(2026, 12, 8, 11)));
    expect(await LatestBodyEntry(repo)(now), isNull);
    await repo.upsert(entry(2, at: DateTime.utc(2026, 12, 9, 12)));
    expect(
      (await LatestBodyEntry(repo)(now))?.id,
      uuid(2),
      reason: 'exactly 10 days still counts',
    );
  });

  test('a deleted entry is not offered', () async {
    final repo = MemoryBodyRepository();
    await repo.upsert(entry(1, at: DateTime.utc(2026, 12, 17)));
    await repo.markDeleted(uuid(1));
    expect(await LatestBodyEntry(repo)(now), isNull);
  });

  test(
    "the gym's entries count too (they are the person's own rows)",
    () async {
      final repo = MemoryBodyRepository();
      await repo.upsert(
        entry(4, at: DateTime.utc(2026, 12, 18), source: BodySource.gym),
      );
      expect((await LatestBodyEntry(repo)(now))?.id, uuid(4));
    },
  );

  test('an unavailable store is no entry', () async {
    final repo = MemoryBodyRepository()
      ..failWith = const BodyUnavailableFailure();
    expect(await LatestBodyEntry(repo)(now), isNull);
  });
}
