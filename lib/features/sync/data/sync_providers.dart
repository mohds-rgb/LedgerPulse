import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/providers/database_provider.dart';
import '../../../core/providers/cloud_operation_queue.dart';
import 'cloud_sync_service.dart';

final cloudSyncServiceProvider = Provider<CloudSyncService>((ref) {
  return CloudSyncService(
    database: ref.watch(databaseProvider),
    auth: FirebaseAuth.instance,
    firestore: FirebaseFirestore.instance,
    operationQueue: ref.watch(cloudOperationQueueProvider),
  );
});
