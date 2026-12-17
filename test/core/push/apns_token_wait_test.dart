import 'package:flutter_test/flutter_test.dart';
import 'package:gym_tracker/core/push/firebase_messaging_adapter.dart';

void main() {
  const fast = Duration(milliseconds: 5);

  test('returns as soon as the APNs token appears', () async {
    var reads = 0;
    await waitForApnsToken(
      () async => ++reads < 3 ? null : 'apns-token',
      timeout: const Duration(seconds: 2),
      every: fast,
    );
    expect(reads, 3);
  });

  test('throws no_apns_token when it never appears', () async {
    var reads = 0;
    await expectLater(
      waitForApnsToken(
        () async {
          reads++;
          return null;
        },
        timeout: const Duration(milliseconds: 40),
        every: fast,
      ),
      throwsA(
        isA<StateError>().having((e) => e.message, 'message', 'no_apns_token'),
      ),
    );
    expect(reads, greaterThan(1));
  });

  test('an empty token counts as missing', () async {
    await expectLater(
      waitForApnsToken(
        () async => '',
        timeout: const Duration(milliseconds: 20),
        every: fast,
      ),
      throwsStateError,
    );
  });
}
