# Phase 7 — Final security assessment and release gates (Part 7)

## Executive decision

**Decision: NOT APPROVED FOR PUBLIC PRODUCTION RELEASE YET.**

Phase 7 source-level hardening and documentation are substantially complete, but runtime verification has intentionally not been performed. Several material risks remain open. The repository must be treated as a development source repository until the mandatory gates in this document have evidence attached.

This assessment does not claim that LedgerPulse is vulnerability-free, penetration-tested, or production-secure.

## Risk register

Severity meanings:
- **Critical / release blocker:** do not enable the affected capability for real users or real-value use until resolved and verified.
- **High / pre-release gate:** must be resolved or explicitly risk-accepted by the project owner before public release.
- **Medium / operational gate:** complete before production operation or document a bounded rollout plan with monitoring and owner approval.

| ID | Severity | Risk / evidence | Required disposition |
|---|---|---|---|
| LP-SEC-01 | Critical | Shared-group accounting is client-trusted. Firestore Rules validate roles, structure, bounds, and proposal linkage but do not independently recompute every split total and balance delta. A modified client may attempt financially invalid aggregate writes within the permitted shape. | Do not enable real-value group accounting in a public release until a trusted validator enforces the complete accounting invariant. If a trusted server cannot be delivered within the approved Spark-only scope, disable/limit group approvals and settlements for real-value use. Do not silently introduce paid infrastructure. |
| LP-SEC-02 | Critical | No Flutter tests, static analysis, dependency resolution, Android build, Firebase Emulator Rules tests, or device tests have been executed. | Complete the advanced verification plan below; attach reproducible output and resolve all failures before release. |
| LP-SEC-03 | High | Live SQLite/Drift database remains plaintext at application level. Sign-out does not lock or erase local records; local profiles are not separated. | Before public use on shared or potentially accessible devices, implement a local app-lock and encrypted database/key lifecycle, or restrict release to a clearly documented single-user trusted-device pilot with explicit owner risk acceptance. Never claim current at-rest encryption. |
| LP-SEC-04 | High | Encrypted exports are implemented in source, but their tests have not run. Legacy JSON exports remain plaintext and import only after warning. | Verify encrypted round-trip, tamper rejection, password handling, legacy compatibility, and file lifecycle on target devices. Warn users that old exported JSON files remain sensitive. |
| LP-SEC-05 | High | Firebase Rules and multi-client concurrency behavior have not been tested in Emulator/device environments. | Run the complete authorization, membership, restore, duplicate replay, and concurrency matrix using disposable test accounts and data. |
| LP-SEC-06 | High | Firebase Auth email-enumeration protection, server password policy, MFA posture, App Check registration/enforcement, session revocation, and project access have not been verified in Console. | Owner verifies each setting in the Firebase Console under the Spark plan; record evidence. Keep App Check enforcement disabled until registration and valid traffic are confirmed, then enable only with explicit approval and rollback plan. |
| LP-SEC-07 | High | No committed `pubspec.lock`; dependency resolution and vulnerability/advisory review are incomplete. No CI workflow is present. | Resolve dependencies using the approved Flutter toolchain, commit the generated lockfile, review direct/transitive advisories, and add a free CI check only after the workflow is reviewed and approved. |
| LP-SEC-08 | High | Full reachable Git history secret scanning has not been completed. Targeted default-branch code searches are not a substitute. | Scan the full local clone/history with an approved secret scanner. Revoke/rotate any discovered credential before history cleanup. |
| LP-SEC-09 | Medium | Branch protection, required reviews, signed commits, Secret Scanning, and Dependabot state were not verifiable through the available integration. | Owner reviews repository settings. Enable only available free controls after confirming plan eligibility and avoiding paid upgrades. |
| LP-SEC-10 | Medium | No independent penetration test or external security assessment has been performed. | Arrange an independent review before handling meaningful real-world financial data or expanding access. |
| LP-SEC-11 | Medium | Removed group members may retain previously downloaded local/cache data; server-side access revocation cannot remotely erase data already copied to a device. | Keep user-facing privacy notice explicit; test that new server access is denied after removal. Define local cache cleanup and data-retention behavior separately. |
| LP-SEC-12 | Medium | No formal user-facing privacy/data lifecycle package has been verified (collection inventory, retention, deletion, export, incident contact, and third-party service disclosure). | Prepare and review a privacy notice and data lifecycle policy before public distribution. Do not claim legal compliance without jurisdiction-specific review. |

## Release profiles

### A. Internal development / owner-only testing

