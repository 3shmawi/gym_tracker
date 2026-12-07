import 'dart:async';

import 'package:gym_tracker/core/notifications/rest_timer_channel.dart';

/// Records what the app told the Android rest timer, newest last.
class FakeRestTimer implements RestTimer {
  final calls = <String>[];

  /// The rest armed now; null when none.
  DateTime? armedUntil;
  String? title;
  String? body;
  String? runningText;
  int? color;
  bool opened_ = false;

  final _refused = StreamController<void>.broadcast();
  final _opened = StreamController<void>.broadcast();

  /// Android refused the service.
  void refuse() => _refused.add(null);

  /// "Rest over" was tapped while the app ran.
  void tap() => _opened.add(null);

  @override
  Future<void> arm({
    required DateTime endsAt,
    required String title,
    required String body,
    required String runningText,
    required int color,
  }) async {
    calls.add('arm');
    armedUntil = endsAt;
    this.title = title;
    this.body = body;
    this.runningText = runningText;
    this.color = color;
  }

  @override
  Future<void> disarm() async {
    calls.add('disarm');
    armedUntil = null;
  }

  @override
  Future<bool> openedFromRest() async => opened_;

  @override
  Stream<void> get refused => _refused.stream;

  @override
  Stream<void> get opened => _opened.stream;
}
