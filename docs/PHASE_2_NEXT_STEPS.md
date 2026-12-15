# Phase 2 remaining work

The source now contains outbound event upload, inbound event replay, per-device cursors, conflict review/resolution, initial remote-history bootstrap, automatic foreground/resume/network-triggered retries, and owner-bound cloud event archive export/restore.

## Latest source hardening pass

- Inbound replay now validates event/device/parent identifiers as UUID v4 and rejects self-parent references.
- Firestore create rules enforce UUID v4 event/device/parent identifiers and reject self-parent references and duplicate parent IDs.
- Sync and archive flows re-check the active Firebase UID after token refresh and remote reads, including within paged processing loops.
- These are source changes only; validate rule compilation, duplicate-parent rejection, malicious-payload rejection, and account-switch behavior in the Firebase Rules Emulator/device integration checkpoint.

## Remaining before Phase 3 (currencies)

1. Close the remaining security review items in `PHASE_2_SECURITY_REVIEW.md`, especially Rules/Auth/App Check validation against the selected Firebase project and multi-device recovery behavior.
2. Confirm the final Android application ID and Firebase project configuration; verify App Check provider registration and only then decide whether enforcement is appropriate.
3. Complete the integrated testing milestone: Drift migrations from all supported schema versions; outbox atomicity; transfer-pair replay; initial multi-device bootstrap; retry/idempotency; divergent and merged event branches; conflict resolution; backup/restore; archive export and interrupted restore; Firestore Rules/Auth using Firebase Emulator Suite.
4. Resolve all findings, then build and inspect a debug APK before preparing the release build/signing workflow.

## Deliberate safety boundary

No client-side cloud-ledger reset or mass-delete operation is provided. The event journal is append-only and may be shared by several devices; deleting it from one device would invalidate other devices' causal history and recovery cursors. For a clean new ledger, use a separate Firebase account/project. Any exceptional administrative deletion must be preceded by a verified archive export and performed only by the project owner in Firebase Console.

Firebase remains on Spark; no Blaze billing, paid service, or Cloud Function is permitted without explicit approval. Do not begin Phase 3 until Phase 2 security review and the integrated test/build checkpoint pass.


Additional source hardening (2026-12-14): inbound event envelopes and cloud archive parsing now require UUID v4 for event, device, and parent IDs; reject repeated parent IDs and self-parent references before replay/restore. These source changes have not yet been validated with Dart analysis or Firebase Emulator tests.

- [ ] Emulator test: race cloud archive restore against a concurrent write with the same event ID; verify create-only transaction prevents overwrite and the restore can be safely resumed.


### Additional source hardening — 2026-12-14
- Cloud archive restore now performs a postflight read and compares the final bounded event stream with the archive. It detects unrelated events appended during the restore and refuses to report success when the stream differs.
- This is not a global lock; all other devices must remain paused during restore, including after preflight and until postflight completes.
- Outgoing event lineage now rejects non-UUID-v4 parent identifiers.
- [ ] Emulator test: append a different event from another client during restore; verify postflight reports an incomplete/conflicted restore without overwriting or deleting the concurrent event.
- [ ] Device test: verify no writes occur from other devices during a controlled restore, and that a clean retry reconciles only after explicit review.


### Additional outbound idempotency hardening — 2026-12-14
- Outbound event creation now uses a Firestore transaction for the existence check and create-only write; it no longer uses a separate read followed by an unconditional set.
- Existing documents are accepted only when their immutable envelope and payload match the local outbox event. A post-transaction read verifies the committed document before the local event is marked uploaded.
- [ ] Emulator race test: two clients upload the same event ID and identical content; exactly one create occurs and both clients can safely acknowledge the same immutable event.
- [ ] Emulator race test: two clients upload the same event ID with different content; one immutable document remains unchanged and the divergent local event stays pending/reviewable.


### Added checkpoint — monotonic cursor concurrency
- Test two overlapping inbound pulls where the slower operation attempts to commit an older cursor after the faster operation.
- Verify equal timestamps are ordered by document ID and stale cursor updates are ignored.
- Verify partial/corrupt cursor tuples fail closed and do not skip remote events.