May proceed only with disposable or non-critical data, after the owner understands that:
- Runtime behavior is not yet verified.
- The local database is not app-level encrypted or protected by an app lock.
- Cloud group accounting is not trusted for real-value use.
- Encrypted export code is not yet runtime-tested.
- Firebase and GitHub security settings remain partly unverified.

### B. Limited pilot

Not approved until all Critical gates are closed and the High gates relevant to the pilot's enabled features are verified. If group accounting remains client-trusted, group approvals/settlements must remain disabled or explicitly excluded from real-value use. A pilot must use test data or clearly bounded low-risk data, named testers, a rollback plan, and an incident contact.

### C. Public production release

Not approved until:
1. Critical gates LP-SEC-01 and LP-SEC-02 are closed with evidence.
2. High gates LP-SEC-03 through LP-SEC-08 are closed or receive explicit, documented owner risk acceptance with a narrowly bounded mitigation plan. For a finance app, plaintext local ledger access should normally be treated as a pre-release blocker.
3. Firebase/GitHub operational controls are verified.
4. Privacy notice, data lifecycle, support, backup/restore, and incident response are ready.
5. A separate release review confirms that no paid service or billing change has slipped into scope.

## Advanced verification plan

This is the required sequence. Keep each step separate and review results before continuing.

1. **Toolchain and reproducibility**
   - Set up the approved Flutter/Dart version on the owner's Windows machine.
   - Run dependency resolution and generate `pubspec.lock`.
   - Review resolved dependency versions and advisories.
   - Run `flutter analyze` and the complete `flutter test` suite.
   - Fix failures before building.

2. **Source and repository security**
   - Clone the repository locally and scan all reachable Git history for secrets.
   - Review GitHub repository access, branch rules, signed-commit policy, and available free security alerts.
   - Revoke/rotate any real secret before attempting history cleanup.

3. **Firebase test environment**
   - Use a disposable Firebase project on the approved free plan.
   - Configure Auth, Firestore, and App Check test registration without exposing production credentials.
   - Run the Rules matrix in `PHASE_7_SECURITY_TEST_MATRIX.md`.
   - Test verified/unverified accounts, owner/admin/member/manual participants, invitations, revocation, and private-data isolation.

4. **Financial integrity and concurrency**
   - Test approval replay, duplicate event upload, concurrent approvals, concurrent proposals, restore races, offline/online transitions, and account UID changes with at least two clients.
   - Verify no duplicated balance delta, silent overwrite, or cross-account upload.
   - Do not enable real-value group finance while LP-SEC-01 remains open.

5. **Local data and backup**
   - Decide and approve the local app-lock and local profile policy.
   - Implement database encryption only with secure key storage, Android backup exclusions, crash-safe migration, integrity/count verification, and rollback.
   - Test encrypted exports, wrong passwords, tampering, legacy JSON warnings, restore, and device replacement.
   - Do not delete the only plaintext source until the encrypted copy has been reopened and verified.

6. **Device and release checks**
   - Build and install a debug APK on a disposable Android device.
   - Test app restart, device reboot, lifecycle changes, sign-out, token revocation, offline behavior, backup/restore, RTL/LTR, and accessibility.
   - Perform a final security review and, before public release, an independent penetration test.

## Zero-cost and scope constraints

- Keep the current Firebase Spark-only plan.
- Do not enable Blaze, paid Cloud Functions, paid hosting, paid CI, or external paid APIs.
- Do not add server-side infrastructure or a new paid dependency without a separate explicit approval.
- If a critical security invariant cannot be implemented within the free architecture, disable the affected capability for real-value use rather than weakening the security requirement.
- Do not merge this branch into `main` without explicit approval.

## Phase 7 completion status

- [x] Part 1 — security baseline and sync error privacy hardening.
- [x] Part 2 — password-encrypted portable export source implementation and migration plan.
- [x] Part 3 — authentication error privacy and Firebase initialization hardening.
- [x] Part 4 — repository and supply-chain source review.
- [x] Part 5 — group validation hardening and security test matrix.
- [x] Part 6 — session lifecycle and local-data privacy review.
- [x] Part 7 — consolidated risk register, release decision, and advanced verification gates.
- [ ] Runtime verification, Firebase Emulator tests, device tests, dependency audit, full-history secret scan, and penetration test — **not completed; intentionally deferred**.

## Final assessment

Phase 7 source-level work and security documentation are complete for this planned stage. The project is **not yet security-verified and not approved for public production release**. Completion of this phase means that the current source has been reviewed and the remaining risks and gates have been documented; it does not mean those risks have been eliminated.

The next project milestone is the separately planned advanced verification stage. No further release claim should be made until that stage produces reviewable test and configuration evidence.
