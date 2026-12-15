import 'package:flutter_riverpod/flutter_riverpod.dart';

/// Serializes local ledger replacement with cloud operations in this app
/// process. This is not a cross-process or cross-device lock.
class CloudOperationQueue {
  Future<void> _tail = Future<void>.value();

  Future<T> run<T>(Future<T> Function() action) {
    final operation = _tail.then((_) => action());
    _tail = operation.then<void>(
      (_) {},
      onError: (Object error, StackTrace stackTrace) {},
    );
    return operation;
  }
}

final cloudOperationQueueProvider = Provider<CloudOperationQueue>(
  (ref) => CloudOperationQueue(),
);
