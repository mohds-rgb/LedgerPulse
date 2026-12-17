# Phase 8 — Android encryption compatibility spike

> Status: investigation record only. No dependencies, native binaries, database files, keys, or user data were changed. This document records the approved platform scope and the current compatibility gap; it is not proof that encrypted SQLite works on a device.

## 1. Approved target

- First release platform: **Android only**, explicitly approved by the owner on 2026-12-17.
- Android application ID: `com.ledgerpulse.app`.
- Other platforms are outside the first-release test and support matrix.
- The current repository tree has no `android/` directory. Therefore there is no tracked Android Gradle project, manifest, signing configuration, APK, or device test evidence in this branch.

## 2. Current repository evidence

| Item | Observed value | Consequence |
|---|---|---|
| Direct Drift constraint | `drift: ^2.28.1` | Constraint permits compatible 2.x versions but does not itself prove encryption support. |
| Locked Drift | `2.31.0` | Below the Drift 2.32.0+ baseline identified in the upstream encryption guidance for sqlite3 3.x. |
| Locked drift_dev | `2.31.0` | Must be upgraded in a coordinated and reproducible dependency change if required by the selected encryption integration. |
| Locked sqlite3 | `2.9.4` | The existing native SQLite stack has not been shown to include SQLite3MultipleCiphers. |
| `sqlite3_flutter_libs` | Not present in lockfile | No evidence of an explicitly bundled encrypted SQLite native engine. |
| `sqlite3mc` | Not present in lockfile | No evidence that the SQLite3MultipleCiphers build hook is installed/configured. |
| Database connection | `NativeDatabase.createInBackground(file)` | Current database opens without an encryption key or cipher verification. |
| Android project | No `android/` directory in branch root | Native Gradle build, ABI packaging, and Android runtime checks cannot currently be performed from this repository state. |

## 3. Required technical direction

Follow the current Drift encryption guide for the modern FFI path:

1. Use SQLite3MultipleCiphers only after confirming its maintenance, license, Drift compatibility, and Android ABI packaging.
2. Upgrade Drift and its generator as one controlled dependency change to a mutually compatible release that supports the documented sqlite3 3.x build-hook path.
3. Configure the sqlite3 build hook with the documented `sqlite3mc` source. Do not infer that the build is encrypted merely because the Dart package resolves.
4. Apply the database key in the native executor setup callback before Drift executes schema queries or migrations.
5. Verify cipher availability at runtime (including the documented `PRAGMA cipher` capability check) and fail closed if the native binary is ordinary SQLite or the cipher is unavailable.
6. Provision a random database key and protect it with Android Keystore-backed storage. Verify the concrete plugin's implementation and key invalidation semantics; never put the key in preferences, source, Firebase, logs, or backup metadata.
7. Keep database encryption distinct from the backup encryption passphrase and from app-lock authentication.

Reference: https://drift.simonbinder.eu/platforms/encryption/

## 4. Compatibility spike acceptance criteria

The spike is complete only when all of the following evidence exists:

- Reproducible `flutter pub get` and native Android build with the chosen pinned dependency graph.
- Successful builds for every Android ABI included in the first release (document the exact ABI set; do not claim untested ABI coverage).
- Runtime proof that the packaged SQLite engine exposes the selected cipher and rejects an ordinary SQLite binary.
- Create, close, reopen, CRUD, Drift schema migration, and process-restart tests against an encrypted database.
- Proof that the database file cannot be read as an ordinary plaintext SQLite database.
- Android Keystore create/read failure, key invalidation, device credential change, app-data restore without key, and reinstall recovery tests.
- No key material in logs, crash output, preferences, Firebase, or exported metadata.
- A signed or debug APK smoke test on a physical Android device; emulator-only success is insufficient for Keystore/device credential claims.
- Full Flutter analyze/test suite and relevant Firestore emulator tests remain passing after the dependency change.

## 5. Migration safeguards — mandatory

- Do not modify the existing plaintext database in place.
- Do not open an existing database with a newly generated key and then create an empty ledger on failure.
- Before conversion, create and verify a recovery backup using the existing encrypted backup envelope.
- Convert to a separate staged encrypted file; compare every table's row count and stable record IDs, plus sync outbox/cursor/causal metadata and currency precision.
- Run integrity/schema checks, close all handles, and perform a recoverable cutover only after all checks pass.
- Retain the original plaintext file through at least one later successful app launch and a second verified backup. Do not automatically delete it.
- Test failure at every migration step, including disk-full, process kill, app backgrounding, OS restart, secure-storage failure, and interrupted rename/cutover.
- No migration is authorized by this document.

## 6. Current decision

**Compatibility result: NOT RUN / NOT PROVEN.** The locked dependency graph is still Drift 2.31.0 + sqlite3 2.9.4, with no sqlite3mc package or Android project in the branch. A dependency upgrade or database migration must not be represented as complete until the spike criteria above pass. The local database remains unencrypted at the SQLite layer.
