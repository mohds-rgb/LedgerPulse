# Phase 7 — Local database and backup protection design

## Status

Part 2 source inspection and architecture research. This document records the recommended implementation path; it does not claim that local database or backup encryption has already been implemented.

Branch: `phase-7-security-verification`.

## Current source state confirmed

- The app opens `ledgerpulse.sqlite` through Drift `NativeDatabase.createInBackground` using ordinary SQLite; there is no encryption key or encrypted SQLite build configuration.
- The database schema is currently version 11. The database file is in the application documents directory.
- `LedgerBackup` is portable JSON, format version 3 / database schema version 4. The importer accepts the legacy v2/schema v3 format as well as current v3/schema v4.
- The local backup screen exports `.json` and explicitly warns that it is unencrypted. It currently accepts files up to 25 MiB.
- `CloudEventArchive` is a separate portable JSON format, version 1, with a 50 MiB parser limit and a 5,000-event cap. It contains owner-bound immutable event envelopes and causal parent IDs.
- Local backup replacement is rejected for Firebase-linked ledgers because a local snapshot does not contain cloud event history, causal lineage, receipts, or conflict baselines. This guard must remain.
- The current project has no committed Android platform folder or platform manifest in which secure-storage backup exclusions could be configured. The planned Android/iOS device configuration therefore cannot be treated as complete.

## Research outcome and recommended components

### 1. Encrypt the Drift database with SQLite3MultipleCiphers

The current Drift version is `^2.28.1`. Drift's current encryption guide recommends its FFI `NativeDatabase` path with SQLite3MultipleCiphers, configured using the sqlite3 build hook:

```yaml
hooks:
  user_defines:
    sqlite3:
      source: sqlite3mc
```

The guide states that this setup is available from Drift 2.32.0 with sqlite3 3.x. The existing pinned Drift version predates that path. The eventual dependency update must therefore align `drift`, `drift_dev`, and the sqlite3 build-hook configuration rather than adding an unrelated SQLCipher plugin to the current executor.

The encryption key must be set in the native database `setup` callback before Drift issues any query. The runtime must verify that the cipher-enabled SQLite build is actually present; it must fail closed rather than silently opening a plaintext database if the cipher is unavailable.

References:
- https://drift.simonbinder.eu/platforms/encryption/
- https://pub.dev/packages/drift/changelog
- https://pub.dev/documentation/sqlite3/latest/

### 2. Store the database key in platform secure storage

Recommended package for evaluation: `flutter_secure_storage`, using Android Keystore-backed storage and iOS Keychain. Generate a random 256-bit database key with a cryptographically secure random source. Never derive the database key from a UID, device ID, email, static constant, or ordinary user preference.

The key must never be logged, placed in source control, written into the database, or included in an export. Secure storage failures, missing keys, or failed authentication must stop database opening with a privacy-safe recovery message; the app must not silently create a new empty ledger over the old file.

Important platform constraint: the secure-storage documentation warns that Android Auto Backup can restore encrypted preference data without the device-bound key and recommends disabling Auto Backup or excluding the secure-storage data. The database itself must also not be restored independently of its key. The Android manifest and backup rules must be configured and verified once the Android platform project exists. User-created encrypted exports become the portable recovery mechanism.

References:
- https://pub.dev/documentation/flutter_secure_storage/latest/
- https://pub.dev/packages/flutter_secure_storage

### 3. Encrypt portable exports with a user-held backup password

The local ledger backup and cloud event archive are distinct data models and must remain distinct. The proposed approach is an authenticated-encryption envelope around the existing serialized JSON payload; do not rewrite or flatten either inner format.

Recommended cryptographic building blocks for evaluation:
- AES-256-GCM authenticated encryption.
- A unique cryptographically random nonce for every encryption operation.
- A fresh salt and a password-based key derivation function for each export.
- Argon2id is listed by the maintained Dart `cryptography` package as its recommended password KDF; benchmark parameters on supported devices before fixing them. PBKDF2-HMAC-SHA-256 is a possible fallback only if measured compatibility/performance requires it and parameters are selected against current security guidance.
- Authenticate the envelope header (format, version, KDF parameters, salt, nonce, and payload type) as associated data.
- Never store the password or derived key in secure storage. The user must retain the password separately from the export file.

The envelope must be versioned and bounded before allocation/decryption. It must reject unsupported KDF parameters, malformed lengths, oversized payloads, wrong passwords, and authentication failures with generic messages. The export should use a distinct extension (for example `.lpbackup`) so it is not mistaken for plaintext JSON.

References:
- https://pub.dev/packages/cryptography
- https://pub.dev/documentation/cryptography/latest/cryptography/

## Required migration and recovery invariants

### Existing plaintext database to encrypted database

Applying `PRAGMA key` directly to the existing plaintext file is not a valid migration. Drift's encryption guide documents a separate-copy migration using a temporary database and `PRAGMA rekey`. LedgerPulse must extend that pattern with application-specific safeguards:

