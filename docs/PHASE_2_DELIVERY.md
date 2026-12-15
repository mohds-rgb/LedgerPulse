# LedgerPulse Phase 2 delivery — bidirectional sync and conflict control

## Delivered in the source package

- Firebase Auth email/password with mandatory email verification for cloud sync.
- Firestore append-only event archive scoped by authenticated UID.
- Transactional SQLite outbox and upload receipts.
- Inbound event paging using server timestamps and document IDs with a durable SQLite cursor.
- Initial bootstrap that completes remote history paging before local snapshot upload.
- Causal lineage with up to eight event parents, supporting explicit merge events.
- Per-entity baselines and conflict records.
- Conflict hold: pending local writes for an entity are not uploaded while an unresolved conflict exists.
- Conflict resolution by keeping the local branch or explicitly applying the cloud branch.
- Atomic transfer-pair replay and transaction-safe cursor advancement.
- Foreground sync triggers on Sync screen open, app resume, and connectivity changes, with bounded exponential retry.
- Owner-bound cloud event archive export to portable JSON, capped at 5,000 events / 50 MiB to bound free-tier reads and local memory use.
- Non-destructive cloud archive restore for the same Firebase UID. Restore accepts an empty event stream or resumes an interrupted restore from any exact, causally closed subset of archive events; it never updates or deletes existing cloud events. Other devices must pause sync during this operation because this increment does not use a global restore lock.
- Archive validation checks event ownership, UUID document/device/parent IDs, supported entity envelope, causal parents, duplicate IDs, timestamp ranges, document-size safety, and causal cycles. Restore writes parents before descendants. Re-created events receive fresh Firestore server timestamps; local event history tolerates this transport-timestamp refresh only when the immutable event identity and lineage metadata still match.

## Source review corrections included in this delivery

- Removed duplicate cursor columns in the Drift sync-profile table.
- Corrected migration guards so the v4 database adds cursor/lineage columns once, while databases that create new sync tables use the current table shape.
- Added strict parsing for the multi-parent event list and iterative ancestor traversal to avoid recursive call-stack growth.
- Corrected Firestore Rules so `baseEventIds` is an allowed optional list instead of a required single string.
- Hardened inbound replay and Firestore create rules to require UUID v4 event/device/parent identifiers, reject self-parent references, and reject duplicate causal parent IDs.
- Prevented already reviewed conflict events from being reinserted as pending during a repeated bootstrap.
- Added a durable `remoteBootstrapCompleted` flag so a multi-page bootstrap resumes without starting local uploads early.
- Re-check the active Firebase UID after token refresh and remote reads, and while processing paged sync/export results, to stop work after an account switch.

## Limits

- Cloud event history is not compacted into a snapshot; a new device may need multiple bounded download passes.
- Cloud archive export/restore is capped at 5,000 events and 50 MiB per archive in this increment. Larger ledgers require a future streaming/archive design. Restore is same-UID only.
- Sync is foreground/resume/network-triggered, not an always-running background service while the app is terminated.
- No destructive cloud-ledger reset is exposed. The event stream is append-only; a client-side reset would risk deleting another device's history or breaking causal ancestry. Start a new ledger with a separate Firebase account/project, or perform any exceptional administrative deletion only after a verified export and explicit owner action in Firebase Console.
- Firestore payloads are not end-to-end encrypted. App Check enforcement and final Firebase Console configuration require the project owner.
- The design has client-side validation only; no trusted backend is used.

## Verification status

No Flutter/Dart SDK was available in the authoring environment. No package resolution, Drift code generation, analyzer, test suite, Firebase Emulator Suite, Firestore Rules emulator validation, APK build, or signing was run. The zip archive can be inspected, but the source is not yet build-verified.


Additional source hardening (2026-12-14): inbound event envelopes and cloud archive parsing require UUID v4 for event, device, and parent IDs; reject repeated parent IDs and self-parent references before replay/restore. Firestore Rules also reject duplicate parent IDs. Sync and archive operations re-check the active UID around asynchronous boundaries. These source changes have not yet been validated with Dart analysis or Firebase Emulator tests.


