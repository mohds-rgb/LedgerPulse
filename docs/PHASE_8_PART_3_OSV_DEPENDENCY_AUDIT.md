# Phase 8 — Part 3: independent Pub dependency advisory audit

## Objective

Run a reproducible, read-only check of every hosted package/version in the committed `pubspec.lock` against OSV.dev. This supplements, but does not replace, Dart Pub's advisory warnings during dependency resolution.

## Implementation

- Script: `scripts/audit_pub_dependencies.rb`.
- Workflow: `.github/workflows/dependency-advisory-audit.yml`.
- Uses Ruby standard-library YAML/JSON/HTTPS only; it adds no project dependency and does not modify `pubspec.yaml` or `pubspec.lock`.
- Reads exact locked versions and queries OSV ecosystem `Pub` in batches of up to 100 hosted packages.
- Preserves response ordering, follows OSV batch pagination, retrieves full advisory records, and writes `osv-pub-dependency-audit.json`.
- The report records every hosted package name, exact version and dependency classification, as well as each non-hosted SDK package skipped.
- The workflow retains the JSON report as a 14-day artifact, including when the audit finds an advisory.
- Any matched advisory causes a non-zero job result. No package is automatically upgraded or suppressed.

## Execution evidence

**Execution status: completed**

- Workflow run #4, ID `50117199859`, completed successfully on `phase-8-advanced-verification`, commit `c8a7f2324a2c2ee954b31785eb69816d4dea2585`.
- **111 hosted Pub package versions scanned.**
- **5 SDK-sourced packages** (`flutter`, `flutter_localizations`, `flutter_test`, `flutter_web_plugins`, `sky_engine`) were listed separately and not queried as hosted packages.
- **No known OSV advisories matched** the locked hosted package versions.
- The downloaded JSON artifact was inspected: it contains 111 package inventory entries, 5 skipped SDK entries, and an empty `findings` array.
- Artifact: `osv-pub-dependency-audit`, ID `17144299586`, SHA-256 `3573410ca3d589a2b2582f4275e4264f8002d8af4d25f5530faf5c30f986ce8f`, expires 2026-12-31.

## Interpretation and limitations

- OSV results reflect current database coverage and update time; no match is not proof that a package is vulnerability-free.
- SDK dependencies are outside the hosted Pub package scan and require separate SDK advisory review.
- Any future match must be checked for affected version range, platform, reachable code path, and fixed version.
- No blanket dependency upgrades are authorized. Compatibility and financial-data correctness must be reviewed before changing versions.
- The audit sends public package names and exact versions to OSV.dev; it does not send LedgerPulse financial data, credentials, or source files.

## Disposition

**Part 3 completed for the current lockfile.** Re-run the audit whenever `pubspec.lock` changes and review the generated artifact before accepting dependency changes.
