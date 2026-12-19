import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';
import '../../config/theme/app_colors.dart';
import '../../data/providers/sync_status_provider.dart';

/// Displays an offline warning banner when cloud sync falls back to local cache.
/// Auto-hides on successful sync and supports per-session dismissal plus retry.
class OfflineSyncBanner extends ConsumerWidget {
  final Future<void> Function()? onRetry;
  final EdgeInsetsGeometry padding;

  const OfflineSyncBanner({
    super.key,
    this.onRetry,
    this.padding = const EdgeInsets.fromLTRB(20, 12, 20, 0),
  });

  String _formatLastSynced(DateTime dt) {
    final diff = DateTime.now().difference(dt);
    if (diff.inMinutes < 1) return 'Synced just now';
    if (diff.inMinutes < 60) return 'Last synced ${diff.inMinutes}m ago';
    if (diff.inHours < 24) return 'Last synced ${diff.inHours}h ago';
    return 'Last synced ${DateFormat('MMM d, h:mm a').format(dt)}';
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final status = ref.watch(syncStatusProvider);
    if (!status.showOfflineBanner) {
      return const SizedBox.shrink();
    }

    final colors = context.colors;
    final amber = colors.amber;
    final message =
        status.message ?? 'No internet connection — showing cached data.';
    final subtitle = status.lastSyncedAt != null
        ? _formatLastSynced(status.lastSyncedAt!)
        : null;

    return Padding(
      padding: padding,
      child: Semantics(
        container: true,
        liveRegion: true,
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
          decoration: BoxDecoration(
            color: amber.withValues(alpha: 0.12),
            borderRadius: BorderRadius.circular(16),
            border: Border.all(
              color: amber.withValues(alpha: 0.35),
              width: 1,
            ),
          ),
          child: Row(
            children: [
              Icon(
                Icons.cloud_off_rounded,
                size: 18,
                color: amber,
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(
                      message,
                      style: TextStyle(
                        fontSize: 12,
                        fontWeight: FontWeight.w700,
                        color: colors.textMain,
                      ),
                    ),
                    if (subtitle != null) ...[
                      const SizedBox(height: 2),
                      Text(
                        subtitle,
                        style: TextStyle(
                          fontSize: 11,
                          fontWeight: FontWeight.w500,
                          color: colors.textSecondary,
                        ),
                      ),
                    ],
                  ],
                ),
              ),
              if (onRetry != null) ...[
                const SizedBox(width: 6),
                TextButton(
                  onPressed: status.isSyncing
                      ? null
                      : () {
                          ref
                              .read(syncStatusProvider.notifier)
                              .startSync(resetDismiss: true);
                          onRetry!.call();
                        },
                  style: TextButton.styleFrom(
                    foregroundColor: amber,
                    padding: const EdgeInsets.symmetric(
                      horizontal: 10,
                      vertical: 6,
                    ),
                    minimumSize: const Size(0, 36),
                  ),
                  child: status.isSyncing
                      ? SizedBox(
                          width: 14,
                          height: 14,
                          child: CircularProgressIndicator(
                            strokeWidth: 2,
                            color: amber,
                          ),
                        )
                      : const Text(
                          'Retry',
                          style: TextStyle(
                            fontSize: 12,
                            fontWeight: FontWeight.w800,
                          ),
                        ),
                ),
              ],
              IconButton(
                tooltip: 'Dismiss',
                icon: Icon(
                  Icons.close_rounded,
                  size: 16,
                  color: amber,
                ),
                onPressed: () {
                  ref.read(syncStatusProvider.notifier).dismissBanner();
                },
                padding: EdgeInsets.zero,
                constraints: const BoxConstraints(minWidth: 32, minHeight: 32),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