### Added checkpoint — serialized inbound pull execution
- [ ] Verify `CloudSyncService` provider lifetime is singleton/shared across all foreground, resume, and connectivity triggers.
- [ ] Run overlapping-pull test: pause the first pull after reading an earlier page, start a second pull, and verify the second cannot apply a later page first.
- [ ] Run a multi-instance test against the same SQLite database. If concurrent service instances are possible, implement database-level serialization before Phase 2 closure.
- [ ] Verify a failed pull releases the queue and a subsequent pull can proceed.

### Added checkpoint — inbound causal-parent gate
- [ ] Verify a child event is not applied and the durable cursor does not pass it while any declared parent is absent.
- [ ] Verify sync resumes after the missing parent appears.
- [ ] Verify wrong-UID or mismatched eventId parent documents fail closed.
- [ ] Measure additional Firestore reads (up to eight parent lookups per inbound event) against Spark quota expectations.
- [ ] Verify the UI presents a recoverable dependency error rather than silently retrying forever.

### Added checkpoint — transfer-pair integrity
- [ ] Verify malformed transfer IDs, row IDs, missing account IDs, duplicate account IDs, and non-transfer rows with transferId are rejected.
- [ ] Verify both accounts exist and have matching currency with their respective rows.
- [ ] Force the second row upsert to fail and verify SQLite rolls back the first row, event-history insert, baseline, and cursor update.
- [ ] Verify conflict resolution choosing the cloud branch applies both transfer rows atomically.

### Added checkpoint — conflict envelope integrity and transfer resolution
- [ ] Verify mismatched envelope eventId/entityType/entityId is rejected before any conflict/outbox mutation.
- [ ] Verify malformed operation and invalid timestamp values are rejected.
- [ ] Resolve a transfer conflict using cloud version and verify both ledger rows and baseline commit together.
- [ ] Resolve a transfer conflict using local version and verify a complete two-row transfer snapshot is enqueued.
- [ ] Force either transfer row application to fail and verify the enclosing SQLite transaction rolls back conflict status, outbox status, rows, baseline, and cursor.

### Added checkpoint — late upload acknowledgement race

- [x] Prevent late upload acknowledgements from marking conflicted/superseded outbox events as synced or replacing the current local entity baseline.
- [ ] Exercise upload-vs-inbound-conflict and upload-vs-explicit-resolution races with two clients in Firebase Emulator integration tests.
- [ ] Confirm cloud-committed but locally superseded events are safely observed by subsequent pull/history processing without losing the selected merge branch.

## Causal parent entity binding — 2026-12-14

Inbound synchronization now requires every declared parent document to belong to the same UID, entity type, and entity ID as its child event. Cloud archive validation applies the same entity-binding rule before accepting or restoring the archive. This prevents an otherwise valid event ID from being used to create a cross-entity causal edge that the per-entity ancestry resolver cannot traverse consistently. Runtime verification with Firebase Emulator remains required.


- [ ] Add a deterministic race test where an upload fails after inbound sync or
      conflict resolution has changed the same outbox row; verify retry
      metadata is unchanged for non-pending states.


- [ ] Verify complete sync-run serialization with overlapping foreground,
      resume, and connectivity triggers; separately test two devices because
      the in-memory queue is not a distributed lock.


### New source-hardening checkpoint — shared sync/restore serialization
- [x] Route full sync runs and archive restore through the same per-service operation queue.
- [ ] Unit test both enqueue orders (sync→restore and restore→sync).
- [ ] Verify a failed restore does not block later sync operations.
- [ ] Firebase Emulator/device test with concurrent clients; this queue does not coordinate other devices.


### Additional source-hardening checkpoint — serialized archive export
- [x] Route cloud archive export through the same per-service queue as sync and restore.
- [ ] Unit test export ordering relative to sync and restore in both enqueue orders.
- [ ] Test UID switch during multi-page export and verify no archive is returned.
- [ ] Test process interruption during export; verify retry returns a complete bounded archive.
- [ ] Confirm external-device writes after the export upper bound are intentionally excluded and documented.


