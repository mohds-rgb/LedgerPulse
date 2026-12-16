import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';

import '../../../core/database/app_database.dart';
import '../../../core/providers/cloud_operation_queue.dart';
import 'cloud_event_archive.dart';
import 'sync_retry_policy.dart';

class CloudSyncReport {
  const CloudSyncReport({
    required this.uploaded,
    required this.downloaded,
    required this.conflicts,
    required this.remaining,
    required this.hasMoreRemote,
    this.error,
    this.authRequired = false,
    this.retryable = true,
  });

  final int uploaded;
  final int downloaded;
  final int conflicts;
  final int remaining;
  final bool hasMoreRemote;
  final String? error;
  final bool authRequired;
  /// False for errors that require configuration, quota reset, or user action.
  final bool retryable;

  bool get hasError => error != null;
}

class _RemotePullReport {
  const _RemotePullReport({
    required this.applied,
    required this.conflicts,
    required this.hasMore,
  });

  final int applied;
  final int conflicts;
  final bool hasMore;
}

class CloudArchiveRestoreReport {
  const CloudArchiveRestoreReport({
    required this.restored,
    required this.alreadyPresent,
  });

  final int restored;
  final int alreadyPresent;
}

/// Synchronizes immutable ledger events in both directions. SQLite remains
/// the active local ledger; cloud events are replayed only when the local
/// entity has not changed since its last acknowledged baseline.
class CloudSyncService {
  /// Bound outbound work per sync run to avoid large write/read bursts on
  /// Firebase Spark. Each event normally costs one transaction read, one
  /// verification read, and at most one document create. Transaction retries
  /// under contention can increase the actual read count.
  static const int maxOutboundEventsPerRun = 25;
  static const int maxOutboundPayloadBytesPerRun = 5 * 1024 * 1024;

  CloudSyncService({
    required AppDatabase database,
    required FirebaseAuth auth,
    required FirebaseFirestore firestore,
    required CloudOperationQueue operationQueue,
  })  : _database = database,
        _auth = auth,
        _firestore = firestore,
        _operationQueue = operationQueue;

  final AppDatabase _database;
  final FirebaseAuth _auth;
  final FirebaseFirestore _firestore;
  final CloudOperationQueue _operationQueue;

  // The shared queue also serializes local-backup replacement from BackupScreen.
  // It is process-local; other devices still must pause sync during cloud restore.
  // A monotonic cursor prevents rollback, but it does not by itself prevent
  // two overlapping pulls from applying later pages before earlier pages.
  // Serialize pulls as an additional guard for callers outside syncNow.
  Future<void> _remotePullTail = Future<void>.value();

  Future<CloudSyncReport> syncNow() =>
      _operationQueue.run(_syncNowInternal);

