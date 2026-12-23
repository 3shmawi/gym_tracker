import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:gym_tracker/features/guide/domain/entities/guide_action.dart';
import 'package:gym_tracker/features/library/data/exercise_catalog.dart';

void main() {
  final json = jsonDecode(
    File('supabase/functions/guide/actions.json').readAsStringSync(),
  ) as Map<String, dynamic>;

  test('actions.json lists every GuideAction, in order', () {
    final actions = (json['actions'] as List).cast<Map<String, dynamic>>();
    expect(
      actions.map((a) => a['id']).toList(),
      GuideAction.values.map((a) => a.name).toList(),
    );
  });

  test('a param in actions.json matches the action', () {
    final actions = (json['actions'] as List).cast<Map<String, dynamic>>();
    for (final (i, action) in GuideAction.values.indexed) {
      expect(actions[i]['param'], action.param?.name, reason: action.name);
    }
  });

  test('exercises are the catalog ids, in catalog order', () {
    expect(
      (json['exercises'] as List).cast<String>(),
      ExerciseCatalog.all.map((e) => e.id).toList(),
    );
    expect(ExerciseCatalog.all.length, 51);
  });
}