Cloud archive restore now uses a Firestore create-only transaction for each event after preflight validation. This closes the race in which another device could create the same event ID between the preflight scan and a plain document `set`; restore refuses to overwrite a document that appears concurrently. The active Firebase UID is checked immediately before and after each transaction. This remains source-reviewed only until Emulator/integration tests are run.


### Cloud restore postflight verification — 2026-12-14
- After the create-only per-event restore writes, the client now re-reads the bounded cloud event stream and verifies exact event count, IDs, and immutable event contents against the archive. A different event appended during restore is detected and the restore is not reported as complete.
- This is detection, not a collection-wide lock: a different device can still write after postflight verification. The documented requirement to pause sync on other devices remains mandatory for a controlled restore.
- Outgoing causal parent validation now requires UUID v4, matching inbound and archive validation.
- These changes are source-level only; Flutter analysis and Firebase Emulator/device race tests remain pending.


### Outbound event create-only upload — 2026-12-14
- Replaced the outbound upload's separate document read followed by `set` with a Firestore transaction that reads the event document and creates it only when absent.
- If the document already exists, the transaction compares the immutable envelope and payload; mismatched content is rejected and the local outbox event remains pending for review.
- After the transaction, the client re-reads and verifies the committed immutable event before recording its server timestamp in the local upload receipt.
- This closes the client-side check-then-set overwrite race for concurrent uploads of the same event ID. It remains source-reviewed only; Firebase Emulator tests must race two clients uploading the same ID with identical and divergent contents.


### Monotonic inbound cursor — 2026-12-14
- Durable cursor advancement now validates the timestamp tuple and UUID event ID.
- Cursor state must be either fully empty or fully populated; partial persisted tuples fail closed instead of being silently overwritten.
- Cursor updates compare `(serverCreatedAt seconds, nanoseconds, documentId)` and ignore stale updates, preventing overlapping foreground/resume/connectivity sync operations from moving the durable cursor backwards.
- The cursor remains updated inside the same SQLite transaction as event application/conflict retention. This is source-level hardening; concurrency behavior still requires SQLite/integration tests.

### Serialized inbound pull execution — 2026-12-14
- Added an asynchronous queue around the remote pull routine in `CloudSyncService`, ensuring that overlapping pulls through the same service instance apply query pages sequentially.
- This supplements the monotonic SQLite cursor: monotonicity alone prevents rollback but cannot prevent a later page from advancing the cursor before an earlier page is applied.
- The queue is process-local and instance-local. It is not a cross-process, cross-instance, or server-wide lock; verify provider lifetime and exercise multi-instance behavior in integration tests. Other devices remain independent and are reconciled through immutable event IDs and causal lineage.
- Source-level change only; no Dart/Flutter/Firebase Emulator tests have been run.

### Causal-parent availability gate — 2026-12-14
- Before applying an inbound event, the client now verifies that every declared `baseEventId` exists in the same user's immutable Firestore event collection and has matching UID/eventId metadata.
- If a parent is missing or has invalid ownership metadata, the pull stops before applying the descendant. The durable cursor therefore remains before the blocked event and a later sync can retry after the parent becomes available.
- This is a fail-closed dependency gate, not a distributed lock. It adds up to eight document reads per inbound event and must be included in Spark quota/performance checks.
- Source-level change only; no emulator or integration tests have been run.

### Transfer-pair validation hardening — 2026-12-14
- Tightened remote transfer envelope validation: transfer ID and both ledger-row IDs must be UUID v4 values; both account IDs are required, valid UUID v4 values, and distinct.
- Tightened transaction row validation so transfer rows require a UUID v4 transferId and non-transfer rows cannot carry a transferId.
- Both rows continue to be applied inside the enclosing SQLite transaction in `applyRemoteSyncEvent`; a failure while validating/upserting either row rolls back the complete pair.
- Source-level change only; no Dart/Flutter/Emulator tests have been run.

### Conflict envelope identity validation — 2026-12-14
- Conflict resolution now parses the stored remote envelope defensively and verifies its eventId, entityType, and entityId against the persisted conflict record before changing conflict/outbox state.
- It validates the conflict UUID and operation/entity compatibility, and rejects invalid server timestamp components.
- The validated timestamp values are reused when storing the selected cloud baseline.
- Transfer conflict application remains routed through `_applyRemoteSyncPayload`, whose transfer branch validates both rows and applies them within the enclosing SQLite transaction.
- Source-level change only; no runtime tests have been executed.

