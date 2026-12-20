import 'package:flutter/foundation.dart' show listEquals;
import 'package:meta/meta.dart';

/// Where the person stands with this week's check-in
/// (`my_checkin_state`, migration 0058).
///
/// The window runs over the coach's local days: [due] is the weekday the
/// coach chose, the window is that day and the two after it ([closesOn]). Only
/// dates and instants cross the wire; nothing here is personal data.
@immutable
class CheckinState {
  const new({
    required this.weekStart,
    required this.due,
    required this.opens,
    required this.closes,
    required this.open,
    required this.submitted,
    this.checkinId,
  });

  /// Reads `{ok: true, week_start, due, opens, closes, open, submitted,
  /// checkin_id}`. Anything of the wrong shape is a `FormatException`.
  factory fromJson(Map<String, Object?> json) {
    if (json['ok'] != true) {
      throw const FormatException('my_checkin_state answer is not ok');
    }
    final weekStart = _date(json['week_start']);
    final due = _date(json['due']);
    final opens = _instant(json['opens']);
    final closes = _instant(json['closes']);
    final open = json['open'];
    final submitted = json['submitted'];
    final id = json['checkin_id'];
    if (weekStart == null ||
        due == null ||
        opens == null ||
        closes == null ||
        open is! bool ||
        submitted is! bool ||
        (id != null && (id is! String || id.isEmpty || id.length > 64)) ||
        (submitted && id == null)) {
      throw const FormatException('unexpected check-in state');
    }
    return CheckinState(
      weekStart: weekStart,
      due: due,
      opens: opens,
      closes: closes,
      open: open,
      submitted: submitted,
      checkinId: id as String?,
    );
  }

  /// The Saturday of the week (a calendar date, no zone).
  final DateTime weekStart;

  /// The day the check-in is due (a calendar date, no zone): its weekday is
  /// the coach's.
  final DateTime due;

  /// UTC instants of the window.
  final DateTime opens;
  final DateTime closes;

  /// The window is open right now (by the server's clock).
  final bool open;

  /// A check-in for this window was already sent.
  final bool submitted;
  final String? checkinId;

  /// The last calendar day of the window: the due day and two more.
  DateTime get closesOn => DateTime(due.year, due.month, due.day + 2);

  /// Where the person is in the window at [now]: before it, in it, after it.
  /// An open window is [CheckinPhase.open] whatever the phone's clock says.
  CheckinPhase phaseAt(DateTime now) {
    if (open) return CheckinPhase.open;
    return now.toUtc().isBefore(opens)
        ? CheckinPhase.notYet
        : CheckinPhase.closed;
  }

  @override
  bool operator ==(Object other) =>
      other is CheckinState &&
      other.weekStart == weekStart &&
      other.due == due &&
      other.opens == opens &&
      other.closes == closes &&
      other.open == open &&
      other.submitted == submitted &&
      other.checkinId == checkinId;

  @override
  int get hashCode =>
      Object.hash(weekStart, due, opens, closes, open, submitted, checkinId);

  @override
  String toString() => 'CheckinState(open: $open, submitted: $submitted)';
}

/// Before, inside or after the window of this week's check-in.
enum CheckinPhase { notYet, open, closed }

/// A `YYYY-MM-DD` date as a calendar date; null for anything else.
DateTime? _date(Object? raw) {
  if (raw is! String || !RegExp(r'^\d{4}-\d{2}-\d{2}').hasMatch(raw)) {
    return null;
  }
  final parsed = DateTime.tryParse(raw.substring(0, 10));
  if (parsed == null) return null;
  return DateTime(parsed.year, parsed.month, parsed.day);
}

DateTime? _instant(Object? raw) =>
    raw is String && raw.length <= 40 ? DateTime.tryParse(raw)?.toUtc() : null;

/// One of the person's own check-ins, as the list shows it. Never printed:
/// [toString] says nothing about what is inside.
@immutable
class Checkin {
  const new({
    required this.id,
    required this.weekStart,
    required this.submittedAt,
    required this.mood,
    this.energy,
    this.sleep,
    this.hunger,
    this.adherence,
    this.notes,
    this.bodyShared = false,
    this.photoIds = const [],
    this.coachReply,
    this.repliedAt,
  });

