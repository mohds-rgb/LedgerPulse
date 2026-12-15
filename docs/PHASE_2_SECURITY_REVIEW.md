# LedgerPulse Phase 2 — source-level security review

Review scope: source code and configuration in this delivery. This is not a penetration test, Firebase Rules Emulator result, or production security certification.

## Safeguards present in source

| Area | Current safeguard | Status |
|---|---|---|
| Firebase identity | Email/password sign-in, email verification required before cloud sync/archive actions, ID token refresh before cloud operations | Implemented in source; runtime not tested |
| Local account isolation | One local SQLite ledger is bound to one Firebase UID; switching UID is rejected | Implemented in source; migration/runtime tests pending |
| Firestore ownership | Reads and creates are limited to the authenticated UID's `users/{uid}/syncEvents` path | Rules authored; Emulator validation pending |
| Event immutability | Firestore event documents may be created, but update/delete are denied | Rules authored; Emulator validation pending |
| Event envelope | Allowlisted keys, UUID v4 event/device/parent IDs, bounded parent list, supported entity types, schema version and server timestamp checks | Rules + client checks; Emulator validation remains pending |
| Conflict integrity | Causal parent IDs, per-entity baselines and explicit conflict review; no Last Write Wins | Implemented in source; concurrency tests pending |
| Transfer integrity | Transfer pair replay uses one local SQLite transaction and validates both sides | Implemented in source; tests pending |
| Archive recovery | Same-UID only, UUID envelope validation, causal graph validation, bounded size/count, non-destructive causally-closed subset restore | Implemented in source; interruption and Rules tests pending |
| App Check | Debug provider for debug builds; Play Integrity for release builds | App initialization is implemented; Firebase Console registration/enforcement remains an owner prerequisite |

## Important residual risks

1. **No end-to-end encryption.** Event payloads are readable by the Firebase project and by a user who has authorized access. Firestore Rules are access control, not encryption.
2. **Local SQLite is not encrypted by this implementation.** Device-level security and OS storage protections still matter. App-level database encryption is not included in the zero-cost MVP foundation.
3. **Local and cloud JSON archives are not encrypted.** They contain sensitive financial information and must be stored privately.
4. **No trusted backend.** A modified client can bypass local validation. Rules restrict account ownership and the event envelope, but do not independently enforce every financial business rule.
5. **App Check enforcement is not enabled by source code.** The owner must register the final Android app and Play Integrity provider, observe valid traffic, and only then decide whether to enforce it in Firebase Console.
6. **No destructive cloud reset.** Client-side mass deletion is intentionally not implemented because it could invalidate other devices' event ancestry and recovery cursors.
7. **No global restore lock.** The owner must pause synchronization on other devices during archive restore. A postflight verification now detects an unrelated event appended during the restore and refuses to report completion, but it cannot prevent writes after verification. This remains a manual multi-device safety requirement and must be included in Emulator/device tests.
8. **No background guarantee.** Automatic sync is foreground/resume/network-triggered, not an OS-scheduled worker while the app is terminated.

## Owner prerequisites before a real cloud test

- The permanent Android `applicationId` is approved as `com.ledgerpulse.app`. Android generation and Firebase project selection are intentionally deferred to the advanced verification milestone.
- Keep the project on Spark; do not attach Cloud Billing or upgrade to Blaze.
- Enable Email/Password, create Firestore, and publish `firestore.rules`.
- Register App Check for the final Android app. Keep enforcement disabled until valid app traffic is verified.
- Restrict Firebase project Console access and protect local/cloud archive files.

## Required verification checkpoint

The integrated testing milestone must include Firestore Rules/Auth with Firebase Emulator Suite, UID-switch rejection, local migration from every supported schema version, archive export at 0/1/limit/over-limit records, same-UID and cross-UID restore, interrupted causally-closed-subset restore, mismatched archive rejection, duplicate event IDs, malformed causal graphs, and event-history replay after cloud restoration. Also run analyzer, Drift code generation, all tests, and a debug APK build.