  Future<CloudSyncReport> _syncNowInternal() async {
    final user = _auth.currentUser;
    if (user == null) {
      throw StateError('Sign in before synchronizing this ledger.');
    }
    if (!user.emailVerified) {
      throw StateError('Verify your email address before synchronizing this ledger.');
    }
    await user.getIdToken(true);
    _ensureActiveUser(user.uid, 'synchronization');

    final profile = await _database.claimSyncIdentity(user.uid);
    _ensureActiveUser(user.uid, 'synchronization');
    var bootstrapDownloaded = 0;
    var bootstrapConflicts = 0;
    if (!profile.remoteBootstrapCompleted) {
      try {
        final bootstrap = await _pullRemoteEvents(user.uid);
        bootstrapDownloaded = bootstrap.applied;
        bootstrapConflicts = bootstrap.conflicts;
        if (bootstrap.hasMore) {
          return CloudSyncReport(
            uploaded: 0,
            downloaded: bootstrapDownloaded,
            conflicts: bootstrapConflicts,
            remaining: await _database.countPendingSyncEvents(),
            hasMoreRemote: true,
          );
        }
        _ensureActiveUser(user.uid, 'synchronization');
        await _database.markRemoteBootstrapCompleted();
      } catch (error) {
        return CloudSyncReport(
          uploaded: 0,
          downloaded: bootstrapDownloaded,
          conflicts: bootstrapConflicts,
          remaining: await _database.countPendingSyncEvents(),
          hasMoreRemote: false,
          error: _safeError(error),
          authRequired: _requiresReauthentication(error),
          retryable: _isRetryable(error),
        );
      }
    }

    final events = await _database.loadPendingSyncEvents(
      limit: maxOutboundEventsPerRun,
    );
    var uploadedPayloadBytes = 0;
    var uploaded = 0;
    String? firstError;
    var authRequired = false;
    var retryable = true;

    for (final event in events) {
      try {
        if (_auth.currentUser?.uid != user.uid) {
          throw StateError('The signed-in account changed during synchronization.');
        }
        final payload = jsonDecode(event.payloadJson);
        if (payload is! Map<String, dynamic>) {
          throw const SyncPermanentFailure('The local sync event payload is invalid.');
        }
        final data = <String, dynamic>{
          'eventId': event.id,
          'uid': user.uid,
          'deviceId': profile.deviceId,
          'entityType': event.entityType,
          'entityId': event.entityId,
          'operation': event.operation,
          'baseEventIds': event.baseEventIdsJson == null
              ? <String>[]
              : List<String>.from(jsonDecode(event.baseEventIdsJson!) as List),
          'schemaVersion': 1,
          'clientCreatedAt': event.createdAt,
          'payload': payload,
          'serverCreatedAt': FieldValue.serverTimestamp(),
        };
        final encodedBytes = Uint8List.fromList(utf8.encode(jsonEncode({
          ...data,
          'serverCreatedAt': 'server_timestamp',
        })));
        // Firestore documents have a hard 1 MiB limit. Keep a safety margin.
        if (encodedBytes.length > 900 * 1024) {
          throw const SyncPermanentFailure(
            'This event is larger than the safe Firestore document limit. '
            'Export a local backup and contact support before retrying.',
          );
        }
        // Defer (do not fail or mutate) the next event when this run reaches
        // its aggregate payload budget. The pending event remains in SQLite
        // and will be considered by a later bounded sync run.
        if (uploadedPayloadBytes + encodedBytes.length >
            maxOutboundPayloadBytesPerRun) {
          break;
        }

        final reference = _firestore
            .collection('users')
            .doc(user.uid)
            .collection('syncEvents')
            .doc(event.id);
        _ensureActiveUser(user.uid, 'event upload');
        // A read followed by a plain set is not idempotent under concurrency:
        // another device/process can create this document after the read and
        // before the set, allowing this client to overwrite an immutable event.
        // A transaction makes the existence check and create one atomic unit.
        await _firestore.runTransaction((transaction) async {
          _ensureActiveUser(user.uid, 'event upload');
          final existing = await transaction.get(reference);
          if (existing.exists) {
            final existingData = existing.data();
            if (existingData == null ||
                existingData['uid'] != user.uid ||
                existingData['eventId'] != event.id ||
                existingData['deviceId'] != profile.deviceId ||
                existingData['entityType'] != event.entityType ||
                existingData['entityId'] != event.entityId ||
                existingData['operation'] != event.operation ||
                _canonicalJson(existingData['baseEventIds'] ?? const <String>[]) !=
                    _canonicalJson(event.baseEventIdsJson == null
                        ? const <String>[]
                        : jsonDecode(event.baseEventIdsJson!)) ||
                existingData['schemaVersion'] != 1 ||
                existingData['clientCreatedAt'] != event.createdAt ||
                _canonicalJson(existingData['payload']) != _canonicalJson(payload)) {
              throw const SyncPermanentFailure(
                'A cloud event ID already exists with different contents. '
                'The local event was retained for review.',
              );
            }
          } else {
            transaction.set(reference, data);
          }
        });
        _ensureActiveUser(user.uid, 'event upload');
        final committed = await reference.get();
        _ensureActiveUser(user.uid, 'event upload verification');
        final committedData = committed.data();
        if (committedData == null ||
            committedData['uid'] != user.uid ||
            committedData['eventId'] != event.id ||
            committedData['deviceId'] != profile.deviceId ||
            committedData['entityType'] != event.entityType ||
            committedData['entityId'] != event.entityId ||
            committedData['operation'] != event.operation ||
            _canonicalJson(committedData['baseEventIds'] ?? const <String>[]) !=
                _canonicalJson(event.baseEventIdsJson == null
                    ? const <String>[]
                    : jsonDecode(event.baseEventIdsJson!)) ||
            committedData['schemaVersion'] != 1 ||
            committedData['clientCreatedAt'] != event.createdAt ||
            _canonicalJson(committedData['payload']) != _canonicalJson(payload)) {
          throw const SyncPermanentFailure(
            'The committed cloud event does not match the immutable local event. '
            'The local event remains queued for review.',
          );
        }
        final timestamp = committedData['serverCreatedAt'];
        final acknowledgedAt = timestamp is Timestamp ? timestamp : null;
        if (acknowledgedAt == null) {
          throw const SyncPermanentFailure('Firestore did not return a committed server timestamp. The event remains queued.');
        }
        await _database.markSyncEventUploaded(
          event.id,
          serverCreatedAtSeconds: acknowledgedAt.seconds,
          serverCreatedAtNanoseconds: acknowledgedAt.nanoseconds,
        );
        uploaded++;
        uploadedPayloadBytes += encodedBytes.length;
      } catch (error) {
        // Persist and report only a classified, privacy-safe message. Provider
        // exception strings can contain request metadata and must not enter the
        // local outbox or user-visible sync report.
        final safeError = _safeError(error);
        await _database.markSyncEventFailed(event.id, safeError);
        firstError = safeError;
        authRequired = _requiresReauthentication(error);
        retryable = _isRetryable(error);
        // Preserve event order. A later event must not pass a failed event.
        break;
      }
    }

    var downloaded = bootstrapDownloaded;
    var conflicts = bootstrapConflicts;
    var hasMoreRemote = false;
    try {
      final pull = await _pullRemoteEvents(user.uid);
      downloaded += pull.applied;
      conflicts += pull.conflicts;
      hasMoreRemote = pull.hasMore;
    } catch (error) {
      firstError ??= _safeError(error);
      authRequired = authRequired || _requiresReauthentication(error);
      retryable = retryable && _isRetryable(error);
    }

    final remaining = await _database.countPendingSyncEvents();
    return CloudSyncReport(
      uploaded: uploaded,
      downloaded: downloaded,
      conflicts: conflicts,
      remaining: remaining,
      hasMoreRemote: hasMoreRemote,
      error: firstError,
      authRequired: authRequired,
      retryable: retryable,
    );
  }

