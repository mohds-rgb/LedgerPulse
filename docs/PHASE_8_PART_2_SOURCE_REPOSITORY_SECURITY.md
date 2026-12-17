# Phase 8 — Part 2: source, repository, and supply-chain verification

## Scope

This part records repository-level evidence available through GitHub Actions and the connected repository interface. It is not a penetration test and does not prove the application vulnerability-free.

## Verified repository and toolchain evidence

- Repository: private `mohds-rgb/LedgerPulse`; default branch is `main`.
- Work remains isolated to `phase-8-advanced-verification`; no merge or release was performed.
- `pubspec.lock` is tracked and refreshed with Flutter 3.50.3 in commit `7f71dd281c3c6e21c4eafd4e112b82a7a9f806e3`. Its locked SDK constraints are Dart `>=3.13.0-0 <4.0.0` and Flutter `>=3.35.6`.
- GitHub Actions verification run #32 (ID `50110149251`) succeeded on commit `a64ccb5154e1fa1f6b50815bcb3e55904b38f548`, using Flutter 3.50.3 / Dart 3.14.3. Dependency resolution, Drift generation, `flutter analyze --no-fatal-infos`, and the test suite completed successfully; the log reports **84 tests passed**.
- Later branch commits add a read-only OSV audit utility/workflow and immutable action pins; no Dart application source was changed after run #32. A new run is still needed to verify the latest pinned workflow definitions.
- Current tree review found no tracked `android/` directory. APK/device verification is therefore not available yet.
- `.gitignore` excludes local Firebase configuration, signing material, common private-key/service-account patterns, local databases, backups, and encrypted export extensions.
- The Phase 8 branch metadata reports `protected: false`. This is specific to the Phase 8 branch; main's protection state is not inferred.

## SDK security advisory and remediation

GitHub Security Advisory `GHSA-frr6-h895-5pxp` identifies a high-severity TLS certificate validation issue affecting Dart/Flutter applications using `dart:io` on Android, Windows, and certain Linux environments. The project approved upgrading the verification workflow to Flutter **3.50.3 stable / Dart 3.14.3**, newer than the patched baseline identified by the advisory.

This only establishes the SDK used by CI. The app has not yet been rebuilt and redistributed with that SDK, and existing installed binaries are not remediated by a CI change alone.

Sources:
- https://github.com/dart-lang/sdk/security/advisories/GHSA-frr6-h895-5pxp
- https://flutter.googlesource.com/mirrors/flutter/+/2fd8904afdf5438d7aee6065d550cec670ab0423/CHANGELOG.md
- https://flutterreleases.com/links

## Full reachable-history secret scan

- Gitleaks workflow run #11 (ID `50110149332`) succeeded on commit `a64ccb5154e1fa1f6b50815bcb3e55904b38f548`.
- The action's built-in command uses `--log-opts=-1` and scans only the latest commit. That step is not used as evidence of a history scan.
- The explicit second command used pinned Gitleaks 8.24.3, `fetch-depth: 0`, `--log-opts="--all"`, and redacted output.
- Result: **415 commits scanned**, approximately **1.38 MB inspected**, **no leaks found**.
- Scope is reachable refs fetched at that commit; unreachable Git objects, external forks, clones, and copies are not covered.
- Later commits added the OSV audit script and workflow after this scan. A fresh full-history scan is required to cover the latest branch head.

## Dependency advisory review

- Pub's documented security-advisory mechanism surfaces known Dart package advisories during dependency resolution. The latest successful CI run did not report a Pub advisory warning, but that is not an independent complete audit.
- Added a separate OSV.dev scanner at `scripts/audit_pub_dependencies.rb` and workflow `.github/workflows/dependency-advisory-audit.yml`. It queries exact hosted package versions from `pubspec.lock`, follows OSV pagination, retrieves full advisory records, and preserves a JSON artifact.
- **The OSV workflow has not yet been run.** No clean dependency audit is claimed. See `PHASE_8_PART_3_OSV_DEPENDENCY_AUDIT.md`.
- Do not bulk-upgrade packages or suppress advisories without reviewing affected ranges, platform applicability, code reachability, and compatibility.

## GitHub access limitations

- The connected integration cannot read owner-only branch-protection settings for main (HTTP 403). Main protection, required reviews/checks, and force-push restrictions remain unverified.
- Rulesets and Dependabot alert endpoints are not exposed through the current connection; their state is unverified.
- Repository metadata and current tree inspection are not substitutes for owner-level security configuration review.

## Workflow supply-chain hardening

- Phase 8 Flutter verification, lockfile refresh, and OSV audit workflows now pin their GitHub Actions dependencies to immutable commit SHAs.
- The Gitleaks workflow already pinned checkout and Gitleaks action SHAs.
- The immutable-pin updates have not yet been exercised by a fresh workflow run.

## Part 2 disposition

**Partially completed.** Lockfile refresh, current-source CI (84 tests), and full reachable-history secret scanning (415 commits) have confirmed evidence. OSV execution, a fresh scan over the latest audit-script commits, owner-only GitHub settings, Firebase/device runtime verification, and independent penetration testing remain open.