  /// A row of `coach_checkins` (own rows only; explicit columns). A row with
  /// no id, week, time or a mood outside 1..5 is dropped by the caller
  /// (`null`): a bad row never reaches the screen. Other values of the wrong
  /// kind are read as "not set".
  static Checkin? tryFromJson(Map<String, Object?> json) {
    final id = json['id'];
    final week = _date(json['week_start']);
    final submitted = _instant(json['submitted_at']);
    final mood = _scale(json['mood'], 1, 5, 1);
    if (id is! String ||
        id.isEmpty ||
        id.length > 64 ||
        week == null ||
        submitted == null ||
        mood == null) {
      return null;
    }
    final notes = json['notes'];
    final reply = json['coach_reply'];
    final photoIds = _photoIds(json['photo_ids']);
    return Checkin(
      id: id,
      weekStart: week,
      submittedAt: submitted,
      mood: mood,
      energy: _scale(json['energy'], 1, 5, 1),
      sleep: _scale(json['sleep'], 1, 5, 1),
      hunger: _scale(json['hunger'], 1, 5, 1),
      adherence: _scale(json['adherence'], 0, 100, 10),
      notes: notes is String && notes.length <= 4000 ? notes : null,
      bodyShared: json['entry_id'] is String,
      photoIds: photoIds,
      coachReply: reply is String ? CheckinText.display(reply) : null,
      repliedAt: _instant(json['replied_at']),
    );
  }

  final String id;
  final DateTime weekStart;
  final DateTime submittedAt;
  final int mood;
  final int? energy;
  final int? sleep;
  final int? hunger;
  final int? adherence;
  final String? notes;

  /// The body numbers of a measurement are in this check-in.
  final bool bodyShared;

  /// The photos of a measurement that are in this check-in (at most 3).
  final List<String> photoIds;

  int get photoCount => photoIds.length;
  final String? coachReply;
  final DateTime? repliedAt;

  bool get hasReply => coachReply != null;

  @override
  bool operator ==(Object other) =>
      other is Checkin &&
      other.id == id &&
      other.weekStart == weekStart &&
      other.submittedAt == submittedAt &&
      other.mood == mood &&
      other.energy == energy &&
      other.sleep == sleep &&
      other.hunger == hunger &&
      other.adherence == adherence &&
      other.notes == notes &&
      other.bodyShared == bodyShared &&
      listEquals(other.photoIds, photoIds) &&
      other.coachReply == coachReply &&
      other.repliedAt == repliedAt;

  @override
  int get hashCode => Object.hash(
    id,
    weekStart,
    submittedAt,
    mood,
    energy,
    sleep,
    hunger,
    adherence,
    notes,
    bodyShared,
    Object.hashAll(photoIds),
    coachReply,
    repliedAt,
  );

  /// Nothing the person wrote or measured.
  @override
  String toString() => 'Checkin(replied: $hasReply, body: $bodyShared)';
}

/// The `photo_ids` of a row: a list of at most 3 UUIDs. Anything else is
/// "none" (a bad row is never shown half).
List<String> _photoIds(Object? raw) {
  if (raw is! List || raw.length > CheckinDraft.maxPhotos) return const [];
  final ids = <String>[];
  for (final item in raw) {
    if (item is! String || !CheckinDraft.isUuid(item)) return const [];
    ids.add(item);
  }
  return List.unmodifiable(ids);
}

/// An integer in [min]..[max] in steps of [step]; null for anything else
/// (a string, a fraction, out of range).
int? _scale(Object? raw, int min, int max, int step) {
  if (raw is! num || raw != raw.truncate()) return null;
  final n = raw.toInt();
  return n < min || n > max || n % step != 0 ? null : n;
}

/// What the server answered to a sent check-in.
@immutable
class CheckinReceipt {
  const new({required this.id});

  final String id;

  @override
  String toString() => 'CheckinReceipt()';
}

/// The free text rules of a check-in, the same as the server's
/// `private.checkin_text_ok` (migration 0058): 1 to 1000 characters after
/// trimming, no control characters except a new line, no bidi controls (they
/// can reorder what the coach reads).
abstract final class CheckinText {
  static const maxLength = 1000;

  /// Control characters the server refuses (`[[:cntrl:]]` without `\n`): the
  /// C0 range, DEL, the C1 range and the two Unicode line separators.
  static bool _control(int c) =>
      (c < 0x20 && c != 0x0a) ||
      c == 0x7f ||
      (c >= 0x80 && c <= 0x9f) ||
      c == 0x2028 ||
      c == 0x2029;

  /// `U+200E`, `U+200F`, `U+202A..U+202E`, `U+2066..U+2069`.
  static bool _bidi(int c) =>
      c == 0x200e ||
      c == 0x200f ||
      (c >= 0x202a && c <= 0x202e) ||
      (c >= 0x2066 && c <= 0x2069);

  /// [raw] as the app sends it: line breaks as `\n`, trimmed. Empty means
  /// "no notes". Whether it is allowed is [isValid].
  static String clean(String raw) =>
      raw.replaceAll('\r\n', '\n').replaceAll('\r', '\n').trim();

  /// A cleaned, non-empty text the server accepts.
  static bool isValid(String cleaned) => isValidUpTo(cleaned, maxLength);