### Shared local/cloud ledger mutation queue — 2026-12-14
- Added a process-scoped `CloudOperationQueue` provider shared by `CloudSyncService` and the local backup restore screen. Cloud sync, cloud archive export/restore, and local backup replacement now use the same FIFO queue when invoked through the application providers/UI.
- This prevents a local backup replacement from deleting/rebuilding the SQLite outbox and sync baselines while a cloud sync/export/restore operation is active in the same app process. A failed queued operation does not poison subsequent queue entries.
- The queue is not a cross-process or cross-device lock. Direct internal calls to `AppDatabase.restoreBackup` that bypass the application queue are not serialized; keep that method behind the queued application flow. Other devices remain independent.
- Added unit tests for FIFO ordering and queue recovery after a failed operation. Tests have been authored but not executed in this environment.


### Local backup restore / cloud identity isolation
- [x] Reject local JSON replacement before mutation when the local ledger is bound to a Firebase UID.
- [ ] Verify rejection leaves ledger rows, outbox, receipts, entity states, conflicts, history, cursor, and UID binding unchanged.
- [ ] Verify unlinked local backup restore still replaces all supported tables atomically.
- [ ] Verify cloud archive restore remains available for the same UID and preserves append-only event semantics.
- [ ] Verify UI explains why a cloud-linked ledger cannot use local JSON replacement.


### Local backup restore guard verification (v21)

`AppDatabase` now accepts an optional Drift `QueryExecutor` for deterministic in-memory database tests while retaining the existing production connection by default. Added SQLite/Drift integration tests covering both sides of the local restore policy: a cloud-linked ledger rejects local JSON replacement and preserves its ledger account plus UID/cursor/bootstrap profile values; an unlinked ledger can still replace its local snapshot. These tests are authored but have not been executed in this environment. The cloud-linked test currently verifies account and sync-profile invariants; outbox/receipt/conflict row preservation and post-rejection sync behavior remain explicit Emulator/integration checkpoint items.

Next verification: execute `flutter test test/core/database/app_database_restore_test.dart` and the complete suite; extend linked-restore assertions to sentinel outbox, receipt, entity-state, conflict, and event-history rows, then verify a normal sync succeeds after the rejected restore.


### Local restore rejection continuity verification (v22)
- Expanded the in-memory Drift integration test to assert exact preservation of the pending outbox event, payload and status; receipt ID; entity baseline payload/source event; conflict ID; event-history ID; and the existing UID/cursor/bootstrap values.
- After a rejected restore, the test reclaims the ledger with its original Firebase UID, confirms a different UID remains rejected, and creates a fresh local backup to verify the database remains readable.
- These are authored tests only. They have not been run in this environment; Flutter/Dart execution and Firebase Emulator validation remain required.


### v23 account lifecycle follow-up
- Verify sign-out during an in-flight sync and confirm no subsequent retry is scheduled for the signed-out identity.
- Verify signing in with a different UID does not auto-retry against the existing local ledger.
- Verify signing back into the original UID resumes synchronization after network availability.
- Run these scenarios with Firebase Emulator and widget/integration tests before closing Phase 2.

### v24 — session expiry and revocation

- Observe Firebase `idTokenChanges()` for token/session transitions.
- Stop automatic retry loops for terminal authentication failures.
- Preserve bounded retries for transient connectivity/service failures.
- Verify revoked/disabled account, same-UID reauthentication, and different-UID isolation with Firebase Emulator/device tests before closing Phase 2.

### v27 — outbound quota bounding


Outbound uploads are now limited to 25 events and 5 MiB of encoded event envelopes per sync run. Deferred events remain pending and are processed by subsequent scheduled/manual sync runs. Validate multi-run continuity, aggregate-byte deferral, and transaction retry behavior in Firebase Emulator before closing Phase 2.


### v28 — cloud restore quota estimate correction

- [x] Correct restore confirmation from the undercounted N reads / N writes to a nominal worst-case upper estimate of 3N+2 reads / N creates (preflight N, create-only transaction checks up to N, postflight up to N+1 sentinel-bounded reads, plus a conservative two-read allowance).
- [x] Explain preflight, transaction existence reads, and postflight verification in the UI.
- [x] State that transaction retries and concurrent activity can increase usage and that remaining project quota is not visible to the app.
- [ ] Emulator: measure read/write counts for empty, complete, and partially restored archives.
- [ ] Emulator: verify interrupted restore and concurrent append remain fail-closed.
- [ ] Device: confirm the warning remains readable for 0, medium, and 5,000-event archives.