By explicit project-owner decision on 2026-12-14, Flutter/Dart installation, Firebase Emulator validation, Android generation, Firebase app configuration, and APK build are deferred to the advanced verification milestone. None of these runtime checks is claimed as passed. A source-level hardening pass additionally rejects malformed UUID v4 event/device/parent identifiers and self-parent references before replay, and Firestore Rules now enforce UUID v4 format for event/device/parent IDs at write time; the Rules Emulator must still validate the deployed rules syntax and behavior.


Additional source hardening (2026-12-14): inbound event envelopes and cloud archive parsing now require UUID v4 for event, device, and parent IDs; reject repeated parent IDs and self-parent references before replay/restore. These source changes have not yet been validated with Dart analysis or Firebase Emulator tests.


## Additional hardening pass — 2026-12-14

- Firestore Rules now reject duplicate causal parent IDs as well as self-parent references. The rule checks every possible pair within the bounded eight-item parent list; the client parser already rejects duplicates.
- Sync and cloud archive operations re-check the active Firebase UID after token refresh and after remote reads, and re-check identity while processing paged results. This reduces the risk of continuing a long-running operation after an account switch.
- These are source-level safeguards only. Firebase Rules syntax/limits and account-switch races still require Emulator/device integration tests. A narrow race can always exist between a synchronous identity check and a subsequent operation; the UID-scoped Firestore Rules remain the authoritative cloud boundary.


### Cloud restore write-race hardening
- Each restored event is now written through a Firestore transaction that first verifies the target document does not exist. This prevents a concurrent same-ID event from being overwritten after the initial archive preflight scan.
- The active UID is rechecked immediately before and after each transaction.
- Remaining verification: exercise two concurrent restore/sync clients in Firebase Emulator and confirm one operation fails safely without replacing the winning document.


### Restore postflight verification — 2026-12-14
- After writing the archive, the client re-reads the complete bounded event stream and checks exact count, event IDs, and immutable event contents. Unexpected concurrent appends or mismatched documents cause restore to fail closed.
- This does not provide a server-enforced collection lock; synchronization must remain paused on other devices throughout the restore.
- Outgoing causal parent IDs are now checked as UUID v4 at enqueue time, matching inbound and archive validation.
- Runtime validation remains pending.


## Inbound cursor concurrency review — 2026-12-14

The durable inbound cursor is now monotonic across overlapping sync invocations. Updates validate the complete `(seconds, nanoseconds, documentId)` tuple, reject partial stored cursor state, and ignore attempts to write an earlier tuple. The update remains in the same SQLite transaction as event application or conflict retention. This mitigation is source-reviewed only and must be exercised with concurrent pull tests before Phase 2 can close.

## Overlapping inbound pull execution — 2026-12-14

A monotonic cursor alone is insufficient if two pull loops overlap: a later page could be applied and advance the cursor before an earlier page finishes. `CloudSyncService` now serializes pull calls through an async queue on the service instance, preserving page application order for callers sharing that instance.

Limitations and required verification:
- The queue is local to one `CloudSyncService` instance, not a distributed lock.
- Confirm the provider returns a shared service instance for all sync triggers in the app.
- Test overlapping foreground, resume, and connectivity-triggered pulls.
- Test multiple service instances against the same SQLite database; if the application can create them concurrently, move serialization to a database-level lease/lock before closing Phase 2.

## Causal parent availability — 2026-12-14

Inbound processing now checks every declared causal parent document in the same UID-scoped Firestore collection before applying the descendant. Missing or malformed parent documents stop the pull before `applyRemoteSyncEvent`, so the durable cursor does not advance past the blocked descendant.

