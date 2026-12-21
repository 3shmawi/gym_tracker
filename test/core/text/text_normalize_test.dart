import 'package:flutter_test/flutter_test.dart';
import 'package:gym_tracker/core/text/text_normalize.dart';
import 'package:gym_tracker/features/library/domain/usecases/search_exercises.dart';

void main() {
  test('lower case, one line, single spaces', () {
    expect(TextNormalize.normalize('  Bench\n\tPress  '), 'bench press');
  });

  test('Arabic spellings are unified, diacritics and tatweel removed', () {
    expect(TextNormalize.normalize('أَحمد'), 'احمد');
    expect(TextNormalize.normalize('إلى'), TextNormalize.normalize('الي'));
    expect(TextNormalize.normalize('مدرسة'), 'مدرسه');
    expect(TextNormalize.normalize('جـدول'), 'جدول');
    expect(TextNormalize.normalize('مؤشر'), 'موشر');
    expect(TextNormalize.normalize('شائع'), 'شايع');
  });

  test('control and bidi override characters become spaces', () {
    expect(TextNormalize.normalize('a\u202Eb'), 'a b');
    expect(TextNormalize.normalize('a\x00b'), 'a b');
  });

  test('SearchExercises.normalize is the same function', () {
    for (final s in ['Bench', 'أَدوات', ' x  y ', "'; DROP TABLE", '😀']) {
      expect(SearchExercises.normalize(s), TextNormalize.normalize(s));
    }
  });
}
