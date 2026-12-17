# Phase 8 — current verification and release-gate status

## Repository state

- Repository: `mohds-rgb/LedgerPulse` (private).
- Work remains isolated to `phase-8-advanced-verification`; no merge to `main`, release, or billing change was made.
- `pubspec.lock` refresh commit: `7f71dd281c3c6e21c4eafd4e112b82a7a9f806e3`; lockfile blob SHA: `9fd431bce14ca0f47d23f855fba45001feef25d5`.
- Locked SDK constraints: Dart `>=3.13.0-0 <4.0.0`; Flutter `>=3.35.6`.
- Lockfile refresh workflow run #4 succeeded and confirmed `pubspec.lock` was already up to date; no additional lockfile commit was created.
- Latest code-bearing commit: `4b95211c4ef3196bd0c03614ef2b6495aeef0a17`; subsequent changes are documentation-only and remain on `phase-8-advanced-verification`.

## Verified automated evidence

### Flutter / Dart CI

- Latest completed verification: workflow run **#52**, ID `50120766584`, on commit `4b95211c4ef3196bd0c03614ef2b6495aeef0a17`.
- Result: **success** using Flutter 3.50.3 stable / Dart 3.14.3.
- Dependency resolution, lockfile artifact upload, Drift generation, `flutter analyze --no-fatal-infos`, and the full test suite completed successfully.
- **84 tests passed**; test log ended with `All tests passed!`.
- Analyzer output contained **160 info-level findings, 0 warnings, and 0 errors**. Because CI uses `--no-fatal-infos`, these informational lints did not fail the run; they remain cleanup debt, including deprecated Flutter APIs, async `BuildContext` guidance, and style suggestions.
- The current branch differs from the tested commit only by documentation updates. The verification workflow ignores documentation-only pushes, so those updates do not invalidate the code verification.

### Non-failing Drift runtime warning observed in tests

- The successful test log emitted Drift's warning that multiple `AppDatabase` instances using the same `QueryExecutor` can race and corrupt data.
- Direct inspection found the app's Riverpod `databaseProvider` creates one `AppDatabase` per provider container and closes it on disposal. The two test files that construct databases directly use `NativeDatabase.memory()`; one restore test creates a second in-memory database for the restored copy.
- The inspected call sites do not conclusively establish that the same executor instance is shared. The warning is not a test failure, but its root cause has not been conclusively isolated.
- Do not silence it with `dontWarnAboutMultipleDatabases`. Keep it as a low-level follow-up: verify executor identity/lifecycle in the test harness and confirm production uses one managed database instance per app lifecycle.

### Full reachable-history secret scan

- Latest completed Gitleaks run #48, ID `50121670799`, succeeded on documentation commit `1a4a43892f74ccfd6066db40c2104116a9149909`.
- The built-in Gitleaks action scans only the latest commit by default; the explicit second step uses Gitleaks 8.24.3 with `--log-opts="--all"`, full checkout history, and redacted output.
- Result: **452 commits scanned**, **no leaks found**.
- Coverage is limited to reachable refs fetched at the scanned commit; unreachable Git objects, external forks, clones, and copies are not covered.

### Independent dependency advisory audit

- OSV audit run #4, ID `50117199859`, completed successfully on commit `c8a7f2324a2c2ee954b31785eb69816d4dea2585`.
- **111 hosted Pub package versions** were checked against OSV.dev; **5 SDK packages** were listed separately as non-hosted/skipped.
- Result: **no known OSV advisories matched** the locked hosted package versions.
- Downloaded and reviewed artifact `osv-pub-dependency-audit`, ID `17144299586`, SHA-256 `3573410ca3d589a2b2582f4275e4264f8002d8af4d25f5530faf5c30f986ce8f`, expires 2026-12-31. It includes the full 111-package inventory, the five skipped SDK entries, and an empty findings array.
- This is evidence against current OSV coverage only, not proof of zero vulnerabilities. See `PHASE_8_PART_3_OSV_DEPENDENCY_AUDIT.md`.

## Confirmed unresolved release blockers