Residual considerations:
- The check establishes parent document existence and ownership, not full recursive graph validity on every pull. Full graph validation remains part of archive validation.
- This increases Firestore reads by up to eight per event; validate expected usage against Firebase Spark quotas.
- A permanently missing parent blocks later events in the ordered pull until repaired. This is intentional fail-closed behavior; the user-facing error must be clear and recoverable.
- Test parent-arrives-later, permanently-missing-parent, wrong-UID-parent, and parent/child ordering in Firebase Emulator before Phase 2 closure.

## Transfer pair identity and account linkage — 2026-12-14

Remote transfer validation now requires a UUID v4 transfer ID, two distinct UUID v4 ledger-row IDs, and two distinct UUID v4 account IDs. Each row's account is subsequently checked for existence and matching currency by `_upsertRemoteTransaction`. Non-transfer rows carrying a transferId are rejected.

The two row upserts execute inside the SQLite transaction opened by `applyRemoteSyncEvent`, so a validation or account failure on the second row should roll back the first row as well. This rollback property still requires an integration test using the actual Drift/SQLite runtime.

## Conflict envelope integrity — 2026-12-14

`resolveSyncConflict` now validates the persisted conflict envelope identity against the conflict table row before marking the conflict resolved or superseding outbox entries. It checks event ID, entity type, entity ID, operation validity, delete-operation compatibility, and server timestamp bounds. Malformed or mismatched stored conflict data fails before local mutation.

The existing outer Drift transaction remains responsible for rolling back all resolution changes if applying a cloud transfer payload or creating a local merge event fails. This requires a runtime rollback test.

## Late upload acknowledgement guard — 2026-12-14

`markSyncEventUploaded` now acknowledges only outbox rows that are still `pending`. The upload itself performs network I/O before the local acknowledgement transaction, so an inbound pull or explicit conflict resolution can change the row to `conflicted` or `superseded` during that interval. A late acknowledgement must not revive that row, create a receipt for it, or overwrite the entity baseline with an event that is no longer the active local branch. The cloud event remains immutable; subsequent pull/history processing remains responsible for observing any event that was committed remotely.

This guard is a local state-integrity measure, not a distributed lock. Concurrent upload/pull/conflict-resolution behavior still requires integration testing with multiple clients and Firebase Emulator.

## Causal parent entity binding — 2026-12-14

Inbound synchronization now requires every declared parent document to belong to the same UID, entity type, and entity ID as its child event. Cloud archive validation applies the same entity-binding rule before accepting or restoring the archive. This prevents an otherwise valid event ID from being used to create a cross-entity causal edge that the per-entity ancestry resolver cannot traverse consistently. Runtime verification with Firebase Emulator remains required.


### Late upload failure callback

`markSyncEventFailed` now mirrors the state guard used by
`markSyncEventUploaded`: it checks the outbox row inside a SQLite transaction
and updates retry metadata only if the row remains `pending`. This prevents a
late network error from modifying retry metadata after the event has been
conflicted, superseded, or acknowledged by another path. Runtime race coverage
is still outstanding.


### Concurrent sync triggers

The entire `syncNow` operation is now queued per `CloudSyncService` instance.
This closes the same-instance overlap window spanning bootstrap, outbox upload,
and the final pull. It does not coordinate multiple service instances,
processes, or devices. The provider currently exposes a shared non-auto-dispose
service instance; tests must still verify repeated triggers and multi-device
conflicts.


### Interrupted cloud archive restore — causally closed subset recovery (2026-12-14)

The prior resume check treated existing archive documents as a positional prefix after sorting by server timestamp and document ID. Restored documents receive fresh server timestamps at commit time; timestamp ties can make document-ID tie-breaking differ from the archive's topological order. A valid partial restore could therefore be rejected on retry.

Restore now accepts any existing set only when every existing document exactly matches its archive envelope and every causal parent of every existing event is also present. Missing events are then created in the archive's validated topological order using create-only Firestore transactions. Unexpected documents, content mismatches, and orphaned existing descendants still fail closed. Postflight exact-stream verification remains in place. This improves interruption recovery but does not create a collection-wide lock; other devices must pause synchronization, and Emulator tests remain required.


