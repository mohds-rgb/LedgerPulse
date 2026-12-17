# Phase 8 — Part 2: source, repository, and supply-chain verification

## Scope

This part records repository-level evidence available through GitHub Actions and the connected repository interface. It is not a penetration test and does not prove the application vulnerability-free.

## Verified repository and toolchain evidence

- Repository: private `mohds-rgb/LedgerPulse`; default branch is `main`.
- Work remains isolated to `phase-8-advanced-verification`; no merge or release was performed.
- `pubspec.lock` is tracked and refreshed with Flutter 3.50.3 in commit `7f71dd281c3c6e21c4eafd4e112b82a7a9f806e3`. Locked SDK constraints: Dart `>=3.13.0-0 <4.0.0`; Flutter `>=3.35.6`.
- Lockfile refresh workflow run #4 succeeded and confirmed the lockfile was already current; no additional lockfile commit was created.
- Latest completed Flutter verification run #52 (ID `50120766584`) succeeded on Flutter 3.50.3 / Dart 3.14.3. Dependency resolution, Drift generation, `flutter analyze --no-fatal-infos`, and all **84 tests** passed on commit `4b95211`. Analysis emitted **160 info-level findings, 0 warnings, and 0 errors**; these remain cleanup debt. Analysis emitted **160 info-level findings, 0 warnings, and 0 errors**; these are non-fatal under the configured command and remain cleanup debt. The current branch differs from that tested commit only by documentation updates; docs-only pushes are excluded from the CI trigger.
- No tracked `android/` directory exists. APK/device verification is unavailable until platform scaffolding is deliberately reviewed and approved.
- `.gitignore` excludes local Firebase configuration, signing material, common private-key/service-account patterns, local databases, backups, and encrypted export extensions.
- GitHub branch metadata returns `protected: false` for both `main` and `phase-8-advanced-verification`; classic branch protection is not active on either.

## Non-failing Drift warning

The successful CI test log emitted Drift's multiple-`AppDatabase` warning. The app's Riverpod `databaseProvider` creates and disposes one database instance per provider container. Direct test constructors use `NativeDatabase.memory()`; one restore test opens a second in-memory database to validate restoration. The inspected call sites do not prove that the same executor instance is shared. Do not suppress the warning; verify executor identity/lifecycle in the test harness and keep production database ownership centralized.

## SDK security advisory and remediation

GitHub Security Advisory `GHSA-frr6-h895-5pxp` identifies a high-severity TLS certificate validation issue affecting Dart/Flutter applications using `dart:io` on Android, Windows, and certain Linux environments. The project approved upgrading the verification workflow to Flutter **3.50.3 stable / Dart 3.14.3**, newer than the patched baseline identified by the advisory.

This establishes the SDK used by CI. The app has not yet been rebuilt and redistributed with that SDK; existing installed binaries are not remediated by a CI change alone.

Sources:
- https://github.com/dart-lang/sdk/security/advisories/GHSA-frr6-h895-5pxp
- https://flutter.googlesource.com/mirrors/flutter/+/2fd8904afdf5438d7aee6065d550cec670ab0423/CHANGELOG.md
- https://flutterreleases.com/links

## Full reachable-history secret scan

- Latest completed Gitleaks run #48 (ID `50121670799`) succeeded on documentation commit `1a4a43892f74ccfd6066db40c2104116a9149909`.
- The built-in action's default scan covers only the latest commit; it is not used as the history result.
- The explicit scan uses pinned Gitleaks 8.24.3, `fetch-depth: 0`, `--log-opts="--all"`, and redacted output.
- Result: **452 commits scanned**, **no leaks found**.
- Scope is reachable refs fetched at that commit; unreachable Git objects, external forks, clones, and copies are not covered.

## Independent dependency advisory review

- Added `scripts/audit_pub_dependencies.rb` and `.github/workflows/dependency-advisory-audit.yml`. The scanner reads exact hosted package versions from `pubspec.lock`, queries OSV.dev's Pub ecosystem, follows pagination, retrieves full advisory records, and stores a JSON artifact.
- Latest OSV run #4 (ID `50117199859`) succeeded on commit `c8a7f2324a2c2ee954b31785eb69816d4dea2585`.
- **111 hosted package versions scanned; no known OSV advisories matched.** Five SDK dependencies were listed separately and skipped because they are not hosted Pub packages.
- Artifact ID `17144299586`, SHA-256 `3573410ca3d589a2b2582f4275e4264f8002d8af4d25f5530faf5c30f986ce8f`; it includes the complete package inventory and an empty findings array.
- OSV coverage is not proof that no vulnerability exists. Review any future advisory individually; do not bulk-upgrade or suppress findings without compatibility and reachability review.

## GitHub access limitations

- The protection-detail endpoint returns HTTP 403, and the rulesets endpoint returns HTTP 403 stating GitHub Pro or a public repository is required. Ruleset state and any ruleset-based required checks remain unverified. Do not make the private repository public or upgrade the plan without explicit approval.
- Repository metadata and tree inspection do not substitute for owner-level security configuration review.

## Workflow supply-chain hardening

- Phase 8 Flutter verification, lockfile refresh, and OSV audit workflows pin GitHub Actions dependencies to immutable commit SHAs.
- Gitleaks workflow already pins checkout and Gitleaks action SHAs.
- The Flutter verification workflow ignores documentation-only pushes, avoiding unnecessary test cancellations when reports are updated.

## Part 2 disposition

**Partially completed.** Lockfile refresh, Flutter CI (84 tests), initial Firestore Rules Emulator suite (25 tests), full reachable-history secret scanning (452 commits), and the independent OSV audit (111 hosted Pub packages, no matches) have evidence. The emulator's test-only Node dependencies still report seven moderate advisories; full group accounting integrity, two-client concurrency, Firebase Console settings, local-data protection, device validation, owner-level GitHub rulesets, and independent penetration testing remain open.