  /// Exports the complete immutable cloud event stream for the signed-in UID.
  /// The 5,000-event cap bounds free-tier reads and archive size.
  Future<String> exportCloudArchiveJson() =>
      _operationQueue.run(_exportCloudArchiveJsonInternal);

  Future<String> _exportCloudArchiveJsonInternal() async {
    final user = await _requireVerifiedUser();
    final collection = _firestore
        .collection('users')
        .doc(user.uid)
        .collection('syncEvents');
    final latestSnapshot = await collection
        .orderBy('serverCreatedAt', descending: true)
        .orderBy(FieldPath.documentId, descending: true)
        .limit(1)
        .get();
    _ensureActiveUser(user.uid, 'cloud export');
    if (latestSnapshot.docs.isEmpty) {
      return CloudEventArchive(
        uid: user.uid,
        exportedAtUtc: DateTime.now().toUtc().toIso8601String(),
        events: const <CloudArchivedEvent>[],
      ).toJson(pretty: false);
    }
    final latestDocument = latestSnapshot.docs.single;
    final latestTimestamp = latestDocument.data()['serverCreatedAt'];
    if (latestTimestamp is! Timestamp) {
      throw const FormatException('The latest cloud event has an invalid server timestamp.');
    }
    // Bound the paged export to the latest event observed at the beginning.
    // Writes arriving during export are therefore left for the next archive.
    Query<Map<String, dynamic>> query = collection
        .orderBy('serverCreatedAt')
        .orderBy(FieldPath.documentId)
        .endAt([latestTimestamp, latestDocument.id])
        .limit(100);
    final events = <CloudArchivedEvent>[];
    var estimatedArchiveBytes = 1024;

    while (true) {
      if (_auth.currentUser?.uid != user.uid) {
        throw StateError('The signed-in account changed during cloud export.');
      }
      final page = await query.get();
      _ensureActiveUser(user.uid, 'cloud export');
      for (final document in page.docs) {
        _ensureActiveUser(user.uid, 'cloud export');
        final data = document.data();
        final timestamp = data['serverCreatedAt'];
        if (timestamp is! Timestamp) {
          throw const FormatException('A cloud event has no committed server timestamp.');
        }
        final archiveEvent = CloudArchivedEvent.fromMap({
          'documentId': document.id,
          'data': {
            ...data,
            'serverCreatedAt': {
              'seconds': timestamp.seconds,
              'nanoseconds': timestamp.nanoseconds,
            },
          },
        }, user.uid);
        if (utf8.encode(jsonEncode(archiveEvent.toFirestorePreview())).length >
            CloudEventArchive.maxEventBytes) {
          throw StateError('A cloud event exceeds the safe export size limit.');
        }
        final eventJsonBytes = utf8.encode(jsonEncode({
          'documentId': archiveEvent.documentId,
          'data': archiveEvent.toFirestorePreview(),
        })).length;
        estimatedArchiveBytes += eventJsonBytes + 1;
        if (estimatedArchiveBytes > CloudEventArchive.maxArchiveBytes) {
          throw StateError(
            'This cloud archive exceeds the safe 50 MiB size limit. No partial archive was created.',
          );
        }
        events.add(archiveEvent);
        if (events.length > CloudEventArchive.maxEvents) {
          throw StateError(
            'This cloud ledger exceeds the safe 5,000-event export limit. '
            'No partial archive was created.',
          );
        }
      }
      if (page.docs.length < 100) break;
      if (events.length == CloudEventArchive.maxEvents) {
        final extra = await collection
            .orderBy('serverCreatedAt')
            .orderBy(FieldPath.documentId)
            .startAfterDocument(page.docs.last)
            .endAt([latestTimestamp, latestDocument.id])
            .limit(1)
            .get();
        if (extra.docs.isNotEmpty) {
          throw StateError(
            'This cloud ledger exceeds the safe 5,000-event export limit. '
            'No partial archive was created.',
          );
        }
        break;
      }
      query = query.startAfterDocument(page.docs.last);
    }

    final archive = CloudEventArchive(
      uid: user.uid,
      exportedAtUtc: DateTime.now().toUtc().toIso8601String(),
      events: events,
    );
    // Round-trip through the strict parser to validate causal completeness and
    // arrange parents before descendants for a recoverable cloud restore.
    return CloudEventArchive.fromJson(archive.toJson(pretty: false))
        .toJson(pretty: false);
  }

