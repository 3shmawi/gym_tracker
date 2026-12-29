import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

/// Every error the UI can show, independent of where it came from
/// (Supabase, HTTP, platform). Repositories return these inside a `Result`
/// instead of throwing.
@immutable
sealed class AppFailure implements Exception {
  const new([this.cause]);

  /// The original error, for logs and monitoring — never shown to users.
  final Object? cause;

  /// Worth retrying automatically (the device or server may recover).
  bool get isRetryable => false;

  /// Maps any thrown error to a failure.
  static AppFailure from(Object error) => switch (error) {
    AppFailure() => error,
    SocketException() || HttpException() => NetworkFailure(error),
    TimeoutException() => TimeoutFailure(error),
    AuthRetryableFetchException() => NetworkFailure(error),
    AuthApiException() when AuthCodeFailure.of(error) != null =>
      AuthCodeFailure.of(error)!,
    AuthException() => UnauthorizedFailure(error),
    FunctionsFetchException() => NetworkFailure(error),
    FunctionException(:final status) when status == 401 || status == 403 =>
      UnauthorizedFailure(error),
    FunctionException(:final status) when status == 404 => NotFoundFailure(
      error,
    ),
    FunctionException(:final status) when status >= 500 => ServerFailure(error),
    FunctionException() => UnknownFailure(error),
    PostgrestException(code: 'P0001', message: 'plan_changed') =>
      PlanChangedFailure(error),
    PostgrestException(code: 'PGRST116') => NotFoundFailure(error),
    PostgrestException(code: '42501') => UnauthorizedFailure(error),
    PostgrestException(:final String code)
        when code.startsWith('22') || code == '54000' =>
      ValidationFailure(error),
    PostgrestException() => ServerFailure(error),
    FormatException() => ValidationFailure(error),
    _ => UnknownFailure(error),
  };
}

/// Not a bug: no network, a timeout, or a server (or the gateway in front of
/// it) that is down for a moment (HTTP 502, 503, 504). Not sent to
/// monitoring: the app shows offline or tries again.
bool isOutage(Object error) {
  if (error is PostgrestException) {
    return const {'502', '503', '504'}.contains(error.code);
  }
  if (error is FunctionException) {
    return const {502, 503, 504}.contains(error.status);
  }
  final failure = AppFailure.from(error);
  return failure is NetworkFailure || failure is TimeoutFailure;
}

/// No internet or the host can't be reached.
final class NetworkFailure extends AppFailure {
  const new([super.cause]);

  @override
  bool get isRetryable => true;
}

final class TimeoutFailure extends AppFailure {
  const new([super.cause]);

  @override
  bool get isRetryable => true;
}

/// Not signed in, session expired, or not allowed (RLS).
final class UnauthorizedFailure extends AppFailure {
  const new([super.cause]);
}

final class NotFoundFailure extends AppFailure {
  const new([super.cause]);
}

/// Invalid input or data in an unexpected shape.
final class ValidationFailure extends AppFailure {
  const new([super.cause]);
}

final class ServerFailure extends AppFailure {
  const new([super.cause]);

  @override
  bool get isRetryable => true;
}

final class UnknownFailure extends AppFailure {
  const new([super.cause]);
}

/// Why a gym invite code was refused. None of them says whether a code ever
/// existed beyond these reasons (docs/decisions/gym_accounts.md §5).
enum InviteProblem {
  /// Unknown, damaged or not an Azm code.
  invalid,

  /// Past its 7 days, or revoked: either way the captain must make a new one.
  expired,

  /// Already used on another phone.
  used,

  /// This account cannot take this code (it is already in the gym, or the
  /// code no longer fits its member).
  conflict,

  /// Too many wrong tries: wait a few minutes.
  throttled,
}

final class InviteFailure extends AppFailure {
  const new(this.problem, [super.cause]);

  final InviteProblem problem;
}

/// Why the AI guide gave no answer (docs/designs/in_app_guide.md §7.2).
/// None of them carries the question.
enum GuideProblem {
  /// Not signed in (401).
  signedOut,

  /// Today's questions are used (429 `quota`).
  quota,

  /// The model is busy (429 `busy`).
  busy,

  /// Not offered in this region (451).
  region,

  /// Switched off or not set up on the server (503).
  unavailable,

  /// The model failed, timed out or gave an empty answer (502, 504).
  failed,
}

final class GuideFailure extends AppFailure {
  const new(this.problem, [super.cause]);

  final GuideProblem problem;
}

/// Why a coach's join link did not send a request. Not about the code: the
/// code was fine (docs/designs/online_coaching.md §6.1).
enum CoachRequestProblem {
  /// The coach has too many open requests (`requests_full`, 409).
  requestsFull,

  /// This person sent 3 requests in 24 hours (`too_many_requests`, 429).
  tooManyRequests,
}

