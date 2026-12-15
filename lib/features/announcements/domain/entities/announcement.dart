import 'package:meta/meta.dart';

/// One piece of news a gym sent to its members (docs/designs/gym_announcements.md).
///
/// The text is shown as plain text only; the server already cleaned it.
@immutable
class Announcement {
  const new({
    required this.id,
    required this.title,
    required this.body,
    required this.createdAt,
  });

  /// The item of a `my_announcements` reply, or null when it has the wrong
  /// shape (so one odd item never hides the others).
  static Announcement? tryParse(Object? json) {
    if (json is! Map) return null;
    final id = json['id'];
    final title = json['title'];
    final body = json['body'];
    final at = json['created_at'];
    if (id is! String || id.isEmpty || id.length > 64) return null;
    if (title is! String || title.isEmpty || title.runes.length > 200) {
      return null;
    }
    if (body is! String || body.isEmpty || body.runes.length > 2000) {
      return null;
    }
    if (at is! String) return null;
    final when = DateTime.tryParse(at);
    if (when == null) return null;
    return Announcement(id: id, title: title, body: body, createdAt: when);
  }

  final String id;
  final String title;
  final String body;
  final DateTime createdAt;

  @override
  bool operator ==(Object other) =>
      other is Announcement &&
      other.id == id &&
      other.title == title &&
      other.body == body &&
      other.createdAt == createdAt;

  @override
  int get hashCode => Object.hash(id, title, body, createdAt);
}

/// `0`, `1-5`, `6-20` or `21+`: the only count analytics gets.
String announcementCountBucket(int count) => switch (count) {
  <= 0 => '0',
  <= 5 => '1-5',
  <= 20 => '6-20',
  _ => '21+',
};
