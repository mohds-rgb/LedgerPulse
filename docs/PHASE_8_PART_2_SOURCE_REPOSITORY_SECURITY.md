# Phase 8 — Part 2: source, repository, and supply-chain verification

## Scope

This part records repository-level checks available through the connected GitHub interface. It does not claim a complete local Git-history secret scan, malware scan, or full dependency advisory audit.

## Verified evidence

- Branch: `phase-8-advanced-verification`.
- GitHub Actions run #14 completed successfully on Flutter 3.35.7 / Dart 3.9.2: dependency resolution, Drift code generation, `flutter analyze --no-fatal-infos`, and `flutter test --reporter expanded`.
- `pubspec.lock` is present and tracked on this branch. The current lockfile was refreshed with Flutter 3.50.3 and committed as `7f71dd281c3c6e21c4eafd4e112b82a7a9f806e3`; its current Git blob is `9fd431bce14ca0f47d23f855fba45001feef25d5`. It contains hosted package SHA-256 integrity hashes. Current SDK constraints are Dart `>=3.13.0-0 <4.0.0` and Flutter `>=3.35.6`. Key resolved versions are recorded in `PHASE_8_LOCKFILE_REFRESH_AND_CURRENT_GATE_STATUS.md`.
- The lockfile's SDK constraints (`dart: ">=3.9.0 <4.0.0"`, `flutter: ">=3.35.6"`) are compatible with the patched stable SDK selected below.
- `.gitignore` is tracked and excludes local Firebase configuration, signing material, common private-key/service-account patterns, local databases, backups, and encrypted financial export extensions (`*.lpbackup`, `*.lparchive`).
- No tracked path matching the reviewed sensitive filename patterns was found in the current tree. This is not a content scan or historical scan.
- No `android/` platform directory is tracked in the reviewed repository state; Android build/install verification remains unavailable until platform scaffolding is deliberately added and reviewed.
- The Phase 8 branch reports `protected: false` through the branch metadata endpoint.
- The latest branch commit inspected before this update reported GitHub signature verification as `verified: false`, reason `unsigned`.
- Repository metadata confirms a private repository with `main` as the default branch.

## SDK security advisory and approved remediation

GitHub Security Advisory `GHSA-frr6-h895-5pxp` identifies a high-severity TLS certificate validation issue affecting Dart/Flutter applications using `dart:io` on Android, Windows, and certain Linux environments. Stable Flutter versions before 3.47.8 and Dart versions before 3.13.7 are affected. The upstream advisory and Flutter changelog identify Flutter 3.47.8 / Dart 3.13.7 as the first patched stable baseline.

The project owner approved upgrading the verification workflow. The workflow now pins Flutter **3.50.3 stable**, which includes Dart **3.14.3** according to the current stable release listing, and is newer than the patched baseline. The SDK upgrade is limited to this Phase 8 CI workflow; the app has not yet been rebuilt or redistributed with the patched SDK. Existing installed binaries are not remediated by changing CI alone.

Sources:
- Dart SDK advisory: https://github.com/dart-lang/sdk/security/advisories/GHSA-frr6-h895-5pxp
- Flutter changelog: https://flutter.googlesource.com/mirrors/flutter/+/2fd8904afdf5438d7aee6065d550cec670ab0423/CHANGELOG.md
- Flutter stable release listing: https://flutterreleases.com/links

## Access and verification limitations

