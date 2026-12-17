# Phase 8 — Multi-device synchronization and restore race review

> Status: source review only. No synchronization code, Firestore data, or restore state was changed. Concurrency tests remain deferred and have not been run in this review.

## 1. Existing safeguards confirmed

The current source contains meaningful protections:

- `CloudSyncService.syncNow()` uses the shared `CloudOperationQueue` to serialize sync with local backup replacement within one app process.
- `_pullRemoteEvents()` has a process-local future tail so overlapping pulls through the service are serialized.
- The pull uses a durable monotonic cursor and stable ordering by server timestamp plus document ID.
- Uploads use Firestore transactions for existence-check/create, protecting immutable event IDs from concurrent overwrite.
- Cloud archive restore is create-only. It checks existing event identity/content, requires a causally closed existing subset, and writes each missing event in a transaction.
- Restore performs a postflight read and compares the resulting cloud stream with the archive before declaring success.

These are source-level observations, not fresh test results.

## 2. Remaining cross-device boundary

The serialization mechanisms are process-local. They do not coordinate two physical devices or two app processes.

The source comments explicitly state:

- The shared queue is process-local; other devices must pause sync during cloud restore.
- The restore preflight cannot lock the user's entire Firestore event collection.
- The postflight detects writes that race during restore, but cannot prevent or detect a new write that occurs after the final verification read.

The Firestore rules currently allow an authenticated, verified owner to append sync events and do not expose a server-controlled per-user restore lock. Therefore the application relies on an operational instruction to pause sync on other devices during restore.

## 3. Risk classification

**LP-SEC-05 remains OPEN pending multi-client verification and a documented operational boundary.**

A restore may correctly detect a concurrent append during its active window and fail closed, but the process-local queue does not guarantee that all devices remain paused. A later append after the postflight verification is a subsequent valid sync event, not a restore overwrite; the restore result only proves the stream matched at the time of that final read.

Do not describe the current mechanism as a distributed lock or as preventing every cross-device race.

## 4. Safe completion options

1. **Documented coordinated restore (no new hosting):** require the user to pause sync on every other device, show a clear restore-in-progress warning, run preflight and postflight checks, and report that the guarantee is bounded to the verification instant. This is a procedural safeguard, not a server-enforced lock.
2. **Server-enforced restore lease:** introduce a trusted coordinator that atomically claims a per-UID restore lease and makes all uploads reject while the lease is active. This requires a trusted backend and corresponding Firestore Rules changes; evaluate hosting and ongoing costs against the free-only policy before selecting it.
3. **Do not support cross-device cloud restore as an unattended operation** until one of the above is verified.

## 5. Deferred verification matrix

Use at least two independent clients and synthetic accounts/data:

- Two devices pull the same pages concurrently; verify no cursor skip and no duplicate local application.
- Device A restores while device B attempts an unrelated append before/during/after postflight.
- Same event ID is uploaded by both clients with identical content and with conflicting content.
- Process termination after each restored document; retry must be idempotent.
- Token expiry/UID switch during pull and restore.
- Restore archive has a missing causal parent, extra cloud event, malformed timestamp, duplicate ID, or changed payload.
- Confirm the restore never overwrites or deletes an existing immutable event.
- Verify the final cursor and complete event ID/content set on both devices.

## 6. Current disposition

- [x] Confirmed process-local sync/pull serialization.
- [x] Confirmed transactional create-only event upload and restore writes.
- [x] Confirmed restore postflight archive comparison.
- [x] Identified explicit cross-device pause requirement and post-verification timing boundary.
- [ ] Multi-device adversarial tests — deferred, not run.
- [ ] Server-enforced restore lease — not implemented; cost and architecture decision required.
- [ ] Owner-approved operational restore procedure — not yet recorded.

**Gate: OPEN / NOT VERIFIED.**