### Late upload acknowledgement guard — 2026-12-14

The local upload acknowledgement now returns without changing receipts, event history, or entity baselines when the outbox row is no longer `pending`. This prevents an in-flight upload response from reviving a row that was marked `conflicted` or `superseded` while network I/O was in progress. It does not provide a cross-device lock; concurrent-flow integration tests remain required.

## Causal parent entity binding — 2026-12-14

Inbound synchronization now requires every declared parent document to belong to the same UID, entity type, and entity ID as its child event. Cloud archive validation applies the same entity-binding rule before accepting or restoring the archive. This prevents an otherwise valid event ID from being used to create a cross-entity causal edge that the per-entity ancestry resolver cannot traverse consistently. Runtime verification with Firebase Emulator remains required.


## Late upload failure acknowledgement guard

The upload failure callback now re-reads the outbox row inside a SQLite
transaction and records retry metadata only while the row is still `pending`.
A delayed network failure therefore cannot annotate a row that an inbound pull
or explicit conflict resolution has already moved to `conflicted`,
`superseded`, or `synced`. The update predicate also includes the pending
status as a defensive condition. This is source-reviewed but still requires
a deterministic two-device/race test before Phase 2 can be closed.


## Complete sync-run serialization

`CloudSyncService.syncNow()` now serializes complete synchronization runs
within its service instance, not only inbound pulls. This prevents overlapping
foreground/resume/connectivity triggers from concurrently uploading the same
pending outbox snapshot and acknowledging entity baselines in an unexpected
order. The Riverpod provider is a non-auto-dispose provider, so the service is
shared within the provider container. This is instance-local serialization
only: it is not a cross-process or cross-device lock, and multi-device races
still require emulator/integration coverage.


### Restore recovery hardening (v16)
- Interrupted restore resumes from an exact, causally closed subset rather than assuming server-timestamp order is a stable positional prefix.
- Every existing event must match its immutable archive envelope, and all parents of already-present events must also exist. Missing events are replayed topologically with create-only transactions.
- Unexpected cloud events and orphaned partial descendants remain fail-closed; postflight exact-stream verification is retained.
- Runtime concurrency and interruption tests remain pending.


### Shared in-instance cloud mutation queue — 2026-12-14
- Complete sync runs and cloud archive restores now use the same serialized operation queue in `CloudSyncService`. A restore requested from this service instance waits for an active sync run, and later sync requests wait until restore postflight verification finishes.
- The queue is process/service-instance local only. It does not coordinate another app process or another device; other devices must still pause synchronization during restore, and the existing create-only writes plus postflight verification remain necessary.
- This is source-level hardening only. Queue ordering, failure recovery, and restore-vs-sync behavior still require deterministic unit tests and Firebase Emulator/device integration tests.


### Shared cloud operation queue — archive export consistency (2026-12-14)
- Cloud archive export now uses the same per-service serialized queue as full sync and archive restore. This prevents an export from observing a cloud stream while this service instance is uploading or restoring events.
- The export remains a bounded snapshot ending at the latest event observed at its start; events appended by other devices after that boundary are intentionally excluded. This is not a distributed lock.
- If the app process is terminated during export, no completed archive is returned to the caller; the user can retry. Restore remains resumable only when the existing cloud subset is exact and causally closed.


### Shared local/cloud ledger mutation queue — 2026-12-14
- Added a process-scoped `CloudOperationQueue` provider shared by `CloudSyncService` and the local backup restore screen. Cloud sync, cloud archive export/restore, and local backup replacement now use the same FIFO queue when invoked through the application providers/UI.
- This prevents a local backup replacement from deleting/rebuilding the SQLite outbox and sync baselines while a cloud sync/export/restore operation is active in the same app process. A failed queued operation does not poison subsequent queue entries.
- The queue is not a cross-process or cross-device lock. Direct internal calls to `AppDatabase.restoreBackup` that bypass the application queue are not serialized; keep that method behind the queued application flow. Other devices remain independent.
- Added unit tests for FIFO ordering and queue recovery after a failed operation. Tests have been authored but not executed in this environment.


