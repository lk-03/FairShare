import 'dart:async';
import 'package:flutter_test/flutter_test.dart';
import 'package:fairshare/core/utils/async_load_coordinator.dart';

void main() {
  group('AsyncLoadCoordinator', () {
    test('coalesces concurrent runs into one execution and respects cooldown', () async {
      final coordinator = AsyncLoadCoordinator(
        cooldown: const Duration(seconds: 20),
      );
      int calls = 0;
      final gate = Completer<void>();

      final f1 = coordinator.run(() async {
        calls++;
        await gate.future;
      });
      final f2 = coordinator.run(() async {
        calls++;
      });

      gate.complete();
      await Future.wait([f1, f2]);
      expect(calls, 1);

      // Subsequent non-forced call within cooldown is skipped
      await coordinator.run(() async {
        calls++;
      });
      expect(calls, 1);

      // Forced refresh bypasses cooldown
      await coordinator.run(() async {
        calls++;
      }, force: true);
      expect(calls, 2);
    });

    test('does not set cooldown when task fails so next call retries', () async {
      final coordinator = AsyncLoadCoordinator(
        cooldown: const Duration(seconds: 20),
      );
      int calls = 0;

      await expectLater(
        coordinator.run(() async {
          calls++;
          throw StateError('network failed');
        }),
        throwsStateError,
      );
      expect(calls, 1);

      await coordinator.run(() async {
        calls++;
      });
      expect(calls, 2);
    });
  });
}
