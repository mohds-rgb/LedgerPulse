# LedgerPulse Phase 8 — final handoff and execution prerequisites

Date: 2026-12-17  
Branch: `phase-8-advanced-verification`  
Disposition: **OPEN / RELEASE NO-GO**

This handoff separates repository work that has been completed from work that cannot be truthfully completed through source edits alone. The owner authorized the assistant to complete all feasible work in one pass. That authorization does not make missing hardware, runtime evidence, Firebase owner access, legal approval, or independent review available.

## Completed in this continuation

- Recorded the owner-approved Android-only first-release scope.
- Updated the local encryption/app-lock design.
- Added an Android encryption compatibility spike with explicit acceptance criteria.
- Updated the final technical closeout and recorded the current phase disposition.
- Re-inspected the current database connection, locked dependencies, Firestore rules, and verification workflow.

## Why implementation was not fabricated

The repository currently has no tracked `android/` project. The locked graph remains Drift 2.31.0 and sqlite3 2.9.4, with no `sqlite3mc` integration. The database connection still opens ordinary SQLite without a key or cipher capability check. Creating an Android Gradle project, upgrading native dependencies, and changing database initialization without being able to build and run on the actual target would create unverified release-critical changes.

Likewise, Firestore Rules cannot serve as a trusted arithmetic engine for complete group balance recomputation. Client tests do not prove correctness against a modified client or a privileged group manager. The project policy is free-only; no paid Cloud Functions/hosting assumption has been made.

## Ordered remaining work and closure evidence

### A. Android encrypted local database — LP-SEC-03

1. Owner provides a Windows Android toolchain with Flutter stable, Android SDK, JDK/Gradle compatibility, and at least one physical Android test device.
2. Add/restore the Android scaffold with application ID `com.ledgerpulse.app`; record supported Android API levels and ABIs.
3. Run a dedicated dependency compatibility branch for Drift 2.32.0+ / sqlite3 3.x / SQLite3MultipleCiphers and the documented build-hook integration.
4. Confirm license/maintenance and native ABI packaging; prove the packaged engine exposes the cipher at runtime.
5. Implement Android Keystore-protected key lifecycle and fail-closed startup. No plaintext fallback.
6. Implement staged copy-to-new-file migration, preflight backup, full row/ID/outbox/cursor comparison, integrity verification, atomic cutover and rollback.
7. Exercise key invalidation, app-data restore, reinstall, wrong/missing key, disk-full, process death, background/resume, reboot, and failed cutover on physical devices.
8. Retain the old plaintext database until a later successful launch and a second verified backup. Delete only under an explicitly approved and tested retention policy.

**Current status:** not implemented; not safe to migrate.

### B. Trusted group accounting — LP-SEC-01

1. Keep group balances/settlements informational and explicitly prevent real-money claims until a trusted validator exists.
2. If authoritative group accounting is required, design a trusted server-side validator that recomputes balances from immutable approved events and prove its actual hosting/billing model meets the free-only requirement.
3. Do not deploy a paid backend, weaken authorization, or silently remove group features to claim closure.
4. Add adversarial emulator/integration tests for manipulated totals, omitted members, rounding, replay, concurrent approvals, stale proposals, duplicate settlements, and role escalation.

**Current status:** client calculator validation exists; Firestore Rules do not independently recompute complete balance arithmetic. Real-value accounting is not approved.

### C. Backup and restore — LP-SEC-04

- Test encrypted export/import on Android devices.
- Test corrupt/truncated files, wrong passphrase, unsupported versions, interrupted restore, reinstall, and secure-key loss.
- Ensure pre-restore recovery, atomic replacement, and post-restore identity/count/cursor verification.
- Add explicit warning and affirmative consent for any legacy plaintext JSON export.

**Current status:** envelope implementation/unit tests exist; full device lifecycle remains unverified.

### D. Sync/concurrency — LP-SEC-05