### Restore versus regular synchronization — 2026-12-14
- The previous queue serialized `syncNow()` calls but did not include `restoreCloudArchiveJson()`. A same-instance sync trigger could therefore overlap restore preflight, writes, or postflight.
- Both operations now enter one shared cloud-mutation queue. The queue remains local to one `CloudSyncService` instance and is not a distributed lock. Multi-device pause remains mandatory.
- Required tests: start sync then restore; start restore then sync; fail restore midway then verify the next queued sync runs; verify a failed operation does not poison the queue.


### Archive export serialization (2026-12-14)
- Export previously ran outside the shared sync/restore queue. It now waits for an active sync or restore and blocks later same-instance mutations until its bounded export snapshot is complete.
- This provides same-service-instance ordering only. It does not freeze writes from other devices; the export's upper-bound cursor intentionally excludes events appended after the initial latest-event observation.
- Account UID checks remain in place around asynchronous export reads. A process termination prevents delivery of a completed JSON result; retry is safe because export is read-only.
- Pending verification: test export queued behind sync/restore, sync queued behind export, UID switch during paged export, and export interrupted by process termination.


### Shared local/cloud ledger mutation queue — 2026-12-14
- Added a process-scoped `CloudOperationQueue` provider shared by `CloudSyncService` and the local backup restore screen. Cloud sync, cloud archive export/restore, and local backup replacement now use the same FIFO queue when invoked through the application providers/UI.
- This prevents a local backup replacement from deleting/rebuilding the SQLite outbox and sync baselines while a cloud sync/export/restore operation is active in the same app process. A failed queued operation does not poison subsequent queue entries.
- The queue is not a cross-process or cross-device lock. Direct internal calls to `AppDatabase.restoreBackup` that bypass the application queue are not serialized; keep that method behind the queued application flow. Other devices remain independent.
- Added unit tests for FIFO ordering and queue recovery after a failed operation. Tests have been authored but not executed in this environment.


### Local backup restore on a cloud-linked ledger — 2026-12-14
A local JSON backup contains ledger records but omits the cloud event stream, causal ancestry, receipts, conflict records, and acknowledged entity baselines. The previous replacement flow deleted local sync metadata and reset bootstrap/cursor state while retaining the Firebase UID binding. On the next sync, bootstrap could replay the existing cloud history against the restored local snapshot. `AppDatabase.restoreBackup()` now reads the sync profile inside its replacement transaction and rejects the operation before the first delete whenever `ownerUid` is set. The unlinked local restore path remains transactional. This must be covered by SQLite/Drift integration tests; the guard does not alter cloud archive restore behavior.


### Local backup restore guard verification (v21)

`AppDatabase` now accepts an optional Drift `QueryExecutor` for deterministic in-memory database tests while retaining the existing production connection by default. Added SQLite/Drift integration tests covering both sides of the local restore policy: a cloud-linked ledger rejects local JSON replacement and preserves its ledger account plus UID/cursor/bootstrap profile values; an unlinked ledger can still replace its local snapshot. These tests are authored but have not been executed in this environment. The cloud-linked test currently verifies account and sync-profile invariants; outbox/receipt/conflict row preservation and post-rejection sync behavior remain explicit Emulator/integration checkpoint items.


### Local restore rejection continuity verification (v22)
- Expanded the in-memory Drift integration test to assert exact preservation of the pending outbox event, payload and status; receipt ID; entity baseline payload/source event; conflict ID; event-history ID; and the existing UID/cursor/bootstrap values.
- After a rejected restore, the test reclaims the ledger with its original Firebase UID, confirms a different UID remains rejected, and creates a fresh local backup to verify the database remains readable.
- These are authored tests only. They have not been run in this environment; Flutter/Dart execution and Firebase Emulator validation remain required.


