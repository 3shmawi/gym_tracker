import 'package:gym_tracker/features/gym/domain/entities/gym.dart';
import 'package:gym_tracker/features/gym/domain/entities/membership.dart';
import 'package:meta/meta.dart';

/// What `redeem_invite` answered: the person joined a gym (200), or a coach
/// link sent a join request the coach has to answer (202).
@immutable
sealed class RedeemOutcome {
  const new();
}

/// A 6-character gym code: the person is a member now.
final class Joined extends RedeemOutcome {
  const new(this.joined);

  final JoinedGym joined;
}

/// An 8-character coach link: a request is waiting for the coach.
final class CoachRequested extends RedeemOutcome {
  const new(this.request);

  final CoachRequest request;
}

/// The coach a join request went to (the `202` answer of `redeem_invite`).
@immutable
class CoachRequest {
  const new({
    required this.requestId,
    required this.coachGymId,
    required this.coachName,
    this.logoPath,
    this.logoUpdatedAt,
    this.brandColor,
  });

  /// Reads the `202` body: `{ok, requested, request_id, coach: {id, name,
  /// logo_path, logo_updated_at, brand_color}}`. Anything of the wrong shape
  /// is a `FormatException`.
  factory fromJson(Map<String, Object?> json) {
    final requestId = json['request_id'];
    final coach = json['coach'];
    if (json['requested'] != true ||
        requestId is! String ||
        requestId.isEmpty ||
        requestId.length > 64 ||
        coach is! Map<String, Object?>) {
      throw const FormatException('coach request answer without request');
    }
    final id = coach['id'];
    final name = coach['name'];
    if (id is! String ||
        id.isEmpty ||
        name is! String ||
        name.trim().isEmpty ||
        name.length > 200) {
      throw const FormatException('coach without id or name');
    }
    return CoachRequest(
      requestId: requestId,
      coachGymId: id,
      coachName: name,
      logoPath: Gym.readLogoPath(id, coach['logo_path']),
      logoUpdatedAt: Gym.readLogoVersion(coach['logo_updated_at']),
      brandColor: Gym.readBrandColor(coach['brand_color']),
    );
  }

  final String requestId;
  final String coachGymId;
  final String coachName;
  final String? logoPath;
  final DateTime? logoUpdatedAt;
  final String? brandColor;

  /// Up to two letters for the logo tile ("Coach Sara" → "CS").
  String get initials => Gym(id: coachGymId, name: coachName).initials;

  @override
  bool operator ==(Object other) =>
      other is CoachRequest &&
      other.requestId == requestId &&
      other.coachGymId == coachGymId &&
      other.coachName == coachName;

  @override
  int get hashCode => Object.hash(requestId, coachGymId, coachName);
}

/// Where a join request stands (`my_coach_join_requests().status`). Anything
/// unknown is [expired]: nothing to wait for.
enum CoachRequestStatus {
  pending,
  accepted,
  declined,
  cancelled,
  expired;

  static CoachRequestStatus fromName(Object? name) =>
      CoachRequestStatus.values.firstWhere(
        (s) => s.name == name,
        orElse: () => CoachRequestStatus.expired,
      );
}

/// One of the person's own join requests, as `my_coach_join_requests()`
/// lists them.
@immutable
class CoachJoinRequest {
  const new({
    required this.id,
    required this.coachGymId,
    required this.coachName,
    required this.status,
    this.createdAt,
  });

  /// A row of the RPC. Wrong shapes throw `FormatException`.
  factory fromJson(Map<String, Object?> json) {
    final id = json['id'];
    final gymId = json['gym_id'];
    final name = json['coach_name'];
    if (id is! String ||
        id.isEmpty ||
        gymId is! String ||
        gymId.isEmpty ||
        name is! String ||
        name.trim().isEmpty) {
      throw const FormatException('join request without id or coach');
    }
    final created = json['created_at'];
    return CoachJoinRequest(
      id: id,
      coachGymId: gymId,
      coachName: name,
      status: CoachRequestStatus.fromName(json['status']),
      createdAt: created is String ? DateTime.tryParse(created) : null,
    );
  }

  final String id;
  final String coachGymId;
  final String coachName;
  final CoachRequestStatus status;
  final DateTime? createdAt;

  bool get isPending => status == CoachRequestStatus.pending;

  String get initials => Gym(id: coachGymId, name: coachName).initials;

  @override
  bool operator ==(Object other) =>
      other is CoachJoinRequest &&
      other.id == id &&
      other.coachGymId == coachGymId &&
      other.coachName == coachName &&
      other.status == status;

  @override
  int get hashCode => Object.hash(id, coachGymId, coachName, status);
}

/// What a client sees about their own coaching (`my_coaching`).
@immutable
class CoachingInfo {
  const new({this.sharesSoloSince, this.contactPhone});

  /// Reads `{ok: true, shares_solo_since, contact_phone}`; wrong shapes throw
  /// `FormatException`. A phone that is not digits (with an optional `+`) is
  /// dropped: it is shown on screen, so it is never trusted blindly.
  factory fromJson(Map<String, Object?> json) {
    if (json['ok'] != true) {
      throw const FormatException('my_coaching answer is not ok');
    }
    final since = json['shares_solo_since'];
    final phone = json['contact_phone'];
    return CoachingInfo(
      sharesSoloSince: since is String ? DateTime.tryParse(since) : null,
      contactPhone: phone is String && _phone.hasMatch(phone) ? phone : null,
    );
  }

  static final _phone = RegExp(r'^\+?[0-9]{6,19}$');

  /// Null: the person's solo workouts are not shared.
  final DateTime? sharesSoloSince;

  /// The phone the coach saved for this client, or null.
  final String? contactPhone;

  bool get sharing => sharesSoloSince != null;

  @override
  bool operator ==(Object other) =>
      other is CoachingInfo &&
      other.sharesSoloSince == sharesSoloSince &&
      other.contactPhone == contactPhone;

  @override
  int get hashCode => Object.hash(sharesSoloSince, contactPhone);
}
