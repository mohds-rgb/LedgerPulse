import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'firebase/firebase_runtime.dart';

import 'app/ledger_pulse_app.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  await FirebaseRuntime.initialize();
  runApp(const ProviderScope(child: LedgerPulseApp()));
}
