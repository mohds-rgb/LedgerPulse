# Phase 8 — Local database protection and app-lock migration design

> Status: engineering proposal only. The owner has approved **Android only for the first release**. No database schema, encryption behavior, key, or user data was changed by this document. Android-specific implementation remains blocked on compatibility and recovery validation.

## 1. Security objective and current gap

The reviewed application currently opens its Drift database through the native SQLite path without a SQLCipher key being applied at database-open time. Financial records must therefore be treated as readable from the application database file by someone who obtains filesystem access to the device or an unprotected backup.

The goal is to protect the local ledger at rest, prevent casual access while the app is unattended, and preserve existing user data through a verifiable migration. An app-lock screen alone is not database encryption; database encryption alone does not prevent an already-unlocked app session from being used.

## 2. Proposed architecture (subject to approval)

### 2.1 Database encryption

- Use Drift's currently documented encrypted `NativeDatabase` path with SQLite3MultipleCiphers, subject to a compatibility spike against the exact locked Drift/sqlite3 versions and target ABIs. The official Drift guidance recommends this approach for new applications; do not add the legacy `sqlcipher_flutter_libs` path blindly.
- Apply the database key before Drift executes schema reads or migrations. A plaintext SQLite fallback is prohibited for normal operation.
- Keep the SQLCipher key separate from the database file. Never store it in source code, environment files, Firestore, ordinary preferences, logs, crash reports, or backup metadata.
- Generate a cryptographically random per-install database key using the platform cryptographic random source.
- Store the key using Android Keystore-backed protection through a maintained Android-compatible secure-storage implementation. Verify the actual plugin's Android implementation, key invalidation behavior, backup/restore behavior, and device/API-level support; do not assume that a Dart abstraction guarantees hardware-backed storage.
- Do not derive the database key directly from a short app PIN or biometric secret. Biometrics/PIN should gate access to the OS-protected key, not become the encryption key.
- Configure the sqlite3 build hook to bundle SQLite3MultipleCiphers (`hooks.user_defines.sqlite3.source: sqlite3mc`) only after upgrading to a Drift/sqlite3 combination that supports the documented hook. At database open, apply the key in `NativeDatabase`'s `setup` callback before Drift touches the database, and assert the `PRAGMA cipher` capability in a fail-closed check. Record the selected cipher, KDF, page-size configuration, and engine version. Do not treat an ordinary SQLite build as encrypted.

### 2.2 App lock

- Add an explicit lock state independent of authentication-provider login state.
- Lock on app backgrounding after a configurable, owner-approved timeout; immediately lock on explicit user action and after sensitive authentication failures.
- Require OS biometric/device credential confirmation where supported. Define a safe fallback for devices without biometrics; do not invent a weak universal PIN recovery path.
- On lock, stop access to repositories/providers that expose decrypted records and clear transient sensitive UI state where practical. Do not claim that memory can be perfectly wiped in managed Dart.
- On resume, require re-authentication before exposing financial screens. Do not silently unlock because Firebase still has a valid session.
- App lock is defense-in-depth and must not be described as protection against a rooted/compromised device or a malicious process running inside an unlocked app.

### 2.3 Backup and recovery

- Keep the existing encrypted backup envelope as a separate portability/recovery mechanism; database encryption keys and backup passphrases must not be conflated.
- Preserve a user-controlled recovery route. If the OS secure key is lost (device reset, app data cleared, secure-storage restore failure), the app must not silently create a new key and open an empty database as though the old ledger were recovered.
- Recovery must require an explicitly selected encrypted backup and its passphrase, or a clearly documented unrecoverable-data state. Never upload the local database key to the cloud as a convenience.
- Treat legacy plaintext JSON export as sensitive. The migration must not silently re-export it or delete user files without consent.

## 3. Non-destructive migration sequence

1. **Preflight:** identify the actual database path, schema version, database size, open connections, platform, and available disk space. Block migration if the app cannot safely obtain exclusive database access.
2. **User notice:** explain that the migration changes local storage format and require the app to be idle. Do not start it during sync, restore, import, or an active transaction.
3. **Recovery checkpoint:** create a temporary encrypted backup using the existing tested backup envelope. Verify the backup can be decrypted and parsed before proceeding. Keep it until post-migration verification succeeds.
4. **Key provisioning:** create a new random key and persist it in OS secure storage. Verify retrieval before touching the original database.
5. **Staged conversion:** copy/convert into a separate encrypted database file. Never encrypt in-place and never overwrite the only original database.
6. **Integrity verification:** run SQLite/SQLCipher integrity checks and Drift schema validation; compare row counts and stable identifiers for every financial table; verify balances, currency precision, causal sync metadata, and pending outbox events. Do not compare only aggregate totals.
7. **Atomic cutover:** close all database handles, preserve the original file, and switch to the encrypted file only after every verification passes. Use a recoverable rename/swap strategy appropriate to the target filesystem.
8. **Post-cutover checks:** reopen using the secure key, run read/write smoke tests, confirm sync queues and backups remain readable, and confirm the original plaintext file is no longer the active database.
9. **Rollback:** if any step fails, retain the original untouched file, restore the previous active path, remove only the incomplete staged file/key after confirming rollback, and report a clear failure. Never delete the original as part of automatic retry.
10. **Retirement:** only after a later successful app launch and a second verified backup may the user be offered deletion of the old plaintext database. Do not automatically erase it during the first migration release.

