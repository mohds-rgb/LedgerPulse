import 'package:flutter/foundation.dart';
import 'package:firebase_app_check/firebase_app_check.dart';
import 'package:firebase_core/firebase_core.dart';

import 'firebase_options.dart';

class FirebaseRuntime {
  FirebaseRuntime._();

  static const bool enabled = bool.fromEnvironment(
    'LEDGERPULSE_FIREBASE_ENABLED',
    defaultValue: false,
  );
  static const bool appCheckEnabled = bool.fromEnvironment(
    'LEDGERPULSE_APPCHECK_ENABLED',
    defaultValue: true,
  );

  static bool initialized = false;
  static bool appCheckInitialized = false;
  static String? initializationError;
  static String? appCheckError;

  static Future<void> initialize() async {
    if (!enabled) return;
    try {
      await Firebase.initializeApp(
        options: DefaultFirebaseOptions.currentPlatform,
      );
      initialized = true;
    } catch (error) {
      initializationError = error.toString();
      return;
    }

    if (!appCheckEnabled) return;
    try {
      await FirebaseAppCheck.instance.activate(
        androidProvider: kDebugMode
            ? AndroidProvider.debug
            : AndroidProvider.playIntegrity,
      );
      appCheckInitialized = true;
    } catch (error) {
      // Authentication and local-first use remain available. Do not enable
      // Firebase App Check enforcement until this status is resolved.
      appCheckError = error.toString();
    }
  }
}
