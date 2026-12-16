# Phase 7 — Security baseline and initial source review

## Scope and branch isolation

- This review is performed on `phase-7-security-verification`, created from the completed Phase 6 branch tip `b8a15393fd02a10a4235b7998b37ed538062a157`.
- No changes are made to `main`, and no phase branch is merged.
- This is a source-level baseline review, not a penetration test, independent audit, or production-security certification.
- The agreed zero-cost policy remains in force: Firebase Spark only; no billing upgrade, paid backend, paid API, Cloud Functions, or card requirement is introduced.

## Security boundaries observed

- `firestore.rules` requires authenticated, verified users for private sync events and shared-group operations; sync events are create-only/immutable; a final recursive rule denies all other document reads and writes.
- Group membership documents are used as the authorization source. Group reads are membership-scoped; manager-only operations are guarded by Firestore Rules, not merely by UI checks. Manual participants are restricted from account-management roles.
- Private personal-ledger data remains under each user's private namespace; shared-group records are a separate data boundary.
- Sync uploads use event IDs, ownership metadata, immutable event creation, bounded payloads, and transaction-based create-if-absent handling. The local queue serializes operations within one app process only; it is not a distributed lock.
- Money calculations use integer minor units and bounded values. Group proposal approval and balance writes use a Firestore transaction in the client, with structural/role checks in Rules.
- `.gitignore` excludes common Firebase configuration, signing material, environment files, private key formats, local databases, and backup files. This is a preventive control only; it does not prove that repository history contains no secrets.

## Initial source finding and remediation

### Sync exception details could be persisted and surfaced

The sync failure path previously passed the raw exception to `markSyncEventFailed`, which stored `error.toString()` in the local outbox. The sync report fallback could also return raw exception text. Provider exceptions may contain implementation, request, path, or account metadata and should not be persisted or shown as UI copy.

Remediation in this branch:

- `cloud_sync_service.dart` now classifies known Firebase errors and uses a generic privacy-safe fallback for unknown exceptions.
- The sync failure path passes only the sanitized message to local persistence and the sync report.
- `app_database.dart` now requires a `String safeMessage` rather than an arbitrary exception object, limiting the stored message length and preventing accidental `toString()` persistence through this API.

This change was source-reviewed only; it has not yet been compiled or tested.

## Known risks and release gates

| Priority | Risk | Current understanding | Required gate |
|---|---|---|---|
| Critical for real-value group use | Client-trusted group accounting | Firestore Rules validate roles, document shape, proposal linkage, bounded values, and immutability, but do not independently recompute every split total and balance delta. A compromised manager client may still attempt financially invalid aggregate writes within the rules' allowed shape. | Do not represent group balances as independently verified money. A trusted accounting validator would be required for high-value or production-grade group finance; this is outside the current Spark-only architecture unless separately approved. |
| High | Local data at rest | Local SQLite/Drift data is not app-level encrypted in the current implementation. | Evaluate vetted encryption and platform key management before production; do not improvise cryptography or add a paid dependency/service. |
| High | Backup confidentiality | Local and cloud archive exports are plain JSON and contain sensitive financial information. | Clearly warn users; evaluate authenticated encryption and secure key lifecycle before public release. |
| High | Runtime security verification | Firestore Rules/Indexes, concurrency, auth edge cases, and security-sensitive flows have not been verified in Firebase Emulator or a real test project. | Run dedicated Emulator tests and controlled integration checks before release. |
| High | Removed-member cached data | Rules prevent future server access after removal, but cannot erase data already downloaded/cached on a device. | Define cache-clearing behavior and accurate privacy disclosure; do not promise remote erasure. |
| Medium | Authentication hardening | Password policy is not yet confirmed as server-enforced; MFA and reauthentication for sensitive actions are not implemented. | Review Firebase Authentication Console settings and decide whether MFA/reauthentication are release requirements. |
| Medium | App Check enforcement | Client initialization and provider configuration do not prove enforcement is enabled in Firebase Console. | Verify Android registration and provider setup in a test project; enable enforcement only after monitoring and explicit approval. |
| Medium | Invitation abuse controls | Invitations are email-bound and expire, but there is no trusted per-manager rate limiter in the Spark-only client architecture. | Define operational quotas/abuse monitoring; trusted rate limiting requires a separately approved backend. |
| Medium | Secret scanning | Ignore patterns exist, but no repository-wide history scan or credential rotation assessment has been performed. | Inspect tracked files and history with an approved secret scanner before release; rotate any exposed credential immediately. |

## Part 1 completion checklist

