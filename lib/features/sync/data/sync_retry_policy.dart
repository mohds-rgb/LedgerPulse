import 'package:firebase_core/firebase_core.dart';

import '../../../core/database/app_database.dart';

/// A local event is malformed or cannot fit the Firestore document contract.
/// Repeating the same upload cannot repair it; keep it in the outbox for review.
class SyncPermanentFailure implements Exception {
  const SyncPermanentFailure(this.message);

  final String message;

  @override
  String toString() => message;
}

/// Central retry classification shared by upload, pull, and UI reporting.
/// A remote event references a causal parent that is not currently available
/// or does not belong to the same entity. Re-fetching the same ordered page
/// cannot resolve this condition, and the durable cursor must remain blocked.
class SyncCausalParentMissing implements Exception {
  const SyncCausalParentMissing(this.parentEventId);

  final String parentEventId;

  @override
  String toString() =>
      'A remote event is waiting for missing or invalid causal parent $parentEventId.';
}

class SyncRetryPolicy {
  const SyncRetryPolicy._();

  static bool isRetryable(Object error) {
    if (error is SyncPermanentFailure ||
        error is SyncCausalParentMissing ||
        error is RemoteEntityDependencyMissing ||
        error is FormatException || error is ArgumentError) {
      return false;
    }
    if (error is! FirebaseException) return true;

    // These failures do not become healthy by repeating the same request.
    // permission-denied can indicate Rules or App Check configuration;
    // resource-exhausted must wait for quota reset; failed-precondition
    // requires correcting the request or project configuration.
    return !const {
      'permission-denied',
      'resource-exhausted',
      'failed-precondition',
      'invalid-argument',
      'unauthenticated',
    }.contains(error.code);
  }
}
