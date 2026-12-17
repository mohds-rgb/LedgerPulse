# Phase 8 — Part 2: source, repository, and supply-chain verification

## Scope

This part records repository-level evidence available through GitHub Actions and the connected repository interface. It is not a penetration test and does not prove the application vulnerability-free.

## Verified repository and toolchain evidence

- Repository: private `mohds-rgb/LedgerPulse`; default branch is `main`.
- Work remains isolated to `phase-8-advanced-verification`; no merge or release was performed.
- `pubspec.lock` is tracked and refreshed with Flutter 3.50.3 in commit `7f71dd281c3c6e21c4eafd4e112b82a7a9f806e3`. Locked SDK constraints: Dart `>=3.13.0-0 <4.0.0`; Flutter `>=3.35.6`.
- Lockfile refresh workflow run #4 succeeded and confirmed the lockfile was already current; no additional lockfile commit was created.
- Flutter verification run #32 (ID `50110149251`) succeeded on Flutter 3.50.3 / Dart 3.14.3. Dependency resolution, Drift generation, `flutter analyze --no-fatal-infos`, and all **84 tests** passed on commit `a64ccb5`.
Latest-head Flutter verification run #48 (ID `50117844895`) completed successfully on commit `5421b859a83b0e4916097aca96c10173b1215dc8` using Flutter 3.50.3 stable / Dart 3.14.3. Drift generation and analysis completed; analysis reported **160 info-level findings, 0 warnings, 0 errors** under `--no-fatal-infos`; **84/84 tests passed**. Subsequent commits only updated documentation.
- Run #44 completed dependency resolution, artifact upload, Drift generation, and analysis, but its test step was cancelled by a later push.
- Dart application source and lockfile have not changed since run #32. The verification workflow now ignores documentation-only pushes to avoid cancelling code checks when security reports are updated.
- No tracked `android/` directory exists. APK/device verification is unavailable until platform scaffolding is deliberately reviewed and approved.
- `.gitignore` excludes local Firebase configuration, signing material, common private-key/service-account patterns, local databases, backups, and encrypted export extensions.
GitHub branch metadata reports `protected: false` for both `main` and `phase-8-advanced-verification`; classic branch protection is not active on either.

## SDK security advisory and remediation

GitHub Security Advisory `GHSA-frr6-h895-5pxp` identifies a high-severity TLS certificate validation issue affecting Dart/Flutter applications using `dart:io` on Android, Windows, and certain Linux environments. The project approved upgrading the verification workflow to Flutter **3.50.3 stable / Dart 3.14.3**, newer than the patched baseline identified by the advisory.

This establishes the SDK used by CI. The app has not yet been rebuilt and redistributed with that SDK; existing installed binaries are not remediated by a CI change alone.

Sources:
- https://github.com/dart-lang/sdk/security/advisories/GHSA-frr6-h895-5pxp
- https://flutter.googlesource.com/mirrors/flutter/+/2fd8904afdf5438d7aee6065d550cec670ab0423/CHANGELOG.md
- https://flutterreleases.com/links

## Full reachable-history secret scan

Latest completed Gitleaks run #28 (ID `50117923950`) succeeded on commit `55474e6b2f89ceb4a2d638114d13b1c0fdb0d431`.
- The built-in action's default scan covers only the latest commit; it is not used as the history result.
- The explicit scan uses pinned Gitleaks 8.24.3, `fetch-depth: 0`, `--log-opts="--all"`, and redacted output.
- Result: **431 commits scanned**, approximately **1.42 MB inspected**, **no leaks found**.
- Scope is reachable refs fetched at that commit; unreachable Git objects, external forks, clones, and copies are not covered.

## Independent dependency advisory review

- Added `scripts/audit_pub_dependencies.rb` and `.github/workflows/dependency-advisory-audit.yml`. The scanner reads exact hosted package versions from `pubspec.lock`, queries OSV.dev's Pub ecosystem, follows pagination, retrieves full advisory records, and stores a JSON artifact.
- Latest OSV run #4 (ID `50117199859`) succeeded on commit `c8a7f2324a2c2ee954b31785eb69816d4dea2585`.
- **111 hosted package versions scanned; no known OSV advisories matched.** Five SDK dependencies were listed separately and skipped because they are not hosted Pub packages.
- Artifact ID `17144299586`, SHA-256 `3573410ca3d589a2b2582f4275e4264f8002d8af4d25f5530faf5c30f986ce8f`; it includes the complete package inventory and an empty findings array.
- OSV coverage is not proof that no vulnerability exists. Review any future advisory individually; do not bulk-upgrade or suppress findings without compatibility and reachability review.

## GitHub access limitations

- Branch metadata reports `protected: false` for both `main` and `phase-8-advanced-verification`, so classic branch protection is not active. The protection-detail endpoint returns HTTP 403; the rulesets endpoint returns HTTP 403 stating GitHub Pro or a public repository is required. Ruleset state cannot be verified. Do not make the private repository public or upgrade the plan without explicit approval.
- The latest commit metadata reports an unsigned commit; signed-commit enforcement is not configured or verified.
- Repository metadata and tree inspection do not substitute for owner-level security configuration review.

## Workflow supply-chain hardening

- Phase 8 Flutter verification, lockfile refresh, and OSV audit workflows pin GitHub Actions dependencies to immutable commit SHAs.
- Gitleaks workflow already pins checkout and Gitleaks action SHAs.
- The latest OSV workflow run confirms its immutable checkout and artifact-upload references executed successfully.

## Part 2 disposition

**Partially completed.** Lockfile refresh, latest-head CI (84 tests on run #48; 160 informational analyzer findings), full reachable-history secret scanning (431 commits), and the independent OSV audit (111 hosted packages, no matches) have evidence. Latest-head Flutter verification, owner-only GitHub settings, Firebase/device runtime verification, and independent penetration testing remain open.
