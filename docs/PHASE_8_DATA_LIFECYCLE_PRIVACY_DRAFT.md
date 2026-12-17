# LedgerPulse — Internal Privacy and Data Lifecycle Draft

> Status: internal engineering draft only. This is not a user-facing privacy notice, legal advice, or an approved retention policy. Unknown product, legal, and Firebase Console settings are deliberately marked **TBD** rather than assumed.

## 1. Data inventory visible in the current source

| Data class | Examples / identifiers | Current handling visible in source |
|---|---|---|
| Personal financial ledger | Accounts, transactions, categories, budgets, opening balances | Stored in the local Drift/SQLite database. |
| Currency configuration | Currency codes, symbols, minor-unit precision, exchange rates | Stored locally; sync events can carry currency and exchange-rate metadata. |
| Sync metadata | Firebase UID, event ID, device ID, entity type/ID, causal parent IDs, timestamps | Cloud path is `users/{uid}/syncEvents/{eventId}`; rules require a verified account and make events append-only. |
| Group finance | Group name/currency, member roles/status, balances, invitations, proposals, approved entries | Firestore collections under `groups/{groupId}`; active group members can read permitted group records. |
| Authentication | Firebase UID, email address, email-verification claim | Firebase Authentication is included in the app dependencies. MFA and session policy are not verified. |
| Exported data | Encrypted backup envelope; legacy JSON export | AES-GCM / Argon2id encrypted envelope exists and has unit-test coverage. Legacy JSON export is plaintext and must be treated as sensitive. |
| Device data | Local database and device identifiers | The database is opened through Drift `NativeDatabase`; no SQLCipher key setup or app lock is present in the reviewed connection path. |

The current dependency manifest does not declare an analytics or advertising SDK. This is a source-level observation, not a guarantee about future additions or Firebase Console settings.

## 2. Data flows

1. **Entry and local storage:** financial records are written to the local SQLite/Drift database. Local database contents are not currently encrypted at the SQLite layer.
2. **Optional cloud synchronization:** when Firebase runtime synchronization is enabled, authenticated records are represented as per-user Firestore sync events. Rules require a verified email claim and deny writes to unknown paths by default.
3. **Group collaboration:** group documents, invitations, proposals, balances, and approved entries are shared with authorized active group members according to Firestore Rules.
4. **Backup/export:** the encrypted backup envelope uses AES-GCM and Argon2id. Older JSON exports do not have equivalent protection.
5. **Engineering services:** GitHub Actions checks source and test code; OSV.dev receives dependency coordinates/versions for advisory lookup; npm and pub.dev are package distribution/audit services. Emulator tests use synthetic records and the `demo-ledgerpulse` project ID, not production credentials or real user records.

Firebase project region, retention configuration, App Check enforcement, and actual Console settings are **TBD** and must be verified by the project owner.

## 3. Retention and deletion — unresolved

No approved retention schedule was found in the reviewed project documentation. The following behaviors must not be promised to users until implemented and tested:

- **Account deletion:** the reviewed authentication repository exposes authentication operations but no complete account-deletion workflow that removes or anonymizes the Firebase identity, cloud sync history, local database, exports, and related data.
- **Local data deletion:** uninstalling the app, signing out, or removing a group member must not be assumed to securely erase the local ledger or cached group data.
- **Group member removal:** Firestore Rules revoke access for a removed member's future authorized reads, but this alone does not prove that previously synchronized local copies are purged.
- **Sync event retention:** sync events are append-only in the current rules. Retention, compaction, legal hold, and deletion semantics are not approved.
- **Backups:** backup-file expiry, deletion, recovery, and password-loss behavior are not defined. Legacy JSON exports remain readable plaintext.
- **Logs and diagnostics:** production logging/diagnostic retention and redaction rules are not yet documented.

## 4. Owner decisions required before release

| Decision | Required answer / evidence |
|---|---|
| Firebase data location | Select and record the production Firestore region and any applicable residency constraints. |
| Account deletion | Define what is deleted, anonymized, or retained; include local data, cloud events, groups, invitations, exports, and backups. |
| Group ownership after departure | Define whether financial history remains with the group, is anonymized, or is deleted when a member leaves or an account is removed. |
| Retention windows | Approve retention periods for sync events, audit history, backups, and diagnostic logs. |
| Local-device protection | Approve SQLCipher/key storage, migration, rollback, app-lock, and recovery behavior before implementation. |
| Backup policy | Decide password requirements, recovery expectations, legacy JSON migration, and file-expiry behavior. |
| Authentication policy | Verify email verification, MFA requirements, password/session policy, account recovery, and revocation behavior in Firebase Console. |
| App Check | Verify provider registration and enforcement for the production app; debug tokens must never be used in production. |
| Privacy contact and incident process | Provide the official contact channel, incident triage owner, and user notification process. |
| Legal review | Approve a user-facing privacy notice and terms appropriate to launch jurisdictions and target users. |

## 5. Release restrictions

Until the above decisions are approved and implemented:

- Do not describe local ledger data as encrypted at rest.
- Do not promise complete account deletion, secure erasure, or a retention period.
- Do not treat group balances or settlements as authoritative real-money accounting.
- Do not publish a privacy notice containing invented regions, retention periods, legal bases, subprocessors, or contact details.
- Do not release publicly or enable production Firebase services solely on the basis of the emulator tests.

## 6. Current disposition

This draft records the source-visible data map and explicitly identifies missing policy decisions. It does **not** close the privacy/data-lifecycle gate. Owner decisions, implementation, Firebase Console evidence, and a separate legal review remain required.