| Gate | Evidence / status |
|---|---|
| Firebase Rules / Emulator | Initial local Firestore Emulator authorization suite passed **25/25** tests (run #4, ID `50120766542`). Covers private sync events, cross-user isolation, group reads, member removal, invitations, proposal permissions, role promotion, and balance-write linkage. Full lifecycle, multi-client concurrency, and arithmetic invariants remain open; see `PHASE_8_PART_4_FIRESTORE_RULES_EMULATOR.md`. |
| Group financial integrity | **Critical LP-SEC-01:** client calculates group splits/balances; Firestore Rules do not independently recompute every accounting invariant. No real-value group accounting until a trusted validator exists or this use is disabled. |
| Local database protection | **High LP-SEC-03:** Drift opens `ledgerpulse.sqlite` through `NativeDatabase.createInBackground`; no SQLCipher/encryption key setup or app lock is present in the connection path. Treat local ledger contents as plaintext at application level. |
| Encrypted backup/export | AES-256-GCM / Argon2id envelope implementation and its unit tests were exercised by CI. Target-device export/import, file lifecycle, and restore behavior remain unverified. Legacy JSON exports remain sensitive plaintext. |
| Firebase operational settings | Auth policy, MFA posture, App Check registration/enforcement, session revocation, and Console settings need owner-side verification. |
| Android build/device | No `android/` directory exists in the tracked tree. No APK build, install, or device lifecycle test has been performed. |
| GitHub owner settings | GitHub branch metadata returns `protected: false` for both `main` and `phase-8-advanced-verification`; classic branch protection is not active on either. The protection-detail endpoint returns 403 and the rulesets endpoint states GitHub Pro or a public repository is required, so ruleset state cannot be verified. Do not make this private repository public or upgrade the plan without explicit approval. |
| Privacy/data lifecycle | An internal source-based draft now exists at `PHASE_8_DATA_LIFECYCLE_PRIVACY_DRAFT.md`. It is not an approved policy; retention windows, account/group deletion behavior, cache cleanup, privacy notice, data residency, and incident process remain unresolved. |
| Node test-toolchain dependencies | `npm audit --audit-level=high` passed with no high/critical findings, but reported **7 moderate** transitive advisories in test-only `glob@10.5.0` / `minimatch@9.0.9` dependencies under `archiver-utils` and `exegesis`. No risky cross-major overrides were applied; review remains open. |\n| Independent penetration test | Not performed. |

## Remaining external evidence and safety requirements

1. Owner verifies Firebase Console settings and GitHub owner-level security settings; record only non-sensitive evidence.
2. Extend the passing 25-test emulator suite to cover remaining invitation/manual-link/member-removal lifecycle cases, then test at least two disposable clients for concurrency/restore scenarios. The current rules suite uses simulated auth claims and does not verify Firebase Auth Console policy.
3. Approve a local-data protection design and target-platform setup before adding database encryption, app lock, or Android scaffolding. Do not migrate or destroy the only data copy without a verified rollback.
4. Review and approve the internal data-lifecycle draft, implement the agreed deletion/retention behavior, and complete an independent security assessment before public release.
5. Review the non-failing Drift multiple-instance warning in the test harness without suppressing it.\n6. Review or safely remediate the seven moderate npm advisories in the emulator's development-only dependency tree.

## Safety disposition

**Phase 8 remains in progress. LedgerPulse is not approved for public production or real-value group finance.** Flutter CI (84 tests), Firestore Rules Emulator (25 tests), reachable-history secret scanning (452 commits), and the independent OSV package audit (111 hosted Pub packages, no matches) have evidence. The emulator's test-only Node toolchain still has seven moderate advisories. They do not close Firebase Console settings, device validation, local-data protection, group-accounting integrity, privacy-policy approval, owner settings, or penetration-test gates. The privacy draft is a planning artifact only. No paid service, billing change, merge to `main`, or release is authorized.


## Latest continuation — local database protection design

- Added `docs/PHASE_8_LOCAL_DATABASE_ENCRYPTION_APP_LOCK_DESIGN.md` in commit `d1a81e35e91d91a57b50379b4788378c724fc573`.
- The document defines a non-destructive SQLCipher evaluation, OS-backed key storage, app-lock separation, encrypted-backup recovery, staged migration, integrity verification, rollback, and required test gates.
- This is a design artifact only. No database code, schema, platform scaffold, key material, or user data was changed.
- Implementation remains blocked pending owner decisions on supported platform(s), key-storage/recovery behavior, unlock fallback, lock timeout, and retention of the original plaintext database.
- Existing release blockers remain open, especially trusted group-accounting integrity (LP-SEC-01), local encryption/device testing (LP-SEC-03), account/data deletion, Firebase Console verification, GitHub owner controls, and independent penetration testing.



## Encryption design compatibility correction

- Updated `docs/PHASE_8_LOCAL_DATABASE_ENCRYPTION_APP_LOCK_DESIGN.md` in commit `a0a1dbd8ce8e01ae6c92de57d21d04c0d9b62823` to align with the current official Drift encryption guidance.
- Current Drift guidance recommends SQLite3MultipleCiphers with the FFI `NativeDatabase` path, a sqlite3 build hook (`source: sqlite3mc`), key setup before Drift accesses the database, and a runtime cipher-capability check. Drift 2.32.0+ uses sqlite3 3.x; the project's previously verified lockfile was Drift 2.31.0, so a compatibility upgrade and native build test are still required.
- This correction prevents implementing the older `sqlcipher_flutter_libs` setup blindly. No dependency, database, or platform code has been changed by this documentation correction.
- Reference: https://drift.simonbinder.eu/platforms/encryption/

## Final technical closeout assessment

- Added `docs/PHASE_8_FINAL_TECHNICAL_CLOSEOUT.md` in commit `cb9905a4135393d9087acfa07bc56c4dc08d3a7c`.
- This assessment consolidates existing automated evidence, remaining release blockers, owner-side evidence, and the exact criteria required to close Phase 8.
- **Phase 8 remains open.** The assessment explicitly prevents documentation-only changes from being treated as closure of encryption, trusted accounting, device, Firebase Console, deletion/privacy, or independent assessment gates.
- No production configuration, billing, merge, release, or destructive migration was changed.
