import 'package:flutter_test/flutter_test.dart';
import 'package:fairshare/core/utils/debounced_realtime_helper.dart';

void main() {
  test('DebouncedRealtimeHelper coalesces burst events into a single refresh',
      () async {
    int refreshCalls = 0;
    final helper = DebouncedRealtimeHelper(
      debounceDuration: const Duration(milliseconds: 50),
      onRefresh: () async {
        refreshCalls++;
      },
    );
    addTearDown(helper.dispose);

    // Burst of 5 events within debounce window
    helper.trigger();
    helper.trigger();
    helper.trigger();
    helper.trigger();
    helper.trigger();

    expect(refreshCalls, 0);
    await Future<void>.delayed(const Duration(milliseconds: 90));
    expect(refreshCalls, 1);
  });

  test('DebouncedRealtimeHelper queues at most one rerun if triggered mid-refresh',
      () async {
    int refreshCalls = 0;
    final helper = DebouncedRealtimeHelper(
      debounceDuration: const Duration(milliseconds: 30),
      onRefresh: () async {
        refreshCalls++;
        if (refreshCalls == 1) {
          await Future<void>.delayed(const Duration(milliseconds: 60));
        }
      },
    );
    addTearDown(helper.dispose);

    helper.trigger();
    await Future<void>.delayed(const Duration(milliseconds: 45));
    expect(refreshCalls, 1);

    // Burst triggers while first refresh is still in-flight
    helper.trigger();
    helper.trigger();

    await Future<void>.delayed(const Duration(milliseconds: 120));
    expect(refreshCalls, 2);
  });

  test('DebouncedRealtimeHelper dispose cancels pending timer cleanly', () async {
    int refreshCalls = 0;
    final helper = DebouncedRealtimeHelper(
      debounceDuration: const Duration(milliseconds: 40),
      onRefresh: () async {
        refreshCalls++;
      },
    );

    helper.trigger();
    helper.dispose();
    await Future<void>.delayed(const Duration(milliseconds: 80));
    expect(refreshCalls, 0);
  });
}