- Run two disposable independent clients against the emulator.
- Test simultaneous edits, approvals, invitations, removals, cursor advancement, replay, and restore during new writes.
- Verify no lost events, duplicate application, stale overwrite, or cursor skipping.
- Preserve emulator tests as required CI gates.

**Current status:** existing rules emulator suite passed 25 tests in its recorded run; the additional race matrix is outstanding.

### E. Firebase owner configuration — LP-SEC-06

Owner must verify Auth providers, email verification, MFA policy where supported, enumeration protections, session/revocation behavior, App Check registration and enforcement for each production service. Record pass/fail only. Never paste secrets, recovery codes, private keys, or user data into chat.

**Current status:** Console settings not verified.

### F. Dependency advisories — LP-SEC-07

Review the seven moderate transitive advisories in test-only npm dependencies. Apply only compatible targeted updates, rerun the full Firestore emulator suite and audit, and document any residual advisory. No broad overrides.

**Current status:** outstanding; no lockfile update claimed without a reproducible install/test run.

### G. GitHub and secret-scanning controls — LP-SEC-08/09

- Keep the repository private.
- Enable available free account MFA and least-privilege collaborator settings.
- Use signed commits where supported.
- Record which branch controls are actually available on the current plan; do not upgrade or make the repository public without a separate decision.
- Existing Gitleaks evidence covers reachable commits only, not forks, clones, or unreachable objects.

**Current status:** Gitleaks historical run passed for its stated scope; branch protection is not enabled/verified.

### H. Account deletion and privacy — LP-SEC-11/12

- Implement end-to-end account deletion including cloud ownership, group consequences, pending sync, local cache, backups/export, and re-authentication.
- Owner approves retention periods, purposes, processors, data residency, contact channel, and incident response.
- Obtain appropriate legal review before publishing a privacy notice or claiming compliance.

**Current status:** deletion lifecycle not proven; privacy draft is internal and not legally approved.

### I. Independent assessment — LP-SEC-13

Obtain an independent security review before production handling of sensitive financial data. Include rules, client tampering, sync/restore races, cryptographic key lifecycle, backups, deletion, and mobile runtime protections.

**Current status:** not performed.

## Final phase gate

Phase 8 can be closed only after the implementation and evidence above are completed, or an explicit product scope restriction is implemented and tested so the unsafe capability is not available in the release. Documentation does not close implementation gates.

Until then:
- Internal development and synthetic testing only.
- No public release.
- No real-value group accounting or settlement claims.
- No claim that local SQLite data is encrypted at rest.
- No production Firebase or billing changes.
- No merge to `main` without a separate release decision.


## Updated owner instruction — implementation first, verification later

On 2026-12-17, the owner directed the project to continue through the remaining approved implementation scope before preparing the Android environment or executing the deferred verification campaign.

Accordingly, this handoff is **not** an instruction to stop implementation and set up Android immediately. The execution order is now:

1. Continue safe implementation work on the approved branch and within the approved free-only cost policy.
2. Keep Android-specific encryption/native integration as a tracked implementation dependency; do not claim it is delivered while the Android scaffold and compatible native cipher integration are absent.
3. Continue resolving product/security items that have sufficiently defined behavior and can be implemented without destructive changes or unapproved financial-policy decisions.
4. Keep unresolved owner/legal/product decisions explicitly open. The blanket implementation authorization does not define retention periods, group-accounting trust semantics, recovery behavior, or permission to use paid backend services.
5. Defer test execution, CI dispatch, Android SDK/emulator/device setup, APK builds, and release validation until the consolidated decisive verification milestone after implementation.
6. At that milestone, provide the owner with concise Windows setup steps and execute the verification plan in one coordinated pass.

Existing historical test evidence remains historical and commit-specific. No deferred test or Android build may be described as passed until it is actually executed and its output is recorded. Release remains NO-GO until critical security gates are closed.
