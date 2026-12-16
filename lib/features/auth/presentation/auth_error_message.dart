import 'package:firebase_auth/firebase_auth.dart';

/// Returns privacy-safe, user-facing authentication errors.
///
/// Do not expose provider messages or distinguish account-existence states:
/// those details can disclose account metadata and provider internals.
String authErrorMessage(Object error) {
  if (error is FirebaseAuthException) {
    switch (error.code) {
      case 'invalid-email':
        return 'Enter a valid email address.';
      case 'user-disabled':
      case 'user-not-found':
      case 'wrong-password':
      case 'invalid-credential':
        return 'The account details could not be verified.';
      case 'email-already-in-use':
        return 'The account could not be created with these details.';
      case 'weak-password':
        return 'Choose a stronger password with at least 8 characters.';
      case 'too-many-requests':
        return 'Too many attempts. Try again later.';
      case 'network-request-failed':
        return 'A network connection is required for account access.';
    }
  }
  return 'The account request could not be completed. Check your connection and Firebase setup.';
}