  /// Restores an archive into an empty cloud stream or resumes an interrupted
  /// restore when every existing document is an exact archive event and the
  /// existing subset is causally closed (all parents are already present).
  /// This avoids relying on server-timestamp ordering, which can tie across
  /// commits. No cloud event is overwritten or deleted.
  Future<CloudArchiveRestoreReport> restoreCloudArchiveJson(String source) =>
      _operationQueue.run(() => _restoreCloudArchiveJsonInternal(source));

  Future<CloudArchiveRestoreReport> _restoreCloudArchiveJsonInternal(
    String source,
  ) async {
    final user = await _requireVerifiedUser();
    final archive = CloudEventArchive.fromJson(source);
    if (archive.uid != user.uid) {
      throw StateError(
        'This archive belongs to a different Firebase account. Cross-account restore is blocked.',
      );
    }

    final collection = _firestore
        .collection('users')
        .doc(user.uid)
        .collection('syncEvents');
    final existingSnapshot = await collection
        .orderBy('serverCreatedAt')
        .orderBy(FieldPath.documentId)
        .limit(archive.eventCount + 1)
        .get();
    _ensureActiveUser(user.uid, 'cloud restore');
    if (existingSnapshot.docs.length > archive.eventCount) {
      throw StateError(
        'The existing cloud stream contains more events than this archive. '
        'Restore was stopped without changing cloud data.',
      );
    }

    final archivedById = <String, CloudArchivedEvent>{
      for (final event in archive.events) event.documentId: event,
    };
    final existingIds = <String>{};
    for (final document in existingSnapshot.docs) {
      final archivedEvent = archivedById[document.id];
      if (archivedEvent == null) {
        throw StateError(
          'The cloud stream contains an event that is not in this archive. '
          'Restore was stopped without deleting or replacing cloud data.',
        );
      }
      final data = document.data();
      final timestamp = data['serverCreatedAt'];
      if (timestamp is! Timestamp) {
        throw const FormatException('An existing cloud event has an invalid timestamp.');
      }
      final existingEvent = CloudArchivedEvent.fromMap({
        'documentId': document.id,
        'data': {
          ...data,
          'serverCreatedAt': {
            'seconds': timestamp.seconds,
            'nanoseconds': timestamp.nanoseconds,
          },
        },
      }, user.uid);
      if (_canonicalJson(existingEvent.comparisonMap()) !=
          _canonicalJson(archivedEvent.comparisonMap())) {
        throw StateError(
          'A cloud event ID already exists with different contents. '
          'Restore was stopped without overwriting it.',
        );
      }
      existingIds.add(document.id);
    }

    // A restore can be interrupted between individual document commits.
    // Server timestamps are assigned at commit time and may tie, so querying
    // by timestamp + document ID cannot reliably prove that the existing set
    // is a positional prefix of archive order. Instead, accept any exact
    // archive subset only when it is causally closed: every parent of every
    // already-present event must also be present. Missing events are then
    // replayed in the archive's validated topological order.
    for (final event in archive.events) {
      if (!existingIds.contains(event.documentId)) continue;
      for (final parentId in event.baseEventIds) {
        if (!existingIds.contains(parentId)) {
          throw StateError(
            'The existing cloud stream contains an event whose causal parent '
            'is missing. No cloud data was changed; reconcile the stream before retrying.',
          );
        }
      }
    }

    final alreadyPresent = existingIds.length;
    var restored = 0;
    for (final event in archive.events) {
      if (existingIds.contains(event.documentId)) continue;
      if (_auth.currentUser?.uid != user.uid) {
        throw StateError('The signed-in account changed during cloud restore.');
      }
      _ensureActiveUser(user.uid, 'cloud restore');
      final reference = collection.doc(event.documentId);
      // The preflight scan above is not sufficient by itself: another device
      // may write the same event ID between that scan and this write. Use a
      // Firestore transaction with an existence check so restore is strictly
      // create-only and can never overwrite a concurrently-created event.
      await _firestore.runTransaction((transaction) async {
        final current = await transaction.get(reference);
        if (current.exists) {
          throw StateError(
            'A cloud event appeared during restore. No existing event was overwritten; '
            'run the restore again to reconcile the current cloud stream.',
          );
        }
        transaction.set(
          reference,
          event.toFirestoreData(FieldValue.serverTimestamp()),
        );
      });
      _ensureActiveUser(user.uid, 'cloud restore');
      restored++;
    }

    // A per-document create-only transaction prevents overwriting a colliding
    // event ID, but it cannot lock the entire user's event collection. A
    // different device may append an unrelated event while this restore runs.
    // Re-read the bounded stream after the writes and fail closed if the final
    // stream is not exactly the archive. Other devices must still pause sync;
    // this postflight detects races during the operation, not writes after it.
    await _verifyRestoredArchive(collection, archive, user.uid);

    return CloudArchiveRestoreReport(
      restored: restored,
      alreadyPresent: alreadyPresent,
    );
  }