- [x] Created an isolated Phase 7 branch from the latest Phase 6 branch tip.
- [x] Reviewed Firestore authorization boundaries and deny-by-default fallback.
- [x] Reviewed group role/membership controls and known accounting trust limitations.
- [x] Reviewed sync event immutability, ownership checks, bounded payloads, and in-process operation queue.
- [x] Reviewed repository ignore patterns and documented their limits.
- [x] Removed raw sync exception text from the persistence/reporting path at source level.
- [x] Recorded residual risks and explicit release gates.
- [ ] Flutter analyze/tests/build and Firebase Emulator tests — intentionally deferred to the agreed verification checkpoint; not run in this part.
- [ ] Independent security assessment / penetration testing — not performed.

## Important qualification

The work completed here improves error privacy and establishes a traceable security baseline. It does not prove the app is secure, vulnerability-free, compliant, or ready for public release. The risks above remain open until their release gates are satisfied.


## Part 2 — Local data and backup protection assessment

- [x] Inspected the Drift database opening path, current schema version, and database location.
- [x] Inspected local backup serialization, validation, legacy compatibility, export UI, and restore guard for Firebase-linked ledgers.
- [x] Inspected the cloud event archive format, bounds, and separation from local snapshot backups.
- [x] Researched current Drift encryption guidance, SQLite3MultipleCiphers, platform secure storage, and authenticated backup encryption options.
- [x] Added `docs/PHASE_7_LOCAL_DATA_PROTECTION_PLAN.md` with the recommended architecture, migration invariants, compatibility requirements, and implementation gates.
- [ ] Runtime encryption not implemented yet: Drift 2.28.1 predates the current recommended SQLite3MultipleCiphers hook path; version alignment and build-hook integration require approval and later build validation.
- [ ] No secure-storage key is generated or stored yet; Android Auto Backup exclusions cannot be configured or verified because the Android platform project is not committed.
- [ ] No plaintext database migration, encrypted backup envelope, or export-format change has been applied.
- [ ] Flutter tests/analyze/build and Android device migration/restore verification remain deferred.

The recommended direction is SQLite3MultipleCiphers through Drift's documented FFI setup, a random database key protected by platform secure storage, and password-protected AES-GCM envelopes for both local and cloud archive exports. This remains a design recommendation, not an implemented control. Existing plaintext databases and JSON backups remain unchanged and importable.


## Part 2 implementation status

- [x] Added authenticated password-encrypted envelopes for local LedgerBackup and cloud event archive exports.
- [x] New local exports use `.lpbackup`; new cloud archives use `.lparchive`; both use AES-256-GCM with Argon2id-derived keys and authenticated metadata.
- [x] Added explicit password confirmation on export, password entry on import, and minimum 12-character password validation. Passwords are never stored by the app.
- [x] Preserved legacy plaintext JSON import with an explicit warning; the inner backup/archive formats and versions remain unchanged.
- [x] Added encryption-envelope tests; they are authored but not executed.
- [ ] Database-at-rest encryption and keychain/Keystore integration remain gated: there is no Android platform project/manifest in this branch to configure Auto Backup exclusions or validate the cipher build and migration. No database or key migration was activated.
- [ ] Flutter analyze/tests/build and Android device migration/restore validation remain deferred.

The export encryption controls are source-implemented, but the live SQLite database remains unencrypted. This part is therefore not a claim of complete at-rest protection or production readiness.


## Part 3 — Authentication and Firebase initialization hardening

- [x] Sign-in errors for unknown account, wrong password, invalid credential, and disabled account now use the same user-facing message.
- [x] Registration no longer confirms that an email address is already registered.
- [x] Firebase initialization and App Check activation status now use generic messages instead of raw provider exception strings.
- [x] Added source tests for account-enumeration privacy and unknown provider exception non-disclosure.
- [x] Added `docs/PHASE_7_AUTHENTICATION_HARDENING.md` with Firebase Console gates and residual risks.
- [ ] Flutter tests/analyze/build and Firebase Auth/App Check integration checks remain deferred.
- [ ] Firebase email-enumeration protection, server-enforced password policy, MFA, project access review, and App Check registration/enforcement require owner-controlled Console verification; no Console settings were changed.

The client-side changes reduce information disclosed by UI error messages. They do not prove server-side email-enumeration protection is enabled, do not implement MFA or trusted rate limiting, and do not prove App Check enforcement is active.


## Part 4 — Repository and software supply-chain review

