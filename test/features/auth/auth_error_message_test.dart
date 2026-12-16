import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ledgerpulse/features/auth/presentation/auth_error_message.dart';

void main() {
  group('authErrorMessage privacy', () {
    test('does not reveal whether an account exists during sign-in', () {
      final missing = authErrorMessage(
        FirebaseAuthException(code: 'user-not-found'),
      );
      final wrongPassword = authErrorMessage(
        FirebaseAuthException(code: 'wrong-password'),
      );
      final disabled = authErrorMessage(
        FirebaseAuthException(code: 'user-disabled'),
      );

      expect(missing, wrongPassword);
      expect(disabled, wrongPassword);
      expect(missing, 'The account details could not be verified.');
    });

    test('does not confirm an email is already registered', () {
      final message = authErrorMessage(
        FirebaseAuthException(
          code: 'email-already-in-use',
          message: 'private-provider-detail@example.invalid',
        ),
      );

      expect(message, 'The account could not be created with these details.');
      expect(message, isNot(contains('@')));
      expect(message, isNot(contains('private-provider-detail')));
    });

    test('does not expose unknown provider exception details', () {
      final message = authErrorMessage(
        FirebaseAuthException(
          code: 'internal-error',
          message: 'https://private-project.invalid/request?token=secret',
        ),
      );

      expect(message, isNot(contains('private-project')));
      expect(message, isNot(contains('secret')));
      expect(message, contains('could not be completed'));
    });
  });
}