  Future<void> _verifyRestoredArchive(
    CollectionReference<Map<String, dynamic>> collection,
    CloudEventArchive archive,
    String uid,
  ) async {
    _ensureActiveUser(uid, 'cloud restore verification');
    final snapshot = await collection
        .orderBy('serverCreatedAt')
        .orderBy(FieldPath.documentId)
        .limit(archive.eventCount + 1)
        .get();
    _ensureActiveUser(uid, 'cloud restore verification');
    if (snapshot.docs.length != archive.events.length) {
      throw StateError(
        'The cloud stream changed during restore. The archive was not declared complete; '
        'pause sync on other devices and reconcile the cloud stream before retrying.',
      );
    }

    final expected = <String, CloudArchivedEvent>{
      for (final event in archive.events) event.documentId: event,
    };
    for (final document in snapshot.docs) {
      _ensureActiveUser(uid, 'cloud restore verification');
      final expectedEvent = expected[document.id];
      if (expectedEvent == null) {
        throw StateError(
          'An unexpected cloud event appeared during restore. No existing event was overwritten; '
          'pause other devices and reconcile before retrying.',
        );
      }
      final data = document.data();
      final timestamp = data['serverCreatedAt'];
      if (timestamp is! Timestamp) {
        throw const FormatException('A restored cloud event has an invalid server timestamp.');
      }
      final actualEvent = CloudArchivedEvent.fromMap({
        'documentId': document.id,
        'data': {
          ...data,
          'serverCreatedAt': {
            'seconds': timestamp.seconds,
            'nanoseconds': timestamp.nanoseconds,
          },
        },
      }, uid);
      if (_canonicalJson(actualEvent.comparisonMap()) !=
          _canonicalJson(expectedEvent.comparisonMap())) {
        throw StateError(
          'A cloud event differs from the archive after restore. '
          'The stream requires manual reconciliation.',
        );
      }
    }
  }