### Account lifecycle and retry review (v23)
Auth changes now cancel retry timers and reset retry backoff. Automatic retries are suppressed when the local sync profile belongs to another UID, and the expected UID is revalidated after asynchronous preflight work. In-flight sync status is not surfaced after the initiating account changes. This does not unlock or migrate a ledger between Firebase accounts.

## Authentication session expiry and revocation handling (v24)

- SyncScreen now observes Firebase ID-token changes rather than only auth-state changes, so token refresh/session transitions are visible to the sync lifecycle.
- Automatic retries stop when Firebase reports an unauthenticated or terminal account/token error. The UI asks the user to sign out and sign in again instead of retrying a revoked session indefinitely.
- CloudSyncReport carries an explicit `authRequired` flag for authentication failures returned from bootstrap, upload, and pull paths; the presentation layer does not infer this state from display text.
- Transient network/service failures continue to use bounded retry scheduling.
- This is client-side lifecycle handling, not a replacement for Firestore Security Rules. Rules remain the authorization boundary.
- Required emulator/device verification: revoke/disable a test account while signed in, attempt sync, confirm no retry loop and no event loss; sign in again as the same UID and confirm queued events resume; sign in as a different UID and confirm the local ledger remains isolated.

## Firebase failure classification and retry control (v25)

- `CloudSyncReport` now exposes `retryable` separately from `authRequired`.
- `permission-denied` pauses automatic retries because Firestore Rules or App Check/project configuration must be reviewed; repeated identical requests cannot repair that state.
- `resource-exhausted` pauses automatic retries so a Spark quota/service limit is not hammered. The UI directs the user to wait for quota reset and retry manually; it does not recommend enabling billing.
- `failed-precondition` and `invalid-argument` are treated as non-retryable until configuration/request data is corrected.
- Transient network/service failures retain bounded retry behavior. The UI schedules retries only when the report marks the failure retryable.
- Firebase Emulator tests for Rules rejection, App Check rejection, quota/error mapping, and recovery after configuration correction remain required. Error codes alone may not distinguish every App Check failure from a Rules denial.

### Outbound quota budget — v27


- [x] Bound pending outbound event count to 25 per sync run.
- [x] Bound aggregate encoded outbound envelope bytes to 5 MiB per run.
- [x] Defer events beyond the aggregate budget without changing their pending state.
- [ ] Emulator test: 26+ pending events are uploaded over multiple runs without skipping or duplicating events.
- [ ] Emulator test: aggregate payload budget defers the next event and later resumes it.
- [ ] Measure transaction retry read amplification under concurrent same-ID uploads.

Nominal outbound cost per newly-created event is one transaction read, one verification read, and one document create; matching pre-existing events normally cost two reads and no create. Transaction retries may add reads. This is an operation budget, not a guarantee of exact billed usage.


### Cloud archive restore operation budget — v28

- Corrected the restore confirmation estimate. The former message said up to N reads and N writes, but omitted the final verification scan and the read performed by each create-only transaction.
- For an archive containing N events, nominal restore reads are bounded by approximately 2N: up to N during the existing-stream preflight, up to N transaction existence reads across missing events, and up to N during postflight. More precisely, if M events are missing, the preflight reads N-M, transaction reads M, and postflight reads N, totaling 2N before transaction retries. Writes are at most N creates.
- Firestore transaction retries, concurrent devices, and unrelated project usage can increase actual consumption. The client cannot inspect remaining daily Spark quota, so the UI explicitly labels the estimate and does not promise quota availability.
- Export performs one latest-event lookup plus paged event reads; a boundary probe can add one read at the 5,000-event limit. The archive cap remains 5,000 events / 50 MiB.
- No restore batching or parallelism was added: per-document create-only transactions and postflight verification remain intact to preserve append-only behavior and race detection.
- Required Emulator validation: empty-cloud restore, fully-present resume, partial causally-closed resume, interrupted restore, transaction retry, and concurrent unrelated append. Verify measured reads/writes against the estimate.