1. Acquire the app's database-operation gate and stop sync/background database work.
2. Close the Drift connection cleanly and checkpoint/close SQLite sidecar state before copying.
3. Preserve the original plaintext database untouched as the rollback source.
4. Create an encrypted temporary copy using the selected cipher and a key stored in secure storage.
5. Open the temporary database with the encryption key and verify cipher availability, schema version, `PRAGMA integrity_check`, and representative row counts across financial and sync tables.
6. Only after successful verification, atomically switch the active database path and reopen Drift.
7. Keep the original file until the encrypted database has been reopened successfully. Delete the plaintext original and temporary files on a best-effort basis only after success; do not claim secure erasure on flash storage.
8. On any failure, retain the original database and key state needed for rollback. Never create an empty database as a fallback.

The migration must include all tables, not only the tables currently represented in `LedgerBackup`: sync profiles, outbox, receipts, entity states, conflicts, event history, and every financial table must be preserved. The portable local backup is not a substitute for this migration because it intentionally omits cloud synchronization metadata.

### Existing plaintext JSON backups

- Continue to import existing `LedgerBackup` v2 and v3 JSON backups through the current validators.
- New exports should be encrypted once the password-based envelope is implemented.
- Legacy plaintext import must show a clear warning before processing and must not silently re-export as plaintext.
- Keep the inner `LedgerBackup` format version and validation rules unchanged unless a separately reviewed data-model change requires it.

### Cloud event archives

- Keep the current archive event validation, causal ordering, owner binding, event limits, preflight/postflight restore checks, and create-only semantics.
- Encrypt the whole archive envelope for export/import; do not alter event IDs, lineage, timestamps, or Firestore document structure.
- Never use a local JSON snapshot to replace a cloud-linked ledger; preserve the existing fail-closed guard.

## Implementation gates before changing runtime code

- [ ] Confirm the target platform scope. Current committed source has no Android/iOS platform project to configure or validate.
- [ ] Approve the Drift/sqlite3 version alignment and SQLite3MultipleCiphers build-hook migration.
- [ ] Approve platform secure-storage key lifecycle and Android backup exclusion policy.
- [ ] Approve the user-password model for portable backups (password required on every encrypted export/import; no server escrow).
- [ ] Implement and test crash-safe plaintext-to-encrypted database migration, including all sync tables and WAL/SHM cases.
- [ ] Implement and test versioned authenticated backup envelopes for both local and cloud archive exports.
- [ ] Add compatibility tests proving legacy JSON backups still import and encrypted backups round-trip.
- [ ] Run migration/restore tests on a real Android test device before claiming at-rest protection.

## Explicit non-goals and cautions

- No custom cipher, home-grown key derivation, reversible obfuscation, hard-coded key, or password stored beside the backup.
- No paid service, Firebase billing upgrade, Cloud Function, or remote key escrow.
- No automatic destructive migration and no deletion of the only plaintext source before encrypted verification.
- Encryption at rest does not protect data while the app is unlocked, from a compromised/rooted device, screenshots, memory inspection, or a malicious app with sufficient device access.
- Encrypted backups do not protect users who choose weak passwords or lose their passwords.
- Encryption does not erase previously exported plaintext JSON files or guarantee secure deletion from flash storage.

## Part 2 assessment

The architecture is technically feasible without paid services, but implementation is not safe to start as a blind package addition. The current Drift version, missing platform project, Android backup behavior, and preservation of sync metadata make this a coordinated migration. Runtime code changes remain gated on the explicit decisions above. No package was added, no database schema was changed, and no existing backup format was invalidated in this part.

## Implementation update

### Completed in source on the Phase 7 branch

- Added `EncryptedBackupEnvelope`, a versioned authenticated envelope using AES-256-GCM and Argon2id. The header (format, payload type, KDF parameters, salt, and nonce) is authenticated as associated data.
- KDF parameters are fixed and strictly validated on import (19 MiB memory, 2 iterations, parallelism 1, 32-byte key); untrusted files cannot request arbitrary expensive KDF settings.
- Encrypted export payloads are bounded to 50 MiB and the envelope to 70 MiB. Salt, nonce, and authentication tag lengths are checked before decryption.
- Added password dialogs requiring at least 12 characters and confirmation on export. Passwords are neither persisted nor included in files.
- Local database exports now use `.lpbackup`; cloud event archives use `.lparchive`. Both are encrypted before file save.
- Existing `.json` backup and cloud archive files remain importable only after an explicit plaintext warning. Inner JSON models and their version numbers remain unchanged.
- Added source-level tests for round-trip, wrong password, payload-type mismatch, tampering, unsupported KDF parameters, and short passwords. Tests have not been executed.

### Still gated / not implemented

- The SQLite database itself is still plaintext at rest. The project has no committed Android platform project or manifest; therefore secure-storage backup exclusions cannot be added or verified in this source-only stage.
- The database migration requires aligned Drift/sqlite3 versions, the cipher-enabled native build, secure key lifecycle, and a crash-safe copy/reopen verification across all financial and sync tables. It must not be activated before the Android project and migration test environment exist.
- Existing plaintext files already exported by users are not retroactively encrypted or securely erased.
- Password-encrypted export protection does not protect the live app while unlocked and does not provide password recovery.