- The connected GitHub integration was denied access to `main` branch protection (HTTP 403). The state of main protection, required reviews, required checks, and force-push restrictions is **unverified**, not assumed disabled.
- The repository rulesets endpoint was unavailable on the current GitHub plan/permissions. No ruleset state is inferred.
- Secret Scanning and Dependabot alert endpoints are not exposed through the current connection. Their enablement and alert state remain unverified.
- The connected interface does not provide a safe, complete scan of every reachable historical Git blob. Current-tree filename review is not a substitute for a full-history secret scan.
- The refreshed lockfile is committed. A complete independent vulnerability/advisory audit of every resolved package and transitive dependency remains pending.
- GitHub Actions run #18 and the later run #20 completed successfully using Flutter 3.50.3 / Dart 3.14.3. Run #20 passed dependency resolution, Drift generation, analysis, and all 84 tests.
- Run #20's `flutter pub get` reported 10 dependency resolutions changed relative to the committed lockfile and 49 packages with newer versions incompatible with current constraints. This is not itself a vulnerability finding; it means the committed lockfile still does not represent the exact graph resolved under the upgraded SDK.
- Run #20 produced the `pubspec-lockfile-flutter-3.50.3` artifact (SHA-256 `826ee787ce806b488bf460b9a1f8779bba62b0d9a823b959f0db1b1427246477`, expires 2026-12-24). The artifact contained 116 packages and SDK constraints Dart `>=3.13.0-0 <4.0.0`, Flutter `>=3.35.6`. The lockfile refresh workflow subsequently committed the refreshed lockfile at `7f71dd2`; see `PHASE_8_LOCKFILE_REFRESH_AND_CURRENT_GATE_STATUS.md`. A fresh CI run against that new commit was not returned by the commit-associated push-run lookup, so run #20 remains evidence for its original tested commit only.
- The run's dependency-resolution log contained no Pub security-advisory warning. Pub documents that `dart pub get` surfaces known Dart package advisories during resolution; this is useful evidence but not a substitute for an independent full OSV/GitHub advisory scan.
- The resolved graph retains key financial/storage packages at Drift and drift_dev 2.31.0, cryptography 2.9.0, sqlite3 2.9.4, and Firebase packages firebase_core 4.15.2, cloud_firestore 6.10.2, firebase_auth 6.7.1, firebase_app_check 0.4.9. The firebase_core 4.15.2 / cloud_firestore 6.10.2 release notes identify security fixes for compromised certificate roots in Firestore's Windows SDK bundle; this is a useful platform-specific fix but does not replace the Flutter/Dart TLS SDK remediation.
- A CI artifact step retains the SDK-resolved lockfile for 7 days. The artifact is available from run #20.
- A dedicated `Refresh Pub dependency lockfile` workflow resolves dependencies with Flutter 3.50.3 and commits only `pubspec.lock`. After an initial push race and a second failure caused by Flutter modifying `analysis_options.yaml`, the workflow was corrected to restore that unrelated file before committing and to rebase its lockfile-only commit onto the latest branch tip. The corrected workflow completed successfully and created commit `7f71dd2`; it never force-pushes.

## Required gates

1. Verify the updated Flutter 3.50.3 / Dart 3.14.3 CI run and resolve any compatibility issues without weakening financial correctness or security checks.
2. A dedicated Gitleaks workflow is present on this branch. The first run exposed an important limitation: the action's built-in scan used `--log-opts=-1` and therefore inspected only the latest commit. A second explicit scan step was added using the pinned Gitleaks binary with `--log-opts=--all`, `fetch-depth: 0`, and redacted output. The completed full-history scan reported 406 commits scanned, approximately 1.37 MB inspected, and `no leaks found`. This covers reachable refs fetched by the workflow, not unreachable Git objects or external forks/copies. Any future finding must be handled as a potential credential exposure: revoke/rotate first, then assess history cleanup. Never paste secret values into issues, chat, or CI logs.
3. Review GitHub Settings for `main` protection, required pull requests/status checks, force-push and deletion restrictions, signed-commit expectations, Secret Scanning, and Dependabot availability on the current free plan.
4. Complete a lockfile-based dependency advisory review and document any accepted residual risk.
5. Keep this branch separate. Do not merge into `main` without explicit project-owner approval.
6. Do not enable paid plans, billing, paid CI, or paid security services.

## Part 2 disposition

**Partially completed.** Current-tree hygiene, branch metadata, lockfile refresh, CI SDK upgrade, and full reachable-history secret scanning have evidence recorded above. The successful lockfile commit is not itself a new CI verification run. GitHub owner-only settings checks and the independent package advisory audit remain open.
