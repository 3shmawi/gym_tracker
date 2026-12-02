import 'dart:math';

import 'package:flutter_test/flutter_test.dart';
import 'package:gym_tracker/core/ids/uuid.dart';

void main() {
  test('v4 ids have the version and variant bits and differ', () {
    final ids = {for (var i = 0; i < 500; i++) Uuid.v4()};
    expect(ids, hasLength(500));
    expect(ids.every(Uuid.isV4), isTrue);
  });

  test('a seeded random gives the same id (tests only)', () {
    expect(Uuid.v4(Random(1)), Uuid.v4(Random(1)));
  });

  test('isV4 refuses other text', () {
    for (final bad in [
      '',
      'not-a-uuid',
      '00000000-0000-1000-8000-000000000000', // version 1
      "x'; DROP TABLE notes; --",
      '${Uuid.v4()} ',
    ]) {
      expect(Uuid.isV4(bad), isFalse, reason: bad);
    }
  });
}
