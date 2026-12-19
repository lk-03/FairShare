import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fairshare/config/theme/app_theme.dart';
import 'package:fairshare/core/widgets/offline_sync_banner.dart';
import 'package:fairshare/data/providers/sync_status_provider.dart';

void main() {
  testWidgets(
      'OfflineSyncBanner shows when offline, supports dismiss and retry, and auto-hides on reconnect',
      (tester) async {
    int retryCount = 0;
    final container = ProviderContainer();
    addTearDown(container.dispose);

    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: MaterialApp(
          theme: AppTheme.buildTheme(brightness: Brightness.dark),
          home: Scaffold(
            body: Column(
              children: [
                OfflineSyncBanner(
                  onRetry: () async {
                    retryCount++;
                  },
                ),
              ],
            ),
          ),
        ),
      ),
    );

    // Hidden initially when online
    expect(find.byIcon(Icons.cloud_off_rounded), findsNothing);

    // Mark offline
    container
        .read(syncStatusProvider.notifier)
        .markOffline('No internet connection — showing cached expenses.');
    await tester.pumpAndSettle();

    expect(find.byIcon(Icons.cloud_off_rounded), findsOneWidget);
    expect(
      find.text('No internet connection — showing cached expenses.'),
      findsOneWidget,
    );
    expect(find.text('Retry'), findsOneWidget);

    // Tap Retry
    await tester.tap(find.text('Retry'));
    await tester.pump();
    expect(retryCount, 1);

    // Dismiss banner
    await tester.tap(find.byTooltip('Dismiss'));
    await tester.pumpAndSettle();
    expect(find.byIcon(Icons.cloud_off_rounded), findsNothing);

    // Re-appears if user reconnects and goes offline again
    container.read(syncStatusProvider.notifier).markOnline();
    container.read(syncStatusProvider.notifier).markOffline();
    await tester.pumpAndSettle();
    expect(find.byIcon(Icons.cloud_off_rounded), findsOneWidget);

    // Auto-hides when sync succeeds
    container.read(syncStatusProvider.notifier).markOnline();
    await tester.pumpAndSettle();
    expect(find.byIcon(Icons.cloud_off_rounded), findsNothing);
  });
}