### Local backup restore and cloud-linked ledgers — 2026-12-14
- `restoreBackup()` now checks the local sync profile inside the same SQLite transaction before deleting any ledger or sync rows.
- If the ledger is bound to a Firebase UID, local JSON backup replacement is rejected before mutation. A local backup does not contain immutable cloud event history, causal lineage, upload receipts, or conflict baselines; clearing those tables and then bootstrapping would allow old cloud events to replay over the restored snapshot.
- Unlinked local ledgers can still be replaced atomically. Cloud-linked ledgers must use the cloud archive workflow or a separate local app-data profile for an isolated local restore.
- This is source-level hardening. Add database integration coverage proving rejection leaves all ledger/sync tables byte-for-byte logically unchanged, and proving unlinked restore remains atomic.


### Local backup restore guard verification (v21)

`AppDatabase` now accepts an optional Drift `QueryExecutor` for deterministic in-memory database tests while retaining the existing production connection by default. Added SQLite/Drift integration tests covering both sides of the local restore policy: a cloud-linked ledger rejects local JSON replacement and preserves its ledger account plus UID/cursor/bootstrap profile values; an unlinked ledger can still replace its local snapshot. These tests are authored but have not been executed in this environment. The cloud-linked test currently verifies account and sync-profile invariants; outbox/receipt/conflict row preservation and post-rejection sync behavior remain explicit Emulator/integration checkpoint items.


### Local restore rejection continuity verification (v22)
- Expanded the in-memory Drift integration test to assert exact preservation of the pending outbox event, payload and status; receipt ID; entity baseline payload/source event; conflict ID; event-history ID; and the existing UID/cursor/bootstrap values.
- After a rejected restore, the test reclaims the ledger with its original Firebase UID, confirms a different UID remains rejected, and creates a fresh local backup to verify the database remains readable.
- These are authored tests only. They have not been run in this environment; Flutter/Dart execution and Firebase Emulator validation remain required.


### Account lifecycle retry isolation (v23)
- SyncScreen observes Firebase auth UID changes and cancels retry timers created under the previous identity.
- Automatic sync checks the local ledger owner UID before attempting cloud work; a different signed-in account does not trigger repeated retries against a ledger permanently bound to another UID.
- Automatic sync re-checks the UID after asynchronous local-profile and connectivity reads.
- Results and errors from an in-flight sync are shown only while the initiating UID remains signed in.
- This is UI retry/lifecycle protection; CloudSyncService continues to enforce UID checks at cloud-operation boundaries.

### v24 authentication lifecycle hardening

`CloudSyncReport.authRequired` distinguishes authentication failures from ordinary retryable errors. `SyncScreen` cancels automatic retries and requests explicit reauthentication when the session is expired, revoked, disabled, or otherwise rejected as unauthenticated. The sync UI listens to ID-token changes to observe refreshes. No local ledger, Outbox, receipt, or cursor data is deleted by this handling.

Runtime verification has not yet been performed. See `PHASE_2_SECURITY_REVIEW.md` for the required Firebase Emulator/device scenarios.

### Firebase error classification and retry policy (v25)
- Added explicit `CloudSyncReport.retryable` metadata rather than treating every reported error as a reason for automatic retry.
- Firestore `permission-denied` now pauses automatic retries and points to Rules/App Check/project configuration review.
- `resource-exhausted` pauses automatic retries until quota reset or manual retry, preserving the Spark-only/no-billing policy.
- `failed-precondition`, `invalid-argument`, and `unauthenticated` are non-retryable; transient network/service failures remain eligible for bounded backoff.
- This classification is conservative: `permission-denied` can represent Rules or App Check rejection, and the client cannot always distinguish the root cause from the code alone. Emulator validation is still required.

### v27 — bounded outbound upload budget


Outbound synchronization now loads at most 25 pending events per run and caps the aggregate encoded event-envelope payload at 5 MiB per run. If the next valid event would exceed the aggregate budget, it is deferred without being marked failed or changed; it remains in the SQLite outbox for a later run. The per-event 900 KiB Firestore safety limit remains in force.

Each successful new event normally incurs one transaction read, one verification read, and one document create. An already-existing matching event normally incurs two reads and no create. Firestore transaction retries under contention can add reads, so these are nominal operation counts, not hard billing guarantees. The inbound pull page and causal-parent validation remain separate read costs.


