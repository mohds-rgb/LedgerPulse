import 'package:flutter_test/flutter_test.dart';
import 'package:ledgerpulse/features/sync/data/cloud_event_archive.dart';

void main() {
  test('cloud restore estimate includes preflight, transaction, and postflight reads', () {
    final archive = CloudEventArchive(
      uid: 'test-user',
      exportedAtUtc: '2026-01-01T00:00:00.000Z',
      events: List<CloudArchivedEvent>.generate(
        25,
        (index) => CloudArchivedEvent(
          documentId: 'event-$index',
          uid: 'test-user',
          deviceId: 'device',
          entityType: 'account',
          entityId: 'account-$index',
          operation: 'upsert',
          baseEventIds: const <String>[],
          schemaVersion: 1,
          clientCreatedAt: index,
          payload: const <String, dynamic>{},
          serverCreatedAtSeconds: index,
          serverCreatedAtNanoseconds: 0,
        ),
      ),
    );

    expect(archive.estimatedRestoreReads, 77);
    expect(archive.estimatedRestoreWrites, 25);

    final emptyArchive = CloudEventArchive(
      uid: 'test-user',
      exportedAtUtc: '2026-01-01T00:00:00.000Z',
      events: const <CloudArchivedEvent>[],
    );
    expect(emptyArchive.estimatedRestoreReads, 2);
    expect(archive.estimatedExportReadsUpperBound, 27);
  });
}