### Outbox interruption and permanent-payload retry policy — 2026-12-14
- Upload acknowledgements remain a separate local SQLite transaction after the immutable Firestore event has been created and verified. If the app stops between cloud commit and local acknowledgement, the same event ID is retried; the create-only transaction accepts only an exactly matching immutable envelope, then the client can acknowledge it locally.
- Inbound replay advances the durable `(serverCreatedAt seconds, nanoseconds, eventId)` cursor in the same SQLite transaction as each event's application/conflict record. If the app stops mid-page, the next pull starts after the last committed event rather than skipping the unprocessed remainder.
- Added a centralized retry policy. Transient Firebase/network failures remain retryable; quota, permission, precondition, invalid-argument, and unauthenticated failures pause automatic retry. Malformed local payloads and permanently invalid/oversized outbound events are now classified as non-retryable and retained in the outbox for manual review instead of entering an endless automatic retry loop.
- Added unit tests for retry classification. These tests are source additions only and have not been executed in this environment.
- [ ] Device test: terminate the app after Firestore create but before local acknowledgement; relaunch and verify the same event ID is accepted without overwrite and then acknowledged.
- [ ] Device test: terminate during a 100-document inbound page; relaunch and verify the next pull resumes after the last locally committed cursor tuple.
- [ ] Emulator test: force a permanent malformed/oversized event and verify automatic retries stop while the outbox record remains available for review.


Next integrity verification: run the new local-backup tests and verify that mismatched account/transaction currencies and malformed transfer IDs are rejected before any database replacement.


### Cross-entity dependency handling

Remote replay now reports a typed `RemoteEntityDependencyMissing` when a budget allocation arrives before its budget, a transaction revision arrives before its transaction, or a transaction/transfer references an account not yet applied locally. This is deliberately non-retryable for the same ordered cursor: repeatedly fetching the same page cannot reveal a later dependency event. The event remains unapplied and the durable cursor is not advanced. Currency mismatch is reported separately as malformed financial data. Runtime multi-device ordering scenarios remain required in Firebase Emulator/device verification.


### v32 — inbound parent-read reuse
- Reuse page documents and previously fetched parent documents within one inbound pull to avoid duplicate Firestore reads for repeated causal references.
- Cache lifetime is one pull only; no missing-parent result survives into a later sync run.
- This does not solve a permanently missing parent or change the ordered cursor/fail-closed behavior. The Emulator checkpoint must cover parent-arrives-later and repeated-parent read counts.


### v33 — final source-review corrections
- Corrected the cloud-restore read estimate from 2N to a nominal worst-case 3N+2: preflight reads up to N existing documents, create-only transactions can each read one of up to N missing documents, and postflight can read up to N+1 documents to detect a concurrent append. Both queries are now bounded by archive size plus one sentinel document; the +2 allowance is intentionally conservative. Fully-present archives generally avoid the transaction reads; retries and concurrent activity can exceed the estimate.
- Added `SyncCausalParentMissing` so a missing/invalid immutable causal parent is classified as non-retryable at the same durable cursor. The event is not applied and the cursor remains before it; a later manual/triggered pull can re-evaluate after reconciliation.
- Added/updated focused source tests for the 3N estimate and non-retryable causal-parent classification. Tests are authored, not executed.

- Bounded cloud-restore preflight and postflight queries to `archive.eventCount + 1` rather than the global 5,001-document cap. A cloud stream already larger than the supplied archive is rejected after at most one sentinel document beyond the archive size, avoiding a potentially disproportionate read burst for a small archive.


## Source review closeout update

The final source review corrected Firebase-disabled screen initialization and ensured exceptions escaping `CloudSyncService` use the shared retry classification before the UI schedules another attempt. Operational verification remains deferred to the advanced milestone approved by the project owner.


## Phase 2 source closeout

The source implementation is closed at v35. Continue with Phase 3 source development. Keep Flutter/Dart setup, Android generation, Firebase configuration, Emulator tests, integration tests, and Debug APK build in the later advanced operational verification milestone. Do not claim operational verification or production readiness before that milestone passes.
