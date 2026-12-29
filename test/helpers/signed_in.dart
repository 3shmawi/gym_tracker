import 'package:gym_tracker/features/gym/domain/entities/account_session.dart';
import 'package:gym_tracker/features/gym/presentation/gym_providers.dart';

/// `accountSessionProvider.overrideWith(SignedInSession.new)`.
class SignedInSession extends AccountSessionNotifier {
  @override
  AccountSession build() =>
      const AccountSession(isSignedIn: true, email: 'a@b.c');
}

/// The same, signed out.
class SignedOutSession extends AccountSessionNotifier {
  @override
  AccountSession build() => AccountSession.signedOut;
}
