# Phase 8 — Lockfile refresh and current gate status

## Scope and evidence

This note records the successful dependency lockfile refresh on the isolated Phase 8 branch. It does not declare Phase 8 complete or approve a release.

- Repository: `mohds-rgb/LedgerPulse` (private).
- Branch: `phase-8-advanced-verification`.
- Lockfile refresh workflow: `.github/workflows/refresh-lockfile.yml`.
- Corrected workflow commit: `83f6b3fa3e1dee5a507857c9b173e268084b23f0`.
- Successful lockfile commit: `7f71dd281c3c6e21c4eafd4e112b82a7a9f806e3`.
- Commit message: `chore: refresh dependency lockfile with Flutter 3.50.3`.
- The commit is the current branch head at the time this note was prepared.
- `pubspec.lock` is tracked on the branch. GitHub returned blob SHA `9fd431bce14ca0f47d23f855fba45001feef25d5`.
- Resolved SDK constraints in the committed lockfile: Dart `>=3.13.0-0 <4.0.0`; Flutter `>=3.35.6`.
- The lockfile contains hosted package SHA-256 integrity hashes and SDK-sourced Flutter packages. Key versions include Drift/drift_dev 2.31.0, cryptography 2.9.0, sqlite3 2.9.4, firebase_core 4.15.2, cloud_firestore 6.10.2, firebase_auth 6.7.1, and firebase_app_check 0.4.9.

## Verification status

- Earlier Phase 8 verification run #20 passed dependency resolution, Drift code generation, `flutter analyze --no-fatal-infos`, and all 84 tests on Flutter 3.50.3 / Dart 3.14.3.
- Earlier full reachable-history Gitleaks scan completed: 406 commits scanned, approximately 1.37 MB inspected, no leaks found. It covers reachable refs fetched by that workflow, not unreachable Git objects, external forks, or copies.
- No new verification run was returned for the lockfile commit by the commit-associated push-run lookup. GitHub Actions does not necessarily start a workflow from a push made with the repository's `GITHUB_TOKEN`. Therefore the current committed lockfile has not been represented as freshly re-tested by that commit.
- The previous successful run #20 remains evidence for the source state it tested; it must not be described as a new run for commit `7f71dd2`.
- Pub's documented advisory mechanism surfaces known Dart package advisories during dependency resolution. The absence of a warning in the previously inspected run is useful preliminary evidence only; it is not an independent, complete OSV/GitHub Advisory Database audit of all resolved packages.
- Package-by-package advisory review remains open. Do not infer that a package is vulnerability-free merely because no warning was observed.
- No Android platform directory is tracked in the repository state previously reviewed. Do not add Android scaffolding or claim APK/device verification without a separately reviewed platform setup.
- Firebase Emulator Rules tests, multi-client runtime/concurrency tests, Firebase Console security-setting verification, local database encryption/app-lock validation, encrypted export runtime tests, and device tests remain open unless separately supported by new evidence.

## Mandatory remaining gates

1. Obtain a fresh run of `.github/workflows/phase-8-verification.yml` against the current branch head and verify dependency resolution, Drift generation, analysis, and all tests. Do not weaken checks to obtain a green result.
2. Complete an independent advisory review for every resolved direct and transitive package; record package/version, advisory identifiers, affected ranges, reachability, disposition, and sources. Do not bulk-upgrade packages without compatibility review.
3. Review the Firestore Rules test matrix and run it against a disposable Firebase project/Emulator on the approved free plan. No production project credentials or real financial data in tests.
4. Verify the financial integrity and concurrency matrix with at least two disposable clients. LP-SEC-01 remains a critical restriction: client-trusted group accounting must not be used for real-value group finance until a trusted validator exists, or the feature is disabled for that use.
5. Resolve or explicitly gate local plaintext database exposure (LP-SEC-03), encrypted export/restore verification (LP-SEC-04), Firebase operational controls (LP-SEC-06), repository owner-only settings (LP-SEC-09), data removal/cache lifecycle (LP-SEC-11), and privacy/data lifecycle documentation (LP-SEC-12).
6. Perform reviewed Android platform setup, APK build/install, and device lifecycle tests only after the missing platform decision is explicitly approved.
7. Keep this branch isolated. Do not merge to `main`, publish, enable billing/paid services, or declare production readiness without explicit approval and evidence.

## Disposition

**Phase 8 remains in progress.** The lockfile refresh is successfully committed. The previous CI and full-history secret scan results are recorded as historical evidence, not silently promoted to new results for the current head. Runtime Firebase/device checks, the independent dependency advisory audit, and the remaining critical/high security gates are not complete.