# LedgerPulse — Phase 2: Firebase account and bidirectional sync foundation

Delivery date: 2026-12-14

## Delivered in this increment

### Firebase app bootstrap and authentication
- Added Firebase Core, Authentication, Cloud Firestore, and App Check Flutter plugins.
- Firebase remains opt-in at build time. The app stays local-only until configured and explicitly enabled.
- Added a generated-options placeholder at `lib/firebase/firebase_options.dart`; `flutterfire configure` must replace it with the selected Android project's configuration.
- Email/password registration and sign-in, password reset, and email verification are supported.
- Phone/SMS authentication and Cloud Functions are excluded to avoid services that can require paid usage or Blaze billing.
- Debug builds select the App Check debug provider; release builds select Play Integrity. Do not enable enforcement until the Android app is registered and legitimate traffic is verified in App Check metrics.

### Durable local event journal
- Drift/SQLite stores an outbox, upload receipts, per-device sync profile, per-entity cloud baseline, immutable event lineage, and user-reviewable conflicts.
- Financial mutations and their outbox events commit in the same SQLite transaction.
- Covered entities: accounts, categories, budgets, budget allocations, income/expense transactions, transfer pairs, and transaction revisions.
- Transfers are represented as one event with exactly two linked transaction rows and are replayed atomically.
- Events use UUID document IDs, deterministic JSON comparison, and parent-event references. Conflict resolution may create a merge event with multiple parents.
- Event lineage is used for causal comparison; no Last Write Wins policy is used.
- A local database is bound to the first Firebase UID that claims it. Switching UIDs is rejected to prevent accidental upload of one person's ledger to another account.

### Bidirectional event synchronization
- Outbound uploads are immutable Firestore documents at `users/{uid}/syncEvents/{eventId}`.
- Inbound replay is ordered by the server timestamp and document ID, with a durable per-device cursor stored in SQLite.
- Remote event replay, event-history retention, baseline updates, and cursor movement occur within SQLite transactions. A dependency failure does not advance the cursor past the event that could not be applied.
- Initial multi-device bootstrap downloads the available remote event history before uploading a local snapshot. If the remote history exceeds the page cap, uploads wait until bootstrap paging completes.
- A cloud event is applied automatically only when the local entity has not diverged from its last acknowledged baseline.
- Concurrent branches are retained as conflicts for explicit user review. Pending local events for a conflicted entity are held and are not uploaded until resolution.
- The user may keep the local branch or explicitly replace it with the cloud version. Keeping local emits a new merge event; choosing cloud supersedes the local branch. No silent overwrite is performed.
- Event pages are bounded: at most 25 outbound events and 5 MiB of aggregate encoded payload per sync run; inbound pulls fetch at most 100 remote events per page. Bootstrap may require multiple bounded pull passes before local snapshot upload can begin.

### Automatic foreground synchronization
- Sync is attempted when the Sync screen is opened, when the app resumes, and when the connectivity plugin reports a network interface.
- Failed or incomplete work is retried with exponential delay from 30 seconds up to 30 minutes.
- Connectivity status is treated only as a hint; Firestore remains the authority on whether the internet/service is reachable.
- This is not an OS-scheduled background worker. Sync does not promise to run while the app is terminated.

### Firestore security baseline
- Firestore Rules restrict each user to their own event stream and require an authenticated, email-verified account.
- Event documents are append-only: creation and owner reads are allowed; updates and deletes are denied.
- Only the event envelope fields are accepted. The optional `baseEventIds` array is bounded to eight parents.
- App Check is initialized by the app when Firebase is enabled, but production enforcement remains an explicit Firebase Console action after registration and metrics review.
- Rules provide ownership/access control, not end-to-end encryption or trusted server-side validation of all financial business rules.
- Event payloads are not client-side/end-to-end encrypted. Keep project access restricted and do not treat Firestore Rules as encryption.

## Intentional limits and remaining Phase 2 work

- A non-destructive same-UID cloud event archive export/restore flow is included (up to 5,000 events / 50 MiB). It restores only into an empty cloud stream or resumes an interrupted restore from an exact, causally closed subset of archive events; it never overwrites/deletes existing events. Re-created documents get fresh server timestamps, while local event lineage remains keyed by immutable event IDs.
- A destructive cloud-ledger reset is deliberately not exposed. The immutable event stream and multiple device cursors make client-side deletion unsafe. Any exceptional administrative deletion must follow a verified export and explicit owner action in Firebase Console; a new ledger should otherwise use a separate Firebase account/project.
- Multi-device bootstrap reads the append-only event stream; it is not a server-generated compact snapshot. Very large histories require repeated bounded paging and consume Firestore reads.
- There is no trusted server component. Client-side validation can be bypassed by a modified client; do not rely on this design for regulated or high-assurance financial custody.
- Security Rules and App Check must be reviewed and verified against the selected Firebase project before production use.
- Firebase Emulator Suite rules/auth/sync tests, SQLite migration tests, conflict-branch tests, archive export/restore interruption tests, and Android build verification remain deferred to the agreed integrated testing milestone.
- No APK has been built or signed in this increment.

## Firebase Console prerequisites (owner action)

1. Keep the project on the Firebase Spark plan. Do not link Cloud Billing or enable Blaze.
2. Register the approved Android application ID `com.ledgerpulse.app` in the selected Firebase project during the advanced verification milestone. Do not register a temporary `com.example` ID.
3. Enable Email/Password in Authentication > Sign-in method.
4. Create one Cloud Firestore Standard database in the selected region. Stay within the free quota; no billing account is required for this MVP configuration.
5. Publish `firestore.rules` to the selected project.
6. Register the Android app in App Check with Play Integrity. For a local debug build, add its debug token only to the Firebase Console allowlist; never commit it.
7. Do not enable App Check enforcement until legitimate app requests are visible in App Check metrics.

## Windows setup

Install the free Firebase CLI and sign in:

```powershell
npm install -g firebase-tools
firebase login
firebase projects:list
```

The permanent Android `applicationId` is approved as `com.ledgerpulse.app`; `scripts/setup.ps1` applies and verifies it when generating the Android platform. Android generation and Firebase configuration are deferred to the advanced verification milestone. Run from the project root:

```powershell
powershell -ExecutionPolicy Bypass -File .\scripts\setup_firebase.ps1
```

After the Firebase Console prerequisites are complete:

```powershell
flutter run --dart-define=LEDGERPULSE_FIREBASE_ENABLED=true
```

The setup script does not enable billing. Keep the project on Spark and do not link a billing account.

## Dependency compatibility

The selected FlutterFire packages are kept on the project's Dart 3.6 baseline. `connectivity_plus` is pinned to the compatible 6.1 line rather than selecting a newer release that would force a newer Android build toolchain. Confirm exact package resolution during the integrated dependency-fetch/build checkpoint.

## Verification status

Flutter and Dart executables were not available in the authoring environment. `flutter pub get`, Drift code generation, `dart analyze`, widget/unit tests, Firebase Emulator Suite checks, Firestore Rules validation, and APK builds have not been run. Static source inspection is not a substitute for those checks. This source package is not build-verified or release-ready.
