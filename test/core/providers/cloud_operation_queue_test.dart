import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:ledgerpulse/core/providers/cloud_operation_queue.dart';

void main() {
  test('runs queued operations in submission order', () async {
    final queue = CloudOperationQueue();
    final firstGate = Completer<void>();
    final events = <String>[];

    final first = queue.run(() async {
      events.add('first-start');
      await firstGate.future;
      events.add('first-end');
      return 1;
    });
    final second = queue.run(() async {
      events.add('second-start');
      return 2;
    });

    await Future<void>.delayed(Duration.zero);
    expect(events, ['first-start']);
    firstGate.complete();

    expect(await first, 1);
    expect(await second, 2);
    expect(events, ['first-start', 'first-end', 'second-start']);
  });

  test('continues processing after an operation fails', () async {
    final queue = CloudOperationQueue();
    final events = <String>[];

    final failed = queue.run<void>(() async {
      events.add('failed');
      throw StateError('expected failure');
    });
    final succeeding = queue.run(() async {
      events.add('succeeding');
      return true;
    });

    await expectLater(failed, throwsStateError);
    expect(await succeeding, isTrue);
    expect(events, ['failed', 'succeeding']);
  });
}
