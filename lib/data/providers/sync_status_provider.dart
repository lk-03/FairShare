import 'package:flutter_riverpod/flutter_riverpod.dart';

/// Shared synchronization and connectivity status across cloud repositories.
class SyncStatus {
  final bool isOffline;
  final bool isDismissed;
  final bool isSyncing;
  final DateTime? lastSyncedAt;
  final String? message;
  final int reconnectVersion;

  const SyncStatus({
    this.isOffline = false,
    this.isDismissed = false,
    this.isSyncing = false,
    this.lastSyncedAt,
    this.message,
    this.reconnectVersion = 0,
  });

  bool get showOfflineBanner => isOffline && !isDismissed;

  SyncStatus copyWith({
    bool? isOffline,
    bool? isDismissed,
    bool? isSyncing,
    DateTime? lastSyncedAt,
    String? message,
    bool clearMessage = false,
    int? reconnectVersion,
  }) {
    return SyncStatus(
      isOffline: isOffline ?? this.isOffline,
      isDismissed: isDismissed ?? this.isDismissed,
      isSyncing: isSyncing ?? this.isSyncing,
      lastSyncedAt: lastSyncedAt ?? this.lastSyncedAt,
      message: clearMessage ? null : (message ?? this.message),
      reconnectVersion: reconnectVersion ?? this.reconnectVersion,
    );
  }
}

class SyncStatusNotifier extends Notifier<SyncStatus> {
  @override
  SyncStatus build() => const SyncStatus();

  void startSync({bool resetDismiss = false}) {
    state = state.copyWith(
      isSyncing: true,
      isDismissed: resetDismiss ? false : state.isDismissed,
    );
  }

  void markOnline() {
    final wasOffline = state.isOffline;
    state = state.copyWith(
      isOffline: false,
      isDismissed: false,
      isSyncing: false,
      lastSyncedAt: DateTime.now(),
      clearMessage: true,
      reconnectVersion:
          wasOffline ? state.reconnectVersion + 1 : state.reconnectVersion,
    );
  }

  void triggerReconnectResync() {
    state = state.copyWith(
      reconnectVersion: state.reconnectVersion + 1,
    );
  }

  void markOffline([String? message]) {
    state = state.copyWith(
      isOffline: true,
      isSyncing: false,
      message: message ?? 'No internet connection — showing cached data.',
    );
  }

  void dismissBanner() {
    state = state.copyWith(isDismissed: true);
  }

  void resetDismiss() {
    state = state.copyWith(isDismissed: false);
  }
}

final syncStatusProvider = NotifierProvider<SyncStatusNotifier, SyncStatus>(() {
  return SyncStatusNotifier();
});

class PendingNotificationRouteNotifier extends Notifier<String?> {
  @override
  String? build() => null;

  void setRoute(String? route) => state = route;

  void clear() => state = null;
}

final pendingNotificationRouteProvider =
    NotifierProvider<PendingNotificationRouteNotifier, String?>(
  PendingNotificationRouteNotifier.new,
);