  void _ensureActiveUser(String expectedUid, String operation) {
    if (_auth.currentUser?.uid != expectedUid) {
      throw StateError('The signed-in account changed during $operation.');
    }
  }

  Future<User> _requireVerifiedUser() async {
    final user = _auth.currentUser;
    if (user == null) throw StateError('Sign in before using cloud archive tools.');
    if (!user.emailVerified) {
      throw StateError('Verify your email address before using cloud archive tools.');
    }
    await user.getIdToken(true);
    _ensureActiveUser(user.uid, 'cloud archive');
    return user;
  }

  Future<_RemotePullReport> _pullRemoteEvents(String uid) async {
    final previous = _remotePullTail;
    final release = Completer<void>();
    _remotePullTail = release.future;
    await previous;
    try {
      return await _pullRemoteEventsExclusive(uid);
    } finally {
      release.complete();
    }
  }

  Future<_RemotePullReport> _pullRemoteEventsExclusive(String uid) async {
    final profile = await _database.getSyncProfile();
    if (profile == null || profile.ownerUid != uid) {
      throw StateError('The local ledger is not linked to this Firebase account.');
    }

    final collection = _firestore
        .collection('users')
        .doc(uid)
        .collection('syncEvents');
    Query<Map<String, dynamic>> query = collection
        .orderBy('serverCreatedAt')
        .orderBy(FieldPath.documentId)
        .limit(100);

    if (profile.remoteCursorSeconds != null &&
        profile.remoteCursorNanoseconds != null &&
        profile.remoteCursorEventId != null) {
      query = query.startAfter([
        Timestamp(
          profile.remoteCursorSeconds!,
          profile.remoteCursorNanoseconds!,
        ),
        profile.remoteCursorEventId!,
      ]);
    }

    var applied = 0;
    var conflicts = 0;
    var hasMore = false;
    // Event envelopes are immutable. Reuse parent-document reads throughout
    // this pull so repeated lineage references do not consume another read.
    // The cache is deliberately scoped to one pull; a missing parent can
    // become available on a later run and must then be fetched again.
    final parentDocuments = <String, DocumentSnapshot<Map<String, dynamic>>>{};
    // Cap reads per user action. The durable cursor continues on the next run.
    for (var page = 0; page < 5; page++) {
      if (_auth.currentUser?.uid != uid) {
        throw StateError('The signed-in account changed during synchronization.');
      }
      final snapshot = await query.get();
      if (snapshot.docs.isEmpty) break;
      // Page documents are already paid reads. Reuse them if another event
      // in this page names one as a causal parent.
      for (final pageDocument in snapshot.docs) {
        parentDocuments[pageDocument.id] = pageDocument;
      }

      for (final document in snapshot.docs) {
        _ensureActiveUser(uid, 'synchronization');
        final data = document.data();
        if (data['uid'] != uid || data['eventId'] != document.id) {
          throw const FormatException('A remote sync event has invalid ownership metadata.');
        }
        final deviceId = data['deviceId'];
        final entityType = data['entityType'];
        final entityId = data['entityId'];
        final operation = data['operation'];
        final baseEventIds = data['baseEventIds'] ?? const <dynamic>[];
        final schemaVersion = data['schemaVersion'];
        final clientCreatedAt = data['clientCreatedAt'];
        final payload = data['payload'];
        final serverCreatedAt = data['serverCreatedAt'];
        if (deviceId is! String ||
            entityType is! String ||
            entityId is! String ||
            operation is! String ||
            baseEventIds is! List ||
            baseEventIds.length > 8 ||
            baseEventIds.any((value) => value is! String || !_isUuidV4(value)) ||
            baseEventIds.toSet().length != baseEventIds.length ||
            baseEventIds.contains(document.id) ||
            schemaVersion is! int ||
            clientCreatedAt is! int ||
            payload is! Map ||
            serverCreatedAt is! Timestamp) {
          throw const FormatException('A remote sync event is incomplete or malformed.');
        }

        // A descendant must not be applied while any declared causal parent
        // is absent from this account's immutable cloud history. Otherwise a
        // later parent arrival could make the local causal graph incomplete
        // even though the descendant has already advanced the durable cursor.
        for (final parentId in List<String>.from(baseEventIds)) {
          _ensureActiveUser(uid, 'causal parent verification');
          var parentSnapshot = parentDocuments[parentId];
          if (parentSnapshot == null) {
            parentSnapshot = await collection.doc(parentId).get();
            parentDocuments[parentId] = parentSnapshot;
          }
          _ensureActiveUser(uid, 'causal parent verification');
          final parentData = parentSnapshot.data();
          if (!parentSnapshot.exists ||
              parentData == null ||
              parentData['uid'] != uid ||
              parentData['eventId'] != parentId ||
              parentData['entityType'] != entityType ||
              parentData['entityId'] != entityId) {
            throw SyncCausalParentMissing(parentId);
          }
        }

        final disposition = await _database.applyRemoteSyncEvent(
          event: <String, dynamic>{
            'eventId': document.id,
            'deviceId': deviceId,
            'entityType': entityType,
            'entityId': entityId,
            'operation': operation,
            'baseEventIds': List<String>.from(baseEventIds),
            'schemaVersion': schemaVersion,
            'clientCreatedAt': clientCreatedAt,
            'payload': Map<String, dynamic>.from(payload),
          },
          serverCreatedAtSeconds: serverCreatedAt.seconds,
          serverCreatedAtNanoseconds: serverCreatedAt.nanoseconds,
        );
        if (disposition == RemoteSyncDisposition.applied) applied++;
        if (disposition == RemoteSyncDisposition.conflict) conflicts++;
      }

      if (snapshot.docs.length < 100) break;
      if (page == 4) {
        hasMore = true;
      } else {
        query = query.startAfterDocument(snapshot.docs.last);
      }
    }

    return _RemotePullReport(
      applied: applied,
      conflicts: conflicts,
      hasMore: hasMore,
    );
  }

