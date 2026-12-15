import 'package:flutter_test/flutter_test.dart';
import 'package:gym_tracker/core/push/supabase_push_token_remote.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

void main() {
  final calls = <String>[];
  Object? answer;
  var throws = false;

  SupabasePushTokenRemote remote() => SupabasePushTokenRemote(
    SupabaseClient('http://localhost', 'anon'),
    rpc: (function, params) async {
      calls.add('$function ${params.keys.join(',')}');
      if (throws) throw StateError('offline');
      return answer;
    },
  );

  setUp(() {
    calls.clear();
    answer = {'ok': true};
    throws = false;
  });

  test('save sends the three arguments and reads {ok:true}', () async {
    expect(
      await remote().save(token: 'abcdefghij', platform: 'android', lang: 'en'),
      isTrue,
    );
    expect(calls, ['push_token_save p_token,p_platform,p_lang']);
  });

  test('save is false for {ok:false}, other shapes and errors', () async {
    for (final reply in <Object?>[
      {'ok': false, 'error': 'invalid'},
      <String, Object?>{},
      'ok',
      null,
    ]) {
      answer = reply;
      expect(
        await remote().save(
          token: 'abcdefghij',
          platform: 'android',
          lang: 'en',
        ),
        isFalse,
      );
    }
    throws = true;
    expect(
      await remote().save(token: 'abcdefghij', platform: 'android', lang: 'en'),
      isFalse,
    );
  });

  test('delete calls its RPC; a bad answer or an error throws', () async {
    await remote().delete('abcdefghij');
    expect(calls, ['push_token_delete p_token']);
    answer = {'ok': false};
    await expectLater(remote().delete('abcdefghij'), throwsFormatException);
    throws = true;
    await expectLater(remote().delete('abcdefghij'), throwsStateError);
  });

  test('without a backend nothing is saved and delete throws', () async {
    const none = UnconfiguredPushTokenRemote();
    expect(
      await none.save(token: 'abcdefghij', platform: 'android', lang: 'en'),
      isFalse,
    );
    await expectLater(none.delete('abcdefghij'), throwsFormatException);
  });
}
