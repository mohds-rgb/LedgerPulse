// This placeholder keeps the project buildable before Firebase is configured.
// Run `flutterfire configure` from the project root. FlutterFire replaces this
// file with the platform-specific identifiers for the selected Firebase app.
import 'package:firebase_core/firebase_core.dart' show FirebaseOptions;

class DefaultFirebaseOptions {
  static FirebaseOptions get currentPlatform => throw StateError(
        'Firebase is not configured. Run flutterfire configure, then start '
        'with --dart-define=LEDGERPULSE_FIREBASE_ENABLED=true.',
      );
}
