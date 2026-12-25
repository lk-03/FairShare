import 'dart:async';
import 'package:flutter/foundation.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

typedef RealtimeChannelBuilder = RealtimeChannel Function(
  SupabaseClient client,
  VoidCallback onEvent,
);

/// Debounces burst Postgres Realtime events into coalesced refreshes and manages
/// channel attachment/disposal safely across reconnects.
class DebouncedRealtimeHelper {
  final Duration debounceDuration;
  final Future<void> Function() onRefresh;

  Timer? _debounceTimer;
  bool _disposed = false;
  bool _isRefreshing = false;
  bool _rerunPending = false;

  SupabaseClient? _client;
  RealtimeChannel? _channel;
  RealtimeChannelBuilder? _channelBuilder;

  DebouncedRealtimeHelper({
    required this.onRefresh,
    this.debounceDuration = const Duration(milliseconds: 400),
  });

  bool get isAttached => _channel != null;

  /// Attaches a Supabase Realtime channel built by [builder].
  void attach(SupabaseClient client, RealtimeChannelBuilder builder) {
    if (_disposed) return;
    detach();
    _client = client;
    _channelBuilder = builder;
    try {
      _channel = builder(client, trigger)..subscribe();
    } catch (_) {
      _channel = null;
    }
  }

  /// Re-attaches the channel if it was previously configured.
  void resubscribe() {
    if (_disposed || _client == null || _channelBuilder == null) return;
    attach(_client!, _channelBuilder!);
  }

  /// Schedules a debounced refresh; burst events within [debounceDuration] coalesce.
  void trigger() {
    if (_disposed) return;
    _debounceTimer?.cancel();
    _debounceTimer = Timer(debounceDuration, _executeRefresh);
  }

  Future<void> _executeRefresh() async {
    if (_disposed) return;
    if (_isRefreshing) {
      _rerunPending = true;
      return;
    }

    _isRefreshing = true;
    try {
      await onRefresh();
    } catch (_) {
      // Refresh methods handle their own fallback/offline state
    } finally {
      _isRefreshing = false;
      if (_rerunPending && !_disposed) {
        _rerunPending = false;
        trigger();
      }
    }
  }

  /// Detaches any active Realtime channel without marking this helper disposed.
  void detach() {
    _debounceTimer?.cancel();
    _debounceTimer = null;
    final ch = _channel;
    final client = _client;
    _channel = null;
    if (ch != null && client != null) {
      try {
        client.removeChannel(ch);
      } catch (_) {}
    }
  }

  /// Permanently cancels pending timers and removes any active channel.
  void dispose() {
    _disposed = true;
    detach();
    _client = null;
    _channelBuilder = null;
  }
}
