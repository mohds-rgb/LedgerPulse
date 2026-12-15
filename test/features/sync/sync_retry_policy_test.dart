import 'package:firebase_core/firebase_core.dart';
import 'package:ledgerpulse/core/database/app_database.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ledgerpulse/features/sync/data/sync_retry_policy.dart';

void main() {
  group('SyncRetryPolicy', () {
    test('retries transient Firebase service failures', () {
      expect(
        SyncRetryPolicy.isRetryable(FirebaseException(plugin: 'cloud_firestore', code: 'unavailable')),
        isTrue,
      );
      expect(
        SyncRetryPolicy.isRetryable(FirebaseException(plugin: 'cloud_firestore', code: 'network-request-failed')),
        isTrue,
      );
    });

    test('does not automatically retry configuration, quota, or auth failures', () {
      for (final code in [
        'permission-denied',
        'resource-exhausted',
        'failed-precondition',
        'invalid-argument',
        'unauthenticated',
      ]) {
        expect(
          SyncRetryPolicy.isRetryable(FirebaseException(plugin: 'cloud_firestore', code: code)),
          isFalse,
          reason: code,
        );
      }
    });

    test('does not retry malformed or permanently invalid local events', () {
      expect(SyncRetryPolicy.isRetryable(const FormatException('bad payload')), isFalse);
      expect(SyncRetryPolicy.isRetryable(const SyncPermanentFailure('oversized event')), isFalse);
      expect(
        SyncRetryPolicy.isRetryable(const RemoteEntityDependencyMissing(
          entityType: 'budget',
          entityId: '00000000-0000-4000-8000-000000000001',
        )),
        isFalse,
      );
      expect(SyncRetryPolicy.isRetryable(ArgumentError('invalid argument')), isFalse);
    });

    test('does not retry a missing causal parent at the same ordered cursor', () {
      expect(
        SyncRetryPolicy.isRetryable(
          const SyncCausalParentMissing('00000000-0000-4000-8000-000000000001'),
        ),
        isFalse,
      );
    });

    test('keeps unknown non-Firebase failures eligible for bounded retry', () {
      expect(SyncRetryPolicy.isRetryable(StateError('temporary state')), isTrue);
    });
  });
}
