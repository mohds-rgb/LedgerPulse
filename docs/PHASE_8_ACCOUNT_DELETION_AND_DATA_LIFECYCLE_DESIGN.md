# Phase 8 — Account deletion and data lifecycle design

> Status: engineering design and source inventory only. This document does not implement deletion, change Firestore rules, erase local data, or approve a retention schedule. No destructive action is authorized by this design.

## 1. Security objective

Provide an explicit, authenticated, recoverable account-closure workflow that does not silently orphan financial records, transfer one person's local ledger to another identity, bypass append-only cloud history, or destroy group records that other members still need.

Account deletion is a multi-system lifecycle operation. Firebase Authentication deletion alone is not a complete LedgerPulse deletion operation.

## 2. Source inventory confirmed on `phase-8-advanced-verification`

| Data domain | Source-visible location | Deletion implication |
|---|---|---|
| Authentication identity | Firebase Authentication; `AuthRepository` currently exposes sign-in, registration, password reset, and sign-out only | No complete deletion or recent-reauthentication workflow exists in the repository. |
| Personal ledger | Local Drift/SQLite database: accounts, categories, transactions, revisions, budgets, currencies, exchange rates | Must not be deleted merely because Firebase sign-out or account deletion succeeds. |
| Local sync ownership | `sync_profiles.ownerUid`, device ID, linked timestamp and remote cursor/bootstrap state | The ledger is bound to one Firebase UID. A different UID must not inherit or upload it. |
| Pending sync work | `sync_outbox` with event ID, payload, status, attempts and errors | Pending events must be frozen and reconciled before cloud identity removal; otherwise data may be uploaded after a deletion request or become unrecoverable. |
| Cloud personal history | `users/{uid}/syncEvents/{eventId}` | Firestore rules make these events append-only: client update/delete is denied. A trusted administrative deletion mechanism and explicit retention decision would be required for physical deletion. |
| Group identity and membership | `groups/{groupId}`, `members/{uid}`, manual participant documents, `memberUids`, `ownerUid` | Removing an account can affect group ownership, membership, invitations, and access. The group history cannot be treated as private user data only. |
| Group financial history | `balances`, `proposals`, `approvedEntries` | Deleting or rewriting these records may alter the financial history seen by other participants. Preserve integrity unless an approved policy and trusted process specify otherwise. |
| Invitations | `invitations` subcollection; pending invitation contains invitee email and expiry | Pending invitations created by or addressed to the account need explicit cancellation/redaction semantics. |
| Portable backup | `LedgerBackup` and encrypted backup envelope | The current portable backup covers personal-ledger records, not group records or cloud sync history. It cannot be described as a complete account archive. |
| Local files and secure keys | SQLite database, exported files, future Android Keystore key | Firebase account deletion cannot erase local files or user-managed exports. Device-level cleanup requires a separate confirmed local operation. |

## 3. Non-negotiable invariants

1. Re-authenticate the user recently before starting account closure; require explicit confirmation that distinguishes account closure from sign-out.
2. Freeze new sync scheduling and reject new outbound uploads for the closing UID as soon as a durable closure state is established.
3. Never silently discard pending outbox events. Produce a clear preflight report and require an explicit user choice where unsynchronized records would otherwise be lost.
4. Never bind the existing local ledger to a different Firebase UID. The current single-UID ownership guard remains in force.
5. Do not delete local SQLite records until the cloud and group consequences are resolved, the user has had a clear export opportunity, and the local deletion step is separately confirmed.
6. Do not claim cloud deletion while append-only sync events remain. A server-side deletion job must report exactly what was deleted, anonymized, retained, or blocked.
7. Do not rewrite group balances, approved entries, or financial history as a side effect of deleting an identity.
8. Every multi-step operation must be idempotent, resumable, auditable without logging financial payloads, and fail closed when an ownership or permission check is uncertain.
9. No automatic deletion of exported backup files; the user controls copies outside the app.
10. No retention duration, legal basis, data residency, or user-facing legal promise is invented by engineering.

## 4. Proposed lifecycle state machine

Use a server-authoritative closure request with a stable request ID and explicit states:

- `requested`: recent authentication and confirmation completed; request recorded.
- `preflight_blocked`: unresolved pending sync, group ownership, or unavailable administrative deletion capability.
- `ready_for_processing`: user choices and required group actions are complete.
- `processing`: server-side operations are being applied idempotently.
- `cloud_complete`: all approved cloud deletion/anonymization actions are confirmed; retained records are enumerated.
- `local_cleanup_pending`: local ledger, sync profile, pending queues, caches, and local key still require device-side cleanup.
- `completed`: cloud and local steps are separately confirmed, with a minimal non-sensitive completion receipt.
- `failed_retryable` / `failed_manual_review`: partial failure is preserved and the user is told what remains; never report success.

The closure request must not store passwords, access tokens, database keys, backup passphrases, or raw financial payloads.

## 5. Required execution sequence

### A. Preflight on device

1. Require a verified, recently reauthenticated Firebase user.
2. Acquire the shared cloud-operation queue so sync, backup replacement, and closure preflight cannot race within the process.
3. Stop background/manual sync scheduling for the closing UID and prevent new outbound writes.
4. Read the local sync profile and pending outbox count. Detect pending, failed, conflicted, or partially uploaded events.
5. Offer the existing encrypted personal-ledger backup and verify its envelope before any destructive local operation. Explain its scope limitations: no group records and no complete cloud event archive.
6. Display group memberships and identify groups where this UID is owner/admin/member, including unresolved invitations and linked manual participants.
7. Do not continue while any required status cannot be established online.

