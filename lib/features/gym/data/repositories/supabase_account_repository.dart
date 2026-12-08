import 'dart:async';

import 'package:gym_tracker/core/network/app_failure.dart';
import 'package:gym_tracker/core/network/result.dart';
import 'package:gym_tracker/features/gym/domain/entities/account_session.dart';
import 'package:gym_tracker/features/gym/domain/repositories/account_repository.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

/// [AccountRepository] on Supabase Auth and the `delete-account` Edge
/// Function.
class SupabaseAccountRepository implements AccountRepository {
  new(this._client, {this.captchaToken});

  final SupabaseClient _client;

  /// The Turnstile token for the sign-in request, when it is configured.
  final Future<String?> Function()? captchaToken;

  static AccountSession _sessionOf(Session? session) {
    final user = session?.user;
    if (user == null) return AccountSession.signedOut;
    final email = user.email;
    return AccountSession(
      isSignedIn: true,
      isAnonymous: user.isAnonymous,
      email: email == null || email.isEmpty ? null : email,
    );
  }

  @override
  AccountSession get session => _sessionOf(_client.auth.currentSession);

  @override
  Stream<AccountSession> get sessionChanges => _client.auth.onAuthStateChange
      .map((state) => _sessionOf(state.session))
      .distinct();

  @override
  Future<Result<void>> signOut() => guard(_client.auth.signOut, retries: 0);

  @override
  Future<Result<void>> addEmail(String email) => guard(
    () => _client.auth.updateUser(UserAttributes(email: email.trim())),
    retries: 0,
  );

  /// The normalized email the server said is the App Review account (set by
  /// `sendCode`, cleared when it says no or can't be reached).
  String? _reviewEmail;

  static String _normalized(String email) => email.trim().toLowerCase();

  @override
  bool isReviewEmail(String email) =>
      _reviewEmail != null && _reviewEmail == _normalized(email);

  /// Asks `review_sign_in` whether [email] is the review account. Any
  /// problem (offline, 4xx/5xx, odd body) means "no": normal people are
  /// never blocked by it, and nothing about the answer is logged.
  Future<bool> _startReview(String email) async {
    try {
      final response = await _client.functions
          .invoke('review_sign_in', body: {'action': 'start', 'email': email})
          .timeout(const Duration(seconds: 8));
      final data = response.data;
      return response.status == 200 &&
          data is Map &&
          data['ok'] == true &&
          data['review'] == true;
    } on Object {
      return false;
    }
  }

  @override
  Future<Result<void>> sendCode(String email) => guard(() async {
    final address = email.trim();
    // Before the anonymous branch: the review account signs in as itself.
    if (await _startReview(address)) {
      _reviewEmail = _normalized(address);
      return;
    }
    _reviewEmail = null;
    if (_client.auth.currentSession?.user.isAnonymous ?? false) {
      // Same account, made permanent: the code confirms the new email.
      await _client.auth.updateUser(UserAttributes(email: address));
      return;
    }
    await _client.auth.signInWithOtp(
      email: address,
      shouldCreateUser: true,
      captchaToken: await captchaToken?.call(),
    );
  }, retries: 0);

  @override
  Future<Result<void>> verifyCode(String email, String code) => guard(() async {
    if (isReviewEmail(email)) {
      await _verifyReview(email.trim(), code.trim());
      return;
    }
    final anonymous = _client.auth.currentSession?.user.isAnonymous ?? false;
    await _client.auth.verifyOTP(
      type: anonymous ? OtpType.emailChange : OtpType.email,
      email: email.trim(),
      token: code.trim(),
    );
  }, retries: 0);

  /// The review code is checked by the server, which answers with a real
  /// session. A wrong or switched-off code looks like a wrong email code.
  Future<void> _verifyReview(String email, String code) async {
    final FunctionResponse response;
    try {
      response = await _client.functions.invoke(
        'review_sign_in',
        body: {'action': 'verify', 'email': email, 'code': code},
      );
    } on FunctionException catch (error) {
      final word = _errorWord(error.details);
      if (error.status == 401 && (word == 'wrong' || word == 'off')) {
        throw AuthCodeFailure(
          AuthCodeProblem.wrongOrExpired,
          ReviewSignInCause(word!),
        );
      }
      if (error.status == 429) {
        throw const AuthCodeFailure(
          AuthCodeProblem.tooMany,
          ReviewSignInCause('throttled'),
        );
      }
      rethrow;
    }
    final data = response.data;
    final refresh = data is Map ? data['refresh_token'] : null;
    if (refresh is! String || refresh.isEmpty) {
      throw const ReviewSignInCause('error');
    }
    await _client.auth.setSession(refresh);
  }

  static String? _errorWord(Object? details) {
    final word = details is Map ? details['error'] : null;
    return word is String ? word : null;
  }

  @override
  Future<Result<void>> deleteAccount() => guard(() async {
    try {
      await _client.functions.invoke(
        'delete-account',
        body: {'confirm': 'delete'},
      );
    } on FunctionException catch (error) {
      final lastOwner = lastOwnerFailureFor(error);
      if (lastOwner != null) throw lastOwner;
      rethrow;
    }
    // The user is gone on the server: end the session here without asking
    // the server to revoke it (the call would only fail).
    await _client.auth.signOut();
  });

  /// `409 last_owner` carries the gym names; anything else stays generic.
  static LastOwnerFailure? lastOwnerFailureFor(FunctionException error) {
    if (error.status != 409) return null;
    final details = error.details;
    if (details is! Map || details['error'] != 'last_owner') return null;
    final gyms = details['gyms'];
    return LastOwnerFailure([
      if (gyms is List)
        for (final gym in gyms.take(20))
          if (gym is Map && gym['name'] is String) gym['name']! as String,
    ], error);
  }
}