  bool _isRetryable(Object error) => SyncRetryPolicy.isRetryable(error);

  bool _requiresReauthentication(Object error) {
    if (error is! FirebaseException) return false;
    return const {
      'unauthenticated',
      'user-disabled',
      'user-not-found',
      'user-token-expired',
      'invalid-user-token',
      'invalid-credential',
    }.contains(error.code);
  }

  String _safeError(Object error) {
    if (error is FirebaseException) {
      switch (error.code) {
        case 'permission-denied':
          return 'Firebase rejected the request. Automatic retries are paused. Check Firestore Rules, App Check registration, and project configuration before retrying.';
        case 'unavailable':
        case 'network-request-failed':
          return 'No network connection is available. Your local records remain safe and queued.';
        case 'resource-exhausted':
          return 'The Firebase free quota or a service limit was reached. Automatic retries are paused; wait for the quota reset and retry manually. Do not upgrade billing.';
        case 'unauthenticated':
          return 'Your session expired. Sign in again to continue.';
      }
    }
    // Never surface raw exception text. It may contain paths, identifiers,
    // provider diagnostics, or other implementation/request metadata.
    return 'Synchronization could not be completed. Check your connection and account status.';
  }
}

/// Encodes nested JSON maps with sorted keys so Firestore map ordering does
/// not turn an identical idempotent retry into a false content conflict.
String _canonicalJson(Object? value) {
  Object? normalize(Object? node) {
    if (node is Map) {
      final entries = node.entries.toList(growable: false)
        ..sort((a, b) => a.key.toString().compareTo(b.key.toString()));
      return <String, dynamic>{
        for (final entry in entries)
          entry.key.toString(): normalize(entry.value),
      };
    }
    if (node is Iterable) {
      final items = node.map(normalize).toList(growable: false);
      if (items.every((item) => item is Map && item['id'] is String)) {
        items.sort((a, b) {
          final aId = (a as Map)['id'] as String;
          final bId = (b as Map)['id'] as String;
          return aId.compareTo(bId);
        });
      }
      return items;
    }
    return node;
  }

  return jsonEncode(normalize(value));
}


bool _isUuidV4(String value) => RegExp(
      r'^[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-4[0-9a-fA-F]{3}-[89aAbB][0-9a-fA-F]{3}-[0-9a-fA-F]{12}$',
    ).hasMatch(value);
