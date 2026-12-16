# Phase 7 — Part 3: authentication and Firebase initialization hardening

## Scope and limits

This part reviews the authentication error boundary and Firebase startup/App Check initialization. It applies source-level privacy hardening only. No Firebase Console setting, provider, billing plan, or account policy was changed.

## Source changes

### 1. Authentication account-enumeration privacy

Updated `lib/features/auth/presentation/auth_error_message.dart`:

- Sign-in failures for `user-not-found`, `wrong-password`, `invalid-credential`, and `user-disabled` now share one generic message.
- Registration no longer confirms that an email address is already registered.
- Unknown provider errors continue to use a generic fallback; provider-supplied message text is not displayed.
- Specific non-account-identifying guidance remains for malformed email, weak password, throttling, and network failure.

This reduces information disclosed by the presentation layer. It does not replace Firebase Authentication's server-side email-enumeration protection or provider abuse controls.

### 2. Firebase startup and App Check error privacy

Updated `lib/firebase/firebase_runtime.dart`:

- Firebase initialization failures now store a generic configuration message rather than `error.toString()`.
- App Check activation failures now store a generic integrity-configuration message rather than provider exception text.
- The app continues to preserve local-first operation when App Check initialization fails; this is not evidence that Firebase App Check enforcement is active.
- Debug builds continue to select the debug provider; non-debug builds select Play Integrity.

The code does not log the raw exception. Detailed diagnosis must be performed through appropriately access-controlled Firebase/Android tooling during the verification milestone, without copying secrets or personal financial data into logs.

### 3. Source tests

Added `test/features/auth/auth_error_message_test.dart` for:
- Same user-facing sign-in message across account-not-found, wrong-password, and disabled-account cases.
- Non-disclosure of an already-registered email.
- Non-disclosure of unknown provider exception details.

Tests are authored but have not been executed. No Flutter analyze, test, build, Firebase Emulator, or device verification was run in this part.

## Owner-side Firebase configuration gates

These settings cannot be proven or enabled by Dart source code. At the advanced verification checkpoint, review them in the Firebase Console without upgrading from Firebase Spark:

1. Confirm Email/Password sign-in is the only intentionally enabled provider; disable unused providers.
2. Confirm Firebase Authentication email-enumeration protection is enabled for the project. Verify behavior using controlled test accounts.
3. Review the server-enforced password policy and choose the minimum length/complexity policy before enabling real accounts. The client-side message is not a server-side policy.
4. Review account verification and recovery flows, including the verified-email requirement already used by cloud sync and groups.
5. Register the final Android application with the correct package ID and configure the Play Integrity App Check provider. Keep enforcement in monitoring/observe mode until valid app traffic is confirmed; only then consider enforcement with explicit owner approval.
6. Review Firebase project membership and least-privilege access. Protect owner accounts with strong authentication and MFA where available.
7. Confirm provider quotas and abuse protections; do not respond to quota pressure by enabling paid billing or adding a paid backend without approval.

## Residual risks

- No MFA or recent-authentication gate for sensitive account actions is implemented in this part.
- No trusted server-side custom rate limiter is added; the Spark-only client architecture remains subject to Firebase provider limits and abuse controls.
- App Check source initialization does not prove that the app is registered correctly or that enforcement is active.
- Authentication behavior and email-enumeration protection require controlled Firebase project tests.
- No penetration test, independent security audit, or production-readiness certification was performed.

## Completion status

- [x] Make sign-in account-state errors indistinguishable at the user-facing boundary.
- [x] Avoid confirming account existence in registration errors.
- [x] Remove raw Firebase initialization/App Check exception strings from stored runtime status.
- [x] Add source tests for authentication error privacy.
- [x] Record Firebase Console prerequisites and residual risks.
- [ ] Execute tests/analyzer/build — deferred to the agreed advanced verification checkpoint.
- [ ] Verify Firebase Auth settings and App Check provider/enforcement in a test project — deferred to the owner-controlled Firebase setup checkpoint.

This part improves information-disclosure resistance at the client presentation boundary. It does not establish that Firebase Auth or App Check is configured securely, and it does not certify the application as secure or production-ready.
