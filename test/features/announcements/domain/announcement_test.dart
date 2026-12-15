import 'package:flutter_test/flutter_test.dart';
import 'package:gym_tracker/features/announcements/domain/entities/announcement.dart';

void main() {
  Map<String, Object?> json({
    Object? id = 'a1',
    Object? title = 'Hello',
    Object? body = 'World',
    Object? at = '2026-12-14T09:00:00+00:00',
  }) => {'id': id, 'title': title, 'body': body, 'created_at': at};

  group('Announcement.tryParse', () {
    test('reads a good item', () {
      final a = Announcement.tryParse(json())!;
      expect(a.id, 'a1');
      expect(a.title, 'Hello');
      expect(a.body, 'World');
      expect(a.createdAt, DateTime.utc(2026, 12, 14, 9));
    });

    test('wrong shapes are dropped, never thrown', () {
      for (final bad in <Object?>[
        null,
        'text',
        42,
        <Object?>[],
        json(id: 1),
        json(id: ''),
        json(id: 'x' * 65),
        json(title: null),
        json(title: ''),
        json(title: 'x' * 201),
        json(body: 5),
        json(body: ''),
        json(body: 'x' * 2001),
        json(at: 'yesterday'),
        json(at: 3),
      ]) {
        expect(Announcement.tryParse(bad), isNull, reason: '$bad');
      }
    });

    test('hostile text is kept as plain text', () {
      final a = Announcement.tryParse(
        json(
          title: '<b>hi</b>',
          body: "'; drop table x; -- https://evil.example",
        ),
      )!;
      expect(a.title, '<b>hi</b>');
      expect(a.body, contains('https://evil.example'));
    });
  });

  test('count buckets', () {
    expect(announcementCountBucket(0), '0');
    expect(announcementCountBucket(1), '1-5');
    expect(announcementCountBucket(5), '1-5');
    expect(announcementCountBucket(6), '6-20');
    expect(announcementCountBucket(20), '6-20');
    expect(announcementCountBucket(21), '21+');
    expect(announcementCountBucket(50), '21+');
  });
}
