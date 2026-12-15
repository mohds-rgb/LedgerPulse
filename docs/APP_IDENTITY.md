# LedgerPulse — permanent application identity

Decision status: **approved**
Decision date: 2026-12-14

## Android identity

- Display/product name: LedgerPulse
- Android `applicationId`: `com.ledgerpulse.app`
- Android Gradle `namespace`: `com.ledgerpulse.app`
- Kotlin/Java package for `MainActivity`: `com.ledgerpulse.app`

This identifier is the permanent identity for the Android application. Do not replace it with a generated `com.example.*` value or derive it from a developer's personal name. The setup script applies and verifies this identity when Android platform files are generated or already present. Firebase setup refuses to proceed if the Gradle application ID differs.

The application ID does not require ownership of a matching internet domain. It must remain stable for future Android updates and Firebase app registration. Before public store publication, perform a final package-name availability check in the target store.

## Deferred actions

Android platform generation, Firebase Android app registration, FlutterFire configuration, App Check registration, and Debug APK creation are intentionally deferred to the advanced verification milestone. The current `firebase_options.dart` remains a safe placeholder and Firebase remains disabled by default. No Firebase project is selected by this decision, and no billing or Blaze upgrade is authorized.