### v29 retry and interruption review
- The outbound event is committed to Firestore before SQLite marks its outbox row synced. A process interruption in that gap is recovered by retrying the same immutable event ID; the Firestore transaction verifies exact content and does not overwrite a divergent document.
- Each inbound event application/conflict and its monotonic cursor advancement occur inside the same SQLite transaction. A process interruption therefore leaves either both committed or neither committed for that event.
- Permanent local payload failures are distinguished from transient transport failures to avoid endless automatic retry loops. The original outbox event remains retained; a user-facing repair/review workflow is still required for malformed legacy data.
- Required validation: run the new retry-policy unit tests and the documented device/Emulator interruption scenarios before closing Phase 2.


### Local backup ledger-integrity validation — 2026-12-14

- Local backup validation now builds an account-to-currency index and rejects any transaction whose currency differs from its referenced account. This prevents a restored ledger from mixing currency units inside a single account balance.
- Transfer backup rows now require UUID v4 transaction, transfer, and account identifiers before restoration. The existing pair checks continue to require exactly one incoming and one outgoing row, distinct accounts, equal amount/currency/time, and matching deletion state.
- Added source tests for account/transaction currency mismatch, matching-currency acceptance, and malformed transfer identifiers. These tests were added but not executed in this environment.
- This is client-side backup validation, not a substitute for trusted-server validation.


### Cross-entity dependency handling

Remote replay now reports a typed `RemoteEntityDependencyMissing` when a budget allocation arrives before its budget, a transaction revision arrives before its transaction, or a transaction/transfer references an account not yet applied locally. This is deliberately non-retryable for the same ordered cursor: repeatedly fetching the same page cannot reveal a later dependency event. The event remains unapplied and the durable cursor is not advanced. Currency mismatch is reported separately as malformed financial data. Runtime multi-device ordering scenarios remain required in Firebase Emulator/device verification.


### Inbound causal-parent read reuse (v32)

- Each inbound pull now keeps a pull-scoped cache of immutable parent event documents. Documents already included in a fetched page are reused directly, and repeated parent references across events/pages do not trigger duplicate point reads within that pull.
- The cache is discarded after the pull. A parent that was absent or unavailable can therefore be fetched again on a later sync attempt; no negative result is persisted across runs.
- This optimization does not reorder events, advance the cursor past a blocked child, or bypass UID/entity binding checks. It reduces redundant reads only.
- Remaining validation: measure actual Firestore reads in Emulator for repeated parents, parents present in the current page, and a parent that appears only on a later sync run. Confirm immutable event assumptions and pull cursor behavior on device.
- Source change only; Dart analysis, unit tests, Emulator tests, and device tests have not been run.


### v33 — final source-review corrections
- Corrected the cloud-restore read estimate from 2N to a nominal worst-case 3N+2: preflight reads up to N existing documents, create-only transactions can each read one of up to N missing documents, and postflight can read up to N+1 documents to detect a concurrent append. Both queries are now bounded by archive size plus one sentinel document; the +2 allowance is intentionally conservative. Fully-present archives generally avoid the transaction reads; retries and concurrent activity can exceed the estimate.
- Added `SyncCausalParentMissing` so a missing/invalid immutable causal parent is classified as non-retryable at the same durable cursor. The event is not applied and the cursor remains before it; a later manual/triggered pull can re-evaluate after reconciliation.
- Added/updated focused source tests for the 3N estimate and non-retryable causal-parent classification. Tests are authored, not executed.

- Bounded cloud-restore preflight and postflight queries to `archive.eventCount + 1` rather than the global 5,001-document cap. A cloud stream already larger than the supplied archive is rejected after at most one sentinel document beyond the archive size, avoiding a potentially disproportionate read burst for a small archive.