  /// The same rules with another upper limit (messages: 2000, a report's
  /// note: 500), the server's `private.plain_text_ok(text, max)`.
  static bool isValidUpTo(String cleaned, int max) {
    final length = cleaned.runes.length;
    if (length < 1 || length > max) return false;
    return !cleaned.runes.any((c) => _control(c) || _bidi(c));
  }

  /// A text from the server, ready to show: control and bidi characters
  /// removed (the server refuses them, so this only guards against a changed
  /// server). Null when nothing is left.
  static String? display(String text) {
    final kept = String.fromCharCodes(
      text.runes.where((c) => !_control(c) && !_bidi(c)),
    ).trim();
    return kept.isEmpty ? null : kept;
  }
}

/// What the form can get wrong (`submit_checkin` says `invalid` for each).
enum CheckinDraftProblem {
  mood,
  energy,
  sleep,
  hunger,
  adherence,
  notes,
  entry,
  photos,
}

/// What the person fills in, before it is sent. Validated like the server
/// does; [toString] never prints the notes or the numbers.
@immutable
class CheckinDraft {
  const new({
    required this.mood,
    this.energy,
    this.sleep,
    this.hunger,
    this.adherence,
    this.notes,
    this.entryId,
    this.photoIds = const [],
  });

  /// 1..5, required.
  final int? mood;

  /// 1..5 or not set.
  final int? energy;
  final int? sleep;
  final int? hunger;

  /// 0..100 in steps of 10, or not set.
  final int? adherence;

  /// As typed; cleaned by [CheckinText.clean] when sent.
  final String? notes;

  /// The body entry whose numbers go in (the server copies them).
  final String? entryId;

  /// The photos of that measurement to share with the coach: at most
  /// [maxPhotos], distinct, and only together with an [entryId].
  final List<String> photoIds;

  static const maxPhotos = 3;

  /// A UUID in the canonical text form.
  static bool isUuid(String value) => _uuid.hasMatch(value);

  static final _uuid = RegExp(
    '^[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}'
    r'-[0-9a-fA-F]{4}-[0-9a-fA-F]{12}$',
  );

  /// The notes as they will be sent; null when there are none.
  String? get cleanNotes {
    final raw = notes;
    if (raw == null) return null;
    final cleaned = CheckinText.clean(raw);
    return cleaned.isEmpty ? null : cleaned;
  }

  /// How many of the optional answers are set (energy, sleep, hunger, plan,
  /// notes). For analytics: a count, never the answers.
  int get optionalCount =>
      [energy, sleep, hunger, adherence].nonNulls.length +
      (cleanNotes == null ? 0 : 1);

  /// The first thing the server would refuse, or null when it would accept.
  CheckinDraftProblem? get problem {
    bool bad(int? v, int min, int max, int step) =>
        v != null && (v < min || v > max || v % step != 0);
    final m = mood;
    if (m == null || m < 1 || m > 5) return CheckinDraftProblem.mood;
    if (bad(energy, 1, 5, 1)) return CheckinDraftProblem.energy;
    if (bad(sleep, 1, 5, 1)) return CheckinDraftProblem.sleep;
    if (bad(hunger, 1, 5, 1)) return CheckinDraftProblem.hunger;
    if (bad(adherence, 0, 100, 10)) return CheckinDraftProblem.adherence;
    final text = cleanNotes;
    if (text != null && !CheckinText.isValid(text)) {
      return CheckinDraftProblem.notes;
    }
    final entry = entryId;
    if (entry != null && !_uuid.hasMatch(entry)) {
      return CheckinDraftProblem.entry;
    }
    if (photoIds.isNotEmpty &&
        (entry == null ||
            photoIds.length > maxPhotos ||
            photoIds.toSet().length != photoIds.length ||
            !photoIds.every(isUuid))) {
      return CheckinDraftProblem.photos;
    }
    return null;
  }

  bool get isValid => problem == null;

  /// The `p_payload` of `submit_checkin`: only the keys the server knows,
  /// and only the answers that are set. A key left out clears that answer
  /// when a check-in is sent again. `photo_ids` goes whenever a measurement
  /// is shared (an empty list clears the photos on an edit), never without.
  Map<String, Object?> toPayload() {
    assert(isValid, 'a draft the server would refuse');
    return {
      'mood': mood,
      'energy': ?energy,
      'sleep': ?sleep,
      'hunger': ?hunger,
      'adherence': ?adherence,
      'notes': ?cleanNotes,
      'entry_id': ?entryId,
      if (entryId != null) 'photo_ids': photoIds,
    };
  }

  /// Nothing the person wrote or measured.
  @override
  String toString() => 'CheckinDraft(optional: $optionalCount)';
}
