import 'package:flutter_test/flutter_test.dart';
import 'package:gym_tracker/features/gym/data/repositories/supabase_signal_source.dart';
import 'package:gym_tracker/features/gym/domain/entities/gym_signal.dart';

const _person = '11111111-1111-4111-8111-111111111111';
const _gymA = '22222222-2222-4222-8222-222222222222';
const _gymB = '33333333-3333-4333-8333-333333333333';

class _FakeChannel implements SignalChannel {
  new(this.topic);

  final String topic;
  void Function(Map<String, Object?> message)? onMessage;
  void Function()? onFailure;
  bool closed = false;
  Exception? closeError;

  @override
  void listen(
    void Function(Map<String, Object?> message) onMessage,
    void Function() onFailure,
  ) {
    this.onMessage = onMessage;
    this.onFailure = onFailure;
  }

  @override
  Future<void> close() async {
    closed = true;
    if (closeError case final error?) throw error;
  }

  void send(Object? payload) =>
      onMessage!({'type': 'broadcast', 'event': 'changed', 'payload': payload});
}

void main() {
  late List<_FakeChannel> opened;
  late String? person;
  late Exception? openError;
  late Exception? personError;

  SupabaseSignalSource source({int maxFailures = 3}) => SupabaseSignalSource(
    open: (topic) {
      if (openError case final error?) throw error;
      final channel = _FakeChannel(topic);
      opened.add(channel);
      return channel;
    },
    personId: () async {
      if (personError case final error?) throw error;
      return person;
    },
    maxFailures: maxFailures,
  );

  List<String> topics() => [for (final c in opened) c.topic];
  Iterable<_FakeChannel> open() => opened.where((c) => !c.closed);

  setUp(() {
    opened = [];
    person = _person;
    openError = null;
    personError = null;
  });

  group('parse', () {
    test('a kind the phone uses', () {
      for (final signal in GymSignal.values) {
        expect(
          SupabaseSignalSource.parse({
            'payload': {'kind': signal.name},
          }),
          signal,
        );
      }
    });

    test('hostile or odd payloads are dropped', () {
      expect(SupabaseSignalSource.parse(null), isNull);
      expect(SupabaseSignalSource.parse('card'), isNull);
      expect(SupabaseSignalSource.parse(const <Object?>[]), isNull);
      expect(SupabaseSignalSource.parse({'payload': null}), isNull);
      expect(SupabaseSignalSource.parse({'payload': 'card'}), isNull);
      expect(
        SupabaseSignalSource.parse({'payload': <String, Object?>{}}),
        isNull,
      );
      expect(
        SupabaseSignalSource.parse({
          'payload': {'kind': null},
        }),
        isNull,
      );
      expect(
        SupabaseSignalSource.parse({
          'payload': {'kind': 7},
        }),
        isNull,
      );
      expect(
        SupabaseSignalSource.parse({
          'payload': {'kind': 'desk'},
        }),
        isNull,
      );
      expect(
        SupabaseSignalSource.parse({
          'payload': {'kind': 'card; drop table'},
        }),
        isNull,
      );
      expect(
        SupabaseSignalSource.parse({
          'payload': {'kind': 'x' * 10240},
        }),
        isNull,
      );
      expect(
        SupabaseSignalSource.parse({
          'payload': {'kind': '${'c' * 10240}card'},
        }),
        isNull,
      );
    });
  });

  group('join and leave', () {
    test('joins the person and each gym, and passes the signals on', () async {
      final s = source();
      final got = <GymSignal>[];
      final sub = s.signals.listen(got.add);
      addTearDown(sub.cancel);

      await s.join(gymIds: {_gymA});
      expect(topics(), ['person:$_person', 'members:$_gymA']);

      opened[0].send({'kind': 'requests'});
      opened[1].send({'kind': 'news'});
      opened[1].send('nonsense');
      opened[1].send({'kind': 'x' * 10240});
      opened[1].send(null);
      await Future<void>.delayed(Duration.zero);
      expect(got, [GymSignal.requests, GymSignal.news]);
    });

    test('the same gyms again change nothing', () async {
      final s = source();
      await s.join(gymIds: {_gymA});
      await s.join(gymIds: {_gymA});
      expect(opened, hasLength(2));
      expect(open(), hasLength(2));
    });

    test('another gym: the old channel closes, the new one opens', () async {
      final s = source();
      await s.join(gymIds: {_gymA});
      await s.join(gymIds: {_gymB});
      expect(topics(), ['person:$_person', 'members:$_gymA', 'members:$_gymB']);
      expect(opened[1].closed, isTrue);
      expect(opened[0].closed, isFalse);
      expect(open().map((c) => c.topic), ['person:$_person', 'members:$_gymB']);
    });

    test(
      'leave closes everything; joining again opens fresh channels',
      () async {
        final s = source();
        await s.join(gymIds: {_gymA});
        await s.leave();
        expect(open(), isEmpty);
        await s.join(gymIds: {_gymA});
        expect(open().map((c) => c.topic), [
          'person:$_person',
          'members:$_gymA',
        ]);
        expect(opened, hasLength(4));
      },
    );

    test('ids that are not UUIDs are never turned into a topic', () async {
      final s = source();
      await s.join(
        gymIds: {'g1', '$_gymA:x', 'members:$_gymA', '', 'a' * 5000, _gymB},
      );
      expect(topics(), ['person:$_person', 'members:$_gymB']);
    });

    test('nobody signed in: nothing to listen to', () async {
      person = null;
      final s = source();
      await s.join(gymIds: {_gymA});
      expect(opened, isEmpty);
    });

    test('a person id that is not a UUID is refused', () async {
      person = 'abc';
      final s = source();
      await s.join(gymIds: {_gymA});
      expect(opened, isEmpty);
    });

    test('a late message after leaving is harmless', () async {
      final s = source();
      final got = <GymSignal>[];
      final sub = s.signals.listen(got.add);
      addTearDown(sub.cancel);
      await s.join(gymIds: const {});
      final channel = opened.single;
      await s.leave();
      // A late message on a closed channel still can't hurt: it is only a
      // hint to read again.
      channel.send({'kind': 'card'});
      await Future<void>.delayed(Duration.zero);
      expect(got, [GymSignal.card]);
    });
  });

  group('never throws', () {
    test('the person cannot be read', () async {
      personError = Exception('offline');
      final s = source();
      await s.join(gymIds: {_gymA});
      await s.leave();
      expect(opened, isEmpty);
    });

    test('a channel cannot be opened', () async {
      openError = Exception('socket');
      final s = source();
      await s.join(gymIds: {_gymA});
      expect(opened, isEmpty);
      // The next join (a resume) tries again.
      openError = null;
      await s.join(gymIds: {_gymA});
      expect(topics(), ['person:$_person', 'members:$_gymA']);
    });

    test('a channel that cannot be closed', () async {
      final s = source();
      await s.join(gymIds: {_gymA});
      opened[0].closeError = Exception('boom');
      await s.leave();
      expect(open().map((c) => c.topic), isNot(contains('person:$_person')));
    });

    test('a channel the server keeps refusing is closed', () async {
      final s = source();
      await s.join(gymIds: {_gymA});
      final refused = opened[1];
      refused.onFailure!();
      refused.onFailure!();
      await Future<void>.delayed(Duration.zero);
      expect(refused.closed, isFalse);
      refused.onFailure!();
      await Future<void>.delayed(Duration.zero);
      expect(refused.closed, isTrue);
      // The other one is left alone.
      expect(opened[0].closed, isFalse);
    });
  });
}
