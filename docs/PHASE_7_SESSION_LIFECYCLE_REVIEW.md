# Phase 7 — Session and local-account lifecycle review (Part 6)

## Scope

This review covers Firebase session transitions, sign-out behavior, credential retention in the sync form, local ledger ownership, and the privacy boundary between cloud authentication and locally stored financial records.

## Source findings

### Controls already present

- Cloud synchronization requires a signed-in Firebase user with a verified email address.
- `CloudSyncService` refreshes the ID token before sync and rechecks the active UID at upload boundaries.
- The sync screen observes ID-token changes, cancels scheduled retries when the account identity changes, and avoids displaying results for a different UID.
- The local sync profile binds the local ledger to one Firebase UID. A second UID cannot claim or upload the already-bound ledger.
- Firebase remains opt-in and disabled by default until configured.
- The app keeps the local-first ledger available when Firebase is disabled or unavailable.

### Part 6 changes

- The password text controller is cleared after every sign-in/registration attempt, including failed attempts.
- The password controller is also cleared when the observed Firebase UID changes and when sign-out is initiated/completed.
- Sign-out now requires explicit confirmation and explains that it disconnects Firebase but does **not** delete, encrypt, or lock local financial records.
- The confirmation warns that anyone with access to the device may still be able to open the local ledger and recommends retaining a password-encrypted backup before changing devices.
- The warning is localized in English and Arabic.

## Important privacy boundary

Firebase sign-out is not a local data-erasure or local app-lock operation. LedgerPulse is intentionally local-first: the SQLite database remains on the device, and the primary financial screens remain available independently of Firebase authentication. The local sync profile prevents a different Firebase UID from uploading the existing ledger, but it does not create separate local user profiles or hide the local records from another person using the same unlocked device.

This is a known privacy limitation, not a claim that the local ledger is encrypted. Database-at-rest encryption, secure key storage, Android backup exclusions, and a tested plaintext-to-encrypted migration remain deferred until the Android project and advanced migration/restore verification are available.

## Session/account release gates

1. Decide and implement a local app-lock policy (device authentication or an app PIN) before storing sensitive ledgers on shared devices. Do not treat Firebase sign-out as a substitute.
2. If multiple people may use one device, design separate local ledger profiles or a verified ownership/erase workflow. Do not silently reuse the current single-ledger database.
3. Preserve the current single-UID sync binding; account switching must not upload one user's ledger under another user's identity.
4. Add a deliberate, separately confirmed local-data deletion workflow only after a recoverable backup and data-loss safeguards are designed. Sign-out must not silently delete records.
5. Before adding password change, email change, account deletion, or other sensitive account-management actions, require recent authentication and explicit confirmation.
6. Review Firebase Console password policy, email-enumeration protection, MFA availability, session revocation, App Check registration/enforcement, and authorized project members. Client source cannot prove these server settings.
7. Test sign-out, token revocation, UID changes, offline retries, app restart, and backup restore with disposable test accounts.

## Verification status

- [x] Reviewed auth repository, sync screen lifecycle observer, ID-token listener, sync service UID checks, and local sync-profile binding.
- [x] Clear password controller after authentication attempts and Firebase identity transitions.
- [x] Add explicit sign-out confirmation with accurate local-data-retention warning in English and Arabic.
- [x] Document local-ledger visibility and single-device privacy limitations.
- [ ] Flutter tests, static analysis, and device lifecycle tests — not run; deferred to advanced verification.
- [ ] Firebase session revocation, token expiry, and cross-account integration tests — not run.
- [ ] Local app-lock, per-user local profiles, and SQLite at-rest encryption — not implemented; require separate design and platform verification.
- [ ] Firebase Console security settings and independent security assessment — not verified/performed.

No claim is made that sign-out erases local data, that local SQLite is encrypted, or that the session implementation is production-ready.
