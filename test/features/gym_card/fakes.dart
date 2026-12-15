import 'dart:async';

import 'package:gym_tracker/core/network/result.dart';
import 'package:gym_tracker/core/screen_brightness/screen_brightness_control.dart';
import 'package:gym_tracker/features/gym_card/domain/entities/checkin_code.dart';
import 'package:gym_tracker/features/gym_card/domain/entities/checkin_result.dart';
import 'package:gym_tracker/features/gym_card/domain/entities/gym_card.dart';
import 'package:gym_tracker/features/gym_card/domain/entities/link_code.dart';
import 'package:gym_tracker/features/gym_card/domain/repositories/gym_card_reminders.dart';
import 'package:gym_tracker/features/gym_card/domain/repositories/gym_card_repository.dart';

/// A valid link code and a valid check-in QR text, for tests.
final LinkCode testLinkCode = LinkCode.tryParse('K7M2QX')!;
const testCheckinText = 'azm-checkin:ABCDEFGHJKMNPQRS';
final CheckinCode testCheckinCode = CheckinCode.fromScan(testCheckinText)!;

/// A card with everything a card can show.
GymCard sampleCard({
  String name = 'Ahmed Samir',
  String barcode = 'MX-1048-7Q',
  String? packageName = '3 months',
  DateTime? endDate,
  int? sessionsLeft = 21,
  CardStatus status = CardStatus.active,
  DateTime? asOf,
}) => GymCard(
  barcode: barcode,
  name: name,
  packageName: packageName,
  endDate: endDate ?? DateTime(2027, 2, 10),
  sessionsLeft: sessionsLeft,
  status: status,
  asOf: asOf ?? DateTime.utc(2026, 12, 14, 16, 12),
);

/// The "now" of the screenshots and the days-left line.
final DateTime sampleNow = DateTime(2026, 12, 14, 18);

/// A gym card server that answers from a script and remembers what it was
/// asked.
class FakeGymCardRepository implements GymCardRepository {
  new({
    this.linkResult,
    this.unlinkResult = const Success(true),
    this.fetchResult,
    this.checkInResult,
  });

  Result<LinkedGym>? linkResult;
  Result<bool> unlinkResult;
  Result<GymCard?>? fetchResult;
  Result<CheckinResult>? checkInResult;

  final List<LinkCode> linked = [];
  final List<String> unlinked = [];
  final List<String> fetched = [];
  final List<CheckinCode> checkedIn = [];
  Completer<void>? hold;

  @override
  Future<Result<LinkedGym>> link(LinkCode code) async {
    linked.add(code);
    await hold?.future;
    return linkResult ??
        const Success(LinkedGym(gymId: 'g-m1', gymName: 'Iron House'));
  }

  @override
  Future<Result<bool>> unlink(String gymId) async {
    unlinked.add(gymId);
    return unlinkResult;
  }

  @override
  Future<Result<GymCard?>> fetch(String gymId) async {
    fetched.add(gymId);
    await hold?.future;
    return fetchResult ?? Success(sampleCard());
  }

  @override
  Future<Result<CheckinResult>> checkIn(CheckinCode code) async {
    checkedIn.add(code);
    await hold?.future;
    return checkInResult ??
        const Success(
          CheckinResult(alreadyIn: false, hint: CheckinHint.active),
        );
  }
}

/// Records what was asked of the brightness.
class FakeBrightness implements ScreenBrightnessControl {
  final calls = <String>[];

  @override
  Future<void> raise() async => calls.add('raise');

  @override
  Future<void> restore() async => calls.add('restore');
}

/// Records the reminders the app asked for.
class FakeReminders implements GymCardReminders {
  final calls = <String>[];
  List<ReminderNotice> scheduled = [];
  String? channel;

  @override
  Future<void> replace(
    List<ReminderNotice> notices, {
    required String channelName,
  }) async {
    calls.add('replace');
    scheduled = notices;
    channel = channelName;
  }

  @override
  Future<void> cancelAll() async {
    calls.add('cancelAll');
    scheduled = [];
  }
}
