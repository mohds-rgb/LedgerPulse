# Phase 8 — Part 3: independent Pub dependency advisory audit

## Objective

Provide a reproducible, read-only check of every hosted package/version in the committed `pubspec.lock` against the OSV.dev vulnerability database. This supplements (and does not replace) the Dart Pub client's advisory warnings during dependency resolution.

## Implementation added to the isolated Phase 8 branch

- Script: `scripts/audit_pub_dependencies.rb`.
- Workflow: `.github/workflows/dependency-advisory-audit.yml`.
- Uses Ruby standard-library YAML/JSON/HTTPS only; it adds no project dependency and does not modify `pubspec.yaml` or `pubspec.lock`.
- Reads exact locked versions and queries OSV ecosystem `Pub` in batches of up to 100 hosted packages.
- Preserves response ordering, follows OSV batch pagination tokens, retrieves full advisory records for each matched ID, and writes `osv-pub-dependency-audit.json`.
- The workflow retains the JSON report as a 14-day artifact, including when the audit finds an advisory.
- Any matched advisory causes a non-zero job result. Findings must be reviewed individually; no package is automatically upgraded or suppressed.
- SDK/path/git dependencies are not hosted Pub packages and are counted separately as skipped. The Flutter/Dart SDK itself is reviewed separately through its own security advisories.
- GitHub Actions references in the Phase 8 verification, lockfile refresh, and OSV audit workflows are pinned to immutable commit SHAs. The Gitleaks workflow was already pinned.

## Execution status

**Not yet executed.** The GitHub integration can create/update repository files but does not expose the workflow-dispatch operation. The workflow therefore needs one manual `workflow_dispatch` run from GitHub Actions on `phase-8-advanced-verification`.

Do not describe the dependency audit as clean until that run completes successfully and its artifact has been reviewed. A failed audit may indicate a real advisory, an API/network problem, or a parser/runtime issue; inspect the logs and report before deciding.

## Interpretation and limitations

- OSV results reflect the database's current coverage and update time; absence of a match is not proof that a package is vulnerability-free.
- A matched advisory must be checked for affected version range, platform, reachable code path, and available fixed version.
- No blanket dependency upgrades are authorized. Review compatibility and financial-data correctness before changing versions.
- The audit is read-only and sends package names and exact public package versions to OSV.dev; it does not send LedgerPulse financial data, credentials, or source files.

## Disposition

Implementation committed; execution evidence pending. This part remains open until the workflow completes and its generated JSON artifact is reviewed.
