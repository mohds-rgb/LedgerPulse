# Phase 8 — current verification and release-gate status

## Repository state

- Repository: `mohds-rgb/LedgerPulse` (private).
- Working branch: `phase-8-advanced-verification` only.
- `main` has not been changed, merged, or released.
- The committed `pubspec.lock` refresh was created by workflow run #3 as commit `7f71dd281c3c6e21c4eafd4e112b82a7a9f806e3`.
- Lockfile blob SHA at the time of verification: `9fd431bce14ca0f47d23f855fba45001feef25d5`.
- Locked SDK constraints: Dart `>=3.13.0-0 <4.0.0`; Flutter `>=3.35.6`.
- Key locked packages include Drift/drift_dev 2.31.0, cryptography 2.9.0, sqlite3 2.9.4, firebase_core 4.15.2, cloud_firestore 6.10.2, firebase_auth 6.7.1, and firebase_app_check 0.4.9.

## Verified automated evidence

### Flutter / Dart CI

- Latest completed Flutter verification inspected: workflow run **#32**, run ID `50110149251`, on commit `a64ccb5154e1fa1f6b50815bcb3e55904b38f548`.
- Result: **success** using Flutter 3.50.3 stable / Dart 3.14.3.
- Confirmed steps: dependency resolution, Drift code generation, `flutter analyze --no-fatal-infos`, and `flutter test --reporter expanded`.
- Test log ended with **All tests passed!** and 84 tests completed.
- This run tested the application source and lockfile at commit `a64ccb5`. Later commits added the OSV audit script/workflow and immutable action pins; they did not change Dart application source. A fresh run is still required to validate the newly pinned workflow definitions against the latest branch head.

### Git history secret scan

- Latest completed scan inspected: workflow run **#11**, run ID `50110149332`, on commit `a64ccb5154e1fa1f6b50815bcb3e55904b38f548`.
- The built-in Gitleaks action still scans only the latest commit by default; its result is not treated as the history result.
- The explicit second step used Gitleaks 8.24.3 with `--log-opts="--all"`, redacted output, and full checkout history.
- Result: **415 commits scanned**, approximately **1.38 MB inspected**, **no leaks found**.
- Coverage is limited to reachable refs fetched by that workflow at the scanned commit. It does not cover unreachable Git objects, external forks, clones, or copies. A fresh scan is needed after the subsequent audit-script/workflow commits.

### Lockfile refresh

- Corrected refresh workflow run #3 succeeded and committed the lockfile as `7f71dd2`.
- It restores Flutter's unrelated `analysis_options.yaml` change and commits only `pubspec.lock`; it rebases without force-pushing.

## Dependency advisory audit — implementation added, execution pending

- Added `scripts/audit_pub_dependencies.rb` and `.github/workflows/dependency-advisory-audit.yml`.
- The read-only scanner parses exact hosted versions from `pubspec.lock`, queries OSV.dev's Pub ecosystem in batches, follows pagination, retrieves full advisory records, and retains a JSON artifact.
- It introduces no project dependency, does not change the lockfile, and does not automatically upgrade or suppress packages.
- **No OSV audit result is available yet.** The workflow must be manually dispatched and its artifact reviewed. Do not treat this as a clean scan until then.
- Details: `docs/PHASE_8_PART_3_OSV_DEPENDENCY_AUDIT.md`.

## Confirmed unresolved release blockers

| Gate | Evidence / status |
|---|---|
| Firebase Rules / Emulator | No Emulator test suite has been run. Rules source has a final recursive deny rule, but runtime authorization is unverified. |
| Group financial integrity | **Critical LP-SEC-01:** client calculates group splits/balances; Firestore Rules do not independently recompute every accounting invariant. No real-value group accounting until a trusted validator exists or the feature is disabled for that use. |
| Local database protection | **High LP-SEC-03:** Drift opens `ledgerpulse.sqlite` through `NativeDatabase.createInBackground`; no SQLCipher/encryption key setup or app lock is present in this connection path. Treat local ledger contents as plaintext at application level. |
| Encrypted backup/export | Envelope code uses AES-256-GCM and Argon2id, and unit tests now ran in CI; however target-device export/import, file lifecycle, and restore behavior remain unverified. Legacy JSON exports remain sensitive plaintext. |
| Firebase operational settings | Auth policy, MFA posture, App Check registration/enforcement, revocation and Console settings need owner-side verification. |
| Android build/device | No `android/` directory exists in the tracked tree. No APK build, install, or device lifecycle test has been performed. |
| GitHub owner settings | Phase 8 branch metadata reports unprotected. Access to owner-only branch-protection/ruleset settings is not available through the connected integration; main's protection state remains unverified. |
| Privacy/data lifecycle | Retention, deletion, cache cleanup after member removal, user-facing privacy notice and incident process remain to be completed. |
| Independent penetration test | Not performed. |

## Required human / external evidence

1. Manually dispatch the three Phase 8 workflows on this branch: Flutter verification, full-history Gitleaks, and OSV dependency audit. Review all three run results and the OSV JSON artifact.
2. Owner verifies Firebase Console settings and GitHub owner-level security settings; record only non-sensitive evidence.
3. Use a disposable Firebase project on Spark and run the complete Rules Emulator matrix, then at least two disposable clients for concurrency/restore scenarios.
4. Approve a local-data protection design and target-platform setup before adding database encryption, app lock, or Android scaffolding. Do not destroy or migrate the only data copy without verified rollback.
5. Complete privacy/data lifecycle review and independent security assessment before any public release.

## Safety disposition

**Phase 8 remains in progress; LedgerPulse is not approved for public production or real-value group finance.** The successful CI and secret-scan results are real and recorded, but they do not close Firebase, device, local-data, group-accounting, privacy, or penetration-test gates. No paid service, billing change, merge to `main`, or release is authorized by this status note.