- [x] Reviewed current and initial tracked trees for sensitive-looking filenames and configuration artifacts.
- [x] Added `*.lpbackup` and `*.lparchive` to `.gitignore` because encrypted exports remain sensitive financial data.
- [x] Reviewed `pubspec.yaml`; no `pubspec.lock` is tracked. Lockfile generation and dependency audit are deferred until the Flutter/Dart verification environment is available.
- [x] Reviewed Firebase options placeholder, Firebase setup scripts, and ignore coverage for service-account/signing/private-key artifacts.
- [x] Inspected the visible Phase 7 history: 359 commits were reported unsigned by GitHub.
- [x] Recorded that no CI workflow files were present in the inspected branch tree.
- [x] Documented limitations: full historical secret scanning was not performed; GitHub Secret Scanning/Dependabot alert state and branch protection could not be verified through the available integration.
- [ ] Local full-history secret scan, credential rotation assessment, lockfile generation, and dependency vulnerability audit remain deferred to the advanced verification checkpoint.
- [ ] Signed commits, branch protection, Dependabot, and CI settings require owner review; no GitHub account or repository security settings were changed.

See `docs/PHASE_7_REPOSITORY_SUPPLY_CHAIN_REVIEW.md` for evidence, recommendations, and limitations.


## Part 5 — Security regression coverage and validation boundaries

- [x] Reviewed the existing group split, balance replay, and in-process cloud operation queue tests.
- [x] Exact split validation now rejects empty, whitespace-padded, over-80-character participant identifiers and still enforces the 50-participant maximum and exact minor-unit total.
- [x] Settlement validation now rejects input balances outside the safe integer minor-unit range before checking debtor/creditor direction and overpayment.
- [x] Added regression tests for split identifier bounds, participant-count overflow, and unsafe settlement balances.
- [x] Added `docs/PHASE_7_SECURITY_TEST_MATRIX.md` with the Dart regression inventory and the required Firebase Emulator authorization, group isolation, invitation, accounting, restore, and concurrency cases.
- [ ] Dart tests, `flutter analyze`, and dependency resolution — not run; deferred to the approved advanced verification checkpoint.
- [ ] Firebase Emulator Rules tests and multi-client concurrency tests — not run; require a disposable Firebase test project and Emulator setup.
- [ ] Independent penetration test — not performed.

The new regression tests are source artifacts only until executed in the approved Flutter environment. Emulator scenarios are a documented test matrix, not passing test results. The client-trusted group accounting limitation remains critical for real-value group finance: the current Rules do not independently recompute all split totals and balance deltas. No production-security or vulnerability-free claim is made.


## Part 6 — Session and local-account lifecycle review

- [x] Reviewed Firebase auth state/ID-token transitions, sign-out, sync UID checks, and the local ledger's single-UID binding.
- [x] Clear the password form controller after every authentication attempt and on Firebase identity changes.
- [x] Add explicit sign-out confirmation explaining that sign-out disconnects cloud sync but does not delete, encrypt, or lock local financial data.
- [x] Document the single-device/local-first privacy boundary and the need for a future local app-lock or separate local profiles for shared devices.
- [ ] Local app-lock, per-user local profiles, SQLite encryption/key storage, and Android backup exclusions remain unimplemented and require separate design/platform verification.
- [ ] Flutter/device lifecycle tests and Firebase token revocation/cross-account integration tests remain deferred.
- [ ] Firebase Console session/password/MFA/App Check settings remain owner-side verification gates.

See `docs/PHASE_7_SESSION_LIFECYCLE_REVIEW.md` for findings, source changes, and release gates.

The local ledger remains accessible independently of Firebase sign-in. The existing local sync UID binding prevents another Firebase account from claiming the same cloud sync ledger, but it is not a local access-control boundary. Do not describe sign-out as local erasure or local locking.


## Part 7 — Final security assessment and release decision

- [x] Consolidated findings from Parts 1–6 into `docs/PHASE_7_FINAL_SECURITY_ASSESSMENT.md`.
- [x] Classified critical, high, and medium risks with explicit dispositions.
- [x] Defined internal-development, limited-pilot, and public-production release profiles.
- [x] Established the ordered advanced verification plan, including toolchain, dependency audit, full-history secret scan, Firebase Emulator, multi-client concurrency, local data protection, device testing, and independent assessment.
- [x] Reaffirmed zero-cost scope and the prohibition on merging into `main` without explicit approval.
- [ ] Critical and high release gates remain open; runtime verification has not been executed.
- [ ] Public production release is **not approved** at this time.

Phase 7 source-level work and documentation are complete for the planned stage. This does not mean the application is security-verified, vulnerability-free, or production-ready. See the final assessment for the complete risk register and release decision.