## 4. Required test gates

- Unit tests for key creation, secure-storage read/write failures, missing key, corrupted key, and key rotation failure.
- Integration tests on each supported platform for encrypted database creation, reopen, CRUD, schema upgrade, process restart, app background/foreground, and OS secure-storage behavior.
- Migration tests using representative synthetic legacy databases: empty, large, old schema, pending sync events, custom currencies, groups, and interrupted migration at every step.
- Verify that the converted database cannot be opened as ordinary plaintext SQLite and that no plaintext staging copy remains after a successful cutover.
- Verify rollback leaves the original byte-for-byte intact when conversion, integrity validation, secure storage, or atomic cutover fails.
- Backup/export/import tests must cover encrypted backup restore after reinstall/device key loss; do not assume OS secure storage is backed up.
- Manual security review of key lifecycle, logs, crash reporting, app-switcher previews, clipboard, screenshots, and device lock behavior.
- Keep the existing Drift multiple-database warning visible until its cause is resolved; do not suppress it as part of migration work.

## 5. Decisions required before implementation

| Decision | Proposed default / required confirmation |
|---|---|
| Supported platforms | **Owner-approved: Android only for the first release.** Other platforms are out of scope and must not be added to the release matrix without a new decision. The repository currently has no tracked Android scaffold. |
| Database engine | Approve a SQLCipher-compatible engine only after a compatibility spike confirms Drift support, maintenance status, ABI coverage, and build reproducibility. |
| Secure key storage | Android Keystore-backed key protection is the required design direction. The exact plugin, key invalidation behavior, restore-without-key behavior, and recovery UX must be validated before implementation. |
| Unlock method | Use Android BiometricPrompt with device credential only where supported and explicitly configured. A fallback policy must be tested against the Android API/device matrix; do not silently downgrade to an app-managed PIN. |
| Auto-lock timeout | Choose a duration; safe initial proposal is lock immediately when backgrounded, with optional short grace period only after usability review. |
| Recovery | Approve encrypted-backup-only recovery when OS key is lost; communicate that no recovery passphrase means local data may be unrecoverable. |
| Legacy plaintext retention | Keep original database until post-migration verification and a later successful launch; then request user consent before deleting it. |
| Migration rollout | Android first-release migration must be staged, recoverable, and opt-in until real-device interruption/rollback tests pass; no silent destructive migration. |

## 6. Explicit non-goals

- This proposal does not add a server-side trusted group-accounting validator and does not close LP-SEC-01.
- It does not implement account deletion, retention policy, Firebase Console configuration, Android app signing, or penetration testing.
- It does not make a local app lock equivalent to device security or protect a compromised/rooted device.
- It does not authorize a production release or real-value group settlements.

## 7. Go/no-go rule

Implementation may begin only after the owner confirms the target platform(s), secure key storage/recovery model, unlock fallback, timeout, and legacy-data retention approach. Migration is a release blocker until automated migration/rollback tests and real-device tests pass. Until then, the existing local database remains classified as unencrypted at the SQLite layer.


## 8. Current upstream compatibility note

The current Drift encryption guide recommends SQLite3MultipleCiphers with `NativeDatabase` for new FFI-based applications. It configures the sqlite3 build hook with `source: sqlite3mc`, applies `PRAGMA key` in the executor `setup` callback, and recommends checking `PRAGMA cipher` so a regular SQLite binary cannot silently be mistaken for an encrypted build. Drift 2.32.0+ uses sqlite3 3.x; this project was previously verified with Drift 2.31.0, so dependency and native-binary compatibility must be proven before implementation. Do not copy legacy `sqlcipher_flutter_libs` instructions into this newer stack without compatibility evidence.

Reference: https://drift.simonbinder.eu/platforms/encryption/


## 9. Owner platform decision recorded

The owner explicitly approved **Android only** as the first-release platform on 2026-12-17. This resolves the platform-scope question only. It does not approve a specific secure-storage plugin, biometric fallback, auto-lock timeout, recovery policy details, dependency upgrade, database migration, or deletion of the legacy plaintext database.

The next engineering gate is an Android-only compatibility spike against the currently locked dependency graph and the Android native build/ABI matrix. Until that spike and device tests pass, the database remains unencrypted at the SQLite layer and release remains blocked.