### B. Resolve group consequences

For each group, the policy must choose one of these explicit outcomes before implementation:

- Transfer ownership to a consenting, eligible active account member, using a trusted atomic operation that updates both group owner metadata and the authoritative owner role.
- Close/archive a group only if every affected member's access and financial-history expectations are defined and the operation is authorized.
- Retain the group and its financial history while removing or pseudonymizing the departing account's personal identity, only under an approved retention policy.
- Block account deletion until the group owner transfers ownership or the group is resolved.

Current source does not provide an owner-transfer workflow. The owner role is protected against ordinary role changes/removal. No option should be selected implicitly.

For non-owner memberships, revoke future access using the membership status and membership index consistently. Preserve approved entries and balance history as group records unless an approved policy says otherwise. Pending proposals/invitations authored by the departing account need a defined cancellation or reassignment rule; do not silently approve or delete them.

### C. Trusted cloud processing

1. Use a trusted server-side administrative component only if its hosting and operational cost are verified against the project's free-only policy. Do not assume Cloud Functions, Cloud Run, or another backend is free or enabled.
2. Validate the caller, recent-authentication proof, closure request ID, UID ownership, and current membership state server-side.
3. Mark the UID as closing in a server-controlled registry so clients/rules reject new sync uploads and group mutations during processing.
4. Apply the approved group membership/ownership changes transactionally and idempotently.
5. Apply the approved personal cloud-event deletion or anonymization policy using administrative credentials unavailable to the mobile client. Respect retention/legal holds if later approved.
6. Revoke refresh tokens/sessions and delete the Firebase Authentication identity only after the server-side data steps reach a safe terminal state.
7. Persist a minimal result manifest containing request ID, operation outcomes, timestamps, and non-sensitive record counts; never include financial payloads or secrets.

No such trusted deletion service or server-controlled closure registry was found in the inspected source. Client-side Firestore rules currently deny deleting sync events, so a client-only implementation is not viable.

### D. Local cleanup

Only after cloud processing and user confirmation:

1. Recheck that the local database is still bound to the closing UID and that no new sync work can start.
2. Close database handles and remove local sync outbox, receipts, conflict/event history, profile binding, personal ledger tables, and cached group data according to the approved local-data policy.
3. Remove app-managed encryption keys only after the encrypted-database migration exists and the deletion semantics are verified.
4. Do not delete user-managed backup/export files. Explain that copies saved outside app storage are not remotely erasable.
5. Verify the local database is empty/unavailable and that no stale provider or background worker can reopen the old ledger.
6. If local cleanup cannot complete (device offline, process killed, storage failure), preserve a resumable pending state and do not claim full completion.

## 6. Required product and owner decisions (blocking)

| Decision | Why it blocks implementation |
|---|---|
| Group owner deletion | Must choose ownership transfer, group closure, or retention/blocking. Current code has no transfer workflow. |
| Financial-history retention after member departure | Approved entries and balances affect other members; deleting or anonymizing them changes group records. |
| Pending proposals and invitations | Must decide cancel, retain, or reassign without changing financial intent. |
| Pending personal sync outbox | Must decide whether to require successful sync, export-and-discard, or block closure. Never discard silently. |
| Cloud event disposition | Firestore rules prohibit client deletion; retention/anonymization needs a trusted administrative mechanism and approved policy. |
| Hosting/cost | Any server-side privileged deletion path must be costed and checked against free-only constraints before adoption. |
| Local ledger after cloud account deletion | Choose retain as local-only with explicit warning, or separately confirmed local erase. It must never be silently rebound to another UID. |
| Backups and exports | Define how users manage copies and whether any app-managed backup metadata is retained. |
| Retention/legal review | Approve periods, data residency, legal holds, privacy notice, contact and incident process outside engineering assumptions. |

## 7. Security and failure scenarios to cover at the deferred verification milestone

- Reauthentication expired, revoked session, email unverified, or UID changes during preflight.
- Offline device, Firestore unavailable, quota exceeded, or trusted deletion service unavailable.
- Two devices initiate closure concurrently or one device continues an older sync retry.
- A new event arrives while preflight is running; closure must freeze writes before final reconciliation.
- Pending outbox includes an event not yet acknowledged remotely.
- Group owner has no eligible successor; two owners are never created; last owner cannot disappear.
- A member is removed while another device has cached group data.
- A pending invitation is accepted concurrently with closure.
- Process death after every state transition; retry must not duplicate or skip operations.
- Cloud deletion partially succeeds before Auth deletion; retry must resume safely.
- Local database handle remains open or a background worker attempts to reopen it.
- Backup restore or app reinstall occurs during/after closure.
- Logs, analytics, crash reports, and completion receipts contain no passwords, tokens, keys, email invitation payloads, or financial details.

## 8. Explicit implementation boundary

Safe engineering work may proceed on non-destructive inventory, state-machine documentation, and tests using synthetic data. Do not add a user-facing delete button, call `User.delete()`, add broad Firestore delete permissions, purge local tables, remove sync events, or transfer group ownership until the blocking policy choices and trusted execution mechanism are approved.

## 9. Current disposition

**Account deletion gate: OPEN / NOT IMPLEMENTED.** The inspected source has no complete account deletion workflow. A client-only deletion would be incomplete because cloud sync events are append-only and group financial history is shared. The next safe implementation step is to settle the group and pending-outbox policies and determine whether a zero-cost trusted administrative mechanism is available. Until then, sign-out remains distinct from account deletion, and local financial data must be treated as retained.