- v28 corrects cloud archive restore quota messaging: nominally up to three Firestore reads per archive event and one create per event, before transaction retry amplification. The app cannot know remaining project quota and does not guarantee the operation will fit the daily Spark allowance.

### v29 — interruption-safe retry classification
- Centralized retry classification in `sync_retry_policy.dart`.
- Permanently invalid local outbound payloads (malformed JSON, oversized event, immutable cloud-content mismatch, or missing committed server timestamp) no longer trigger repeated automatic retries. Their outbox records are retained for review.
- Transient service/network failures remain eligible for the existing bounded backoff; permission/configuration/quota/auth failures retain their non-retryable behavior.
- Added unit tests covering transient Firebase failures, terminal Firebase codes, malformed local payloads, and unknown errors.
- The durable upload acknowledgement and inbound cursor transaction boundaries were reviewed and documented for interruption testing. No runtime test or APK build is claimed.


Additional integrity hardening (2026-12-14): local JSON backup restore rejects transaction/account currency mismatches and malformed UUID v4 identifiers in transfer rows. Added focused source tests; runtime execution remains pending.


### Cross-entity dependency blocking

Remote replay now reports a typed `RemoteEntityDependencyMissing` when a budget allocation arrives before its budget, a transaction revision arrives before its transaction, or a transaction/transfer references an account not yet applied locally. This is deliberately non-retryable for the same ordered cursor: repeatedly fetching the same page cannot reveal a later dependency event. The event remains unapplied and the durable cursor is not advanced. Currency mismatch is reported separately as malformed financial data. Runtime multi-device ordering scenarios remain required in Firebase Emulator/device verification.


### v32 inbound read-budget refinement
- Added pull-scoped reuse of causal parent document snapshots, including documents already read as part of a page. This is a read-efficiency optimization and preserves the existing fail-closed causal checks.
- No claim of runtime verification: Flutter/Dart tools and Firebase Emulator tests were unavailable during this source pass.


### v33 — final source-review corrections
- Corrected the cloud-restore read estimate from 2N to a nominal worst-case 3N+2: preflight reads up to N existing documents, create-only transactions can each read one of up to N missing documents, and postflight can read up to N+1 documents to detect a concurrent append. Both queries are now bounded by archive size plus one sentinel document; the +2 allowance is intentionally conservative. Fully-present archives generally avoid the transaction reads; retries and concurrent activity can exceed the estimate.
- Added `SyncCausalParentMissing` so a missing/invalid immutable causal parent is classified as non-retryable at the same durable cursor. The event is not applied and the cursor remains before it; a later manual/triggered pull can re-evaluate after reconciliation.
- Added/updated focused source tests for the 3N estimate and non-retryable causal-parent classification. Tests are authored, not executed.

- Bounded cloud-restore preflight and postflight queries to `archive.eventCount + 1` rather than the global 5,001-document cap. A cloud stream already larger than the supplied archive is rejected after at most one sentinel document beyond the archive size, avoiding a potentially disproportionate read burst for a small archive.


## Project-owner decisions — 2026-12-14

- Permanent Android application ID approved: `com.ledgerpulse.app`. The setup script applies this ID to Android Gradle namespace/applicationId and the MainActivity package; Firebase setup verifies an exact match.
- Flutter/Dart installation, Android platform generation, Firebase project selection and `firebase_options.dart` generation, Firebase Emulator tests, and Debug APK build are intentionally deferred to the advanced verification milestone. These are not represented as completed or passed.
- Phase 2 source implementation is considered ready for the deferred operational verification gate. Phase 3 must not begin until that gate is eventually completed and findings are resolved.


## v35 source review corrections

- FirebaseAuth subscriptions are created only when Firebase is enabled and successfully initialized.
- The Sync screen's outer exception handler respects `SyncRetryPolicy`, preventing automatic retry loops for permission, quota, invalid-data, and configuration failures.
- Overview offline-storage copy now accurately describes Firebase as an optional configured feature.
- No operational test or build is claimed; those checks remain deferred by project decision.


## Phase 2 closeout decision

Phase 2 source implementation is complete in v35. Operational verification has been deferred by explicit project-owner decision and is not represented as passed. Phase 3 source development may proceed; the deferred verification remains mandatory before production readiness or verified cloud operation.