final class CoachRequestFailure extends AppFailure {
  const new(this.problem, [super.cause]);

  final CoachRequestProblem problem;
}

/// Why the server refused a gym card code (a link code from the desk, or the
/// gym's check-in code). The reply of `link_gym_card` and `checkin_request`
/// (`{ok:false, error}`); none of them says more than this about a code.
enum GymCardProblem {
  /// Unknown, damaged or not a code of this kind.
  invalidCode,

  /// A link code past its 24 hours.
  expired,

  /// A link code already used.
  used,

  /// The person is not an active member of that gym in Azm.
  notMember,

  /// The caller already has a different card linked in this gym.
  alreadyLinked,

  /// This card is linked to another account.
  cardTaken,

  /// A check-in needs a linked card.
  notLinked,

  /// Too many wrong tries: wait a little.
  tooManyAttempts;

  /// The server's word for each, `null` for one this app does not know.
  static GymCardProblem? fromWire(Object? word) => switch (word) {
    'invalid_code' => GymCardProblem.invalidCode,
    'expired' => GymCardProblem.expired,
    'used' => GymCardProblem.used,
    'not_member' => GymCardProblem.notMember,
    'already_linked' || 'you_have_card' => GymCardProblem.alreadyLinked,
    'card_taken' => GymCardProblem.cardTaken,
    'not_linked' => GymCardProblem.notLinked,
    'too_many_attempts' => GymCardProblem.tooManyAttempts,
    _ => null,
  };
}

final class GymCardFailure extends AppFailure {
  const new(this.problem, [super.cause]);

  final GymCardProblem problem;
}

/// Why the server refused a member request (a renewal by transfer, or a
/// freeze) or its cancel: the `error` word of `member_request_create` and
/// `member_request_cancel` (docs/designs/member_requests.md R9). None of them
/// carries what the member typed.
enum MemberRequestProblem {
  /// The member has no linked card at this gym.
  noCard,

  /// The gym does not take this kind of request in the app.
  notEnabled,

  /// One request of this kind is already open.
  limitOpen,

  /// Five requests in the last 24 hours.
  limitDaily,

  /// The package was removed or made private since the list was shown.
  packageUnavailable,

  /// The way of paying is not one the gym set.
  badMethod,
  badPayer,
  badReference,
  badReason,

  /// A freeze needs a running subscription.
  notActive,

  /// Cancel: not the member's request, or it does not exist.
  notFound,

  /// Cancel: the gym already decided it.
  notOpen,
  alreadyDecided,
  badText;

  /// The server's word for each, `null` for one this app does not know.
  static MemberRequestProblem? fromWire(Object? word) => switch (word) {
    'no_card' => MemberRequestProblem.noCard,
    'not_enabled' => MemberRequestProblem.notEnabled,
    'limit_open' => MemberRequestProblem.limitOpen,
    'limit_daily' => MemberRequestProblem.limitDaily,
    'package_unavailable' => MemberRequestProblem.packageUnavailable,
    'bad_method' => MemberRequestProblem.badMethod,
    'bad_payer' => MemberRequestProblem.badPayer,
    'bad_reference' => MemberRequestProblem.badReference,
    'bad_reason' => MemberRequestProblem.badReason,
    'not_active' => MemberRequestProblem.notActive,
    'not_found' => MemberRequestProblem.notFound,
    'not_open' => MemberRequestProblem.notOpen,
    'already_decided' => MemberRequestProblem.alreadyDecided,
    'bad_text' => MemberRequestProblem.badText,
    _ => null,
  };
}

final class MemberRequestFailure extends AppFailure {
  const new(this.problem, [super.cause]);

  final MemberRequestProblem problem;
}

/// Why the server refused a weekly check-in (`submit_checkin`, migration
/// 0058). None of them carries what the person wrote.
enum CheckinProblem {
  /// The window is not open (not yet, or already closed).
  closed,

  /// Sent 20 times already (at most that many a day).
  tooMany,

  /// The measurement to share is not on the account (not synced yet), is
  /// deleted or is older than 10 days.
  invalidEntry,

  /// A picked photo is not on this phone any more and not on the account
  /// (set by the app, never by the server).
  photosMissing;

  /// The server's word for each, `null` for one this app does not know.
  static CheckinProblem? fromWire(Object? word) => switch (word) {
    'closed' => CheckinProblem.closed,
    'too_many' => CheckinProblem.tooMany,
    'invalid_entry' => CheckinProblem.invalidEntry,
    _ => null,
  };
}

final class CheckinFailure extends AppFailure {
  const new(this.problem, [super.cause]);

  final CheckinProblem problem;
}

/// Why the server refused a message action (`send_coach_message`,
/// `delete_my_message`, migration 0060). None of them carries the text.
enum MessageProblem {
  /// The coach paused messages from this client.
  muted,

  /// Too many messages in the last hour (or the coach's space today).
  rateLimited,

  /// The message is older than the 24 hours it can be deleted in.
  tooLate,

  /// The text or the reason is not one the server accepts.
  invalid,

  /// The thread, the message or the right to use it is gone (the person
  /// left, the coach closed the space).
  notFound;

  /// The server's word for each, `null` for one this app does not know.
  static MessageProblem? fromWire(Object? word) => switch (word) {
    'muted' => MessageProblem.muted,
    'rate_limited' => MessageProblem.rateLimited,
    'too_late' => MessageProblem.tooLate,
    'invalid' => MessageProblem.invalid,
    'not_found' => MessageProblem.notFound,
    _ => null,
  };

  /// One word for analytics and the store.
  String get wire => switch (this) {
    MessageProblem.muted => 'muted',
    MessageProblem.rateLimited => 'rate_limited',
    MessageProblem.tooLate => 'too_late',
    MessageProblem.invalid => 'invalid',
    MessageProblem.notFound => 'not_found',
  };
}

final class MessageFailure extends AppFailure {
  const new(this.problem, [super.cause]);

  final MessageProblem problem;
}

/// Account deletion refused: the person is the only owner of these gyms,
/// which still have members. They hand the gym over or delete it first.
final class LastOwnerFailure extends AppFailure {
  const new(this.gymNames, [super.cause]);

  final List<String> gymNames;
}

/// The gym's plan changed on the server since this phone last saw it
/// (`save_plan` → `plan_changed`): the phone's edit was dropped, the captain's
/// version wins (docs/decisions/gym_accounts.md §11).
final class PlanChangedFailure extends AppFailure {
  const new([super.cause]);
}

/// Notes can't be used: no notes store this start (the phone's database
/// didn't open), or the phone holds the most notes it may
/// (docs/designs/notes.md §2).
enum NotesProblem { unavailable, limitReached }

final class NotesFailure extends AppFailure {
  const new(this.problem, [super.cause]);

  final NotesProblem problem;
}

/// Body measurements can't be used: no store this start (the phone's database
/// didn't open).
final class BodyUnavailableFailure extends AppFailure {
  const new([super.cause]);
}

/// Nutrition can't be used: no store this start (the phone's database
/// didn't open).
final class NutritionUnavailableFailure extends AppFailure {
  const new([super.cause]);
}

/// Why a measurement or photo consent (docs/designs/body_consent.md) was not
/// recorded, or why something may not leave the phone without one.
enum BodyConsentProblem {
  /// The text on screen is not the one in force: update the app.
  outdated,

  /// No text is published on the server yet.
  notReady,

  /// Too many answers today.
  tooMany,

  /// Nothing may be sent before the member says yes.
  required,
}

final class BodyConsentFailure extends AppFailure {
  const new(this.problem, [super.cause]);

  final BodyConsentProblem problem;
}

/// The phone holds the most live measurements it may (5,000).
final class BodyLimitFailure extends AppFailure {
  const new([super.cause]);
}

/// The measurement was written by the member's gym: it can be deleted, not
/// edited.
final class BodyGymEntryFailure extends AppFailure {
  const new([super.cause]);
}

/// The member holds the most photos they may (3 per measurement, 300).
final class BodyPhotoLimitFailure extends AppFailure {
  const new([super.cause]);
}

/// A progress photo that can't be used: not an image, too big or damaged.
final class BodyPhotoInvalidFailure extends AppFailure {
  const new([super.cause]);
}

/// What went wrong with an email code (sign-in for backup). One of three
/// things a person can act on; anything else is a normal failure.
enum AuthCodeProblem {
  /// The code is wrong or has expired (the server says the same for both).
  wrongOrExpired,

  /// Too many tries or too many emails: wait a little.
  tooMany,

  /// This email already belongs to another account (an anonymous gym
  /// account cannot take it: the person can sign in to that account instead).
  emailTaken,
}

final class AuthCodeFailure extends AppFailure {
  const new(this.problem, [super.cause]);

  final AuthCodeProblem problem;

  /// The problem a Supabase Auth error names, by its documented code
  /// (`otp_expired`, `over_email_send_rate_limit`, `email_exists`, 429).
  static AuthCodeFailure? of(AuthApiException error) {
    final code = error.code ?? '';
    final problem = switch (code) {
      'otp_expired' => AuthCodeProblem.wrongOrExpired,
      'over_email_send_rate_limit' ||
      'over_request_rate_limit' => AuthCodeProblem.tooMany,
      'email_exists' || 'identity_already_exists' => AuthCodeProblem.emailTaken,
      _ when error.statusCode == '429' => AuthCodeProblem.tooMany,
      _ => null,
    };
    return problem == null ? null : AuthCodeFailure(problem, error);
  }
}
