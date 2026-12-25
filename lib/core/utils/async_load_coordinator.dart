import 'dart:async';

/// Deduplicates concurrent async loads and suppresses redundant background
/// refreshes within [cooldown] unless [force] is `true`.
class AsyncLoadCoordinator {
  final Duration cooldown;
  Future<void>? _inFlight;
  DateTime? _lastSuccessAt;

  AsyncLoadCoordinator({this.cooldown = const Duration(seconds: 20)});

  void invalidate() {
    _lastSuccessAt = null;
  }

  Future<void> run(
    Future<void> Function() task, {
    bool force = false,
  }) {
    if (_inFlight != null) {
      return _inFlight!;
    }
    if (!force &&
        _lastSuccessAt != null &&
        DateTime.now().difference(_lastSuccessAt!) < cooldown) {
      return Future.value();
    }
    final completer = Completer<void>();
    _inFlight = completer.future;
    () async {
      try {
        await task();
        _lastSuccessAt = DateTime.now();
        completer.complete();
      } catch (e, st) {
        completer.completeError(e, st);
      } finally {
        if (identical(_inFlight, completer.future)) {
          _inFlight = null;
        }
      }
    }();
    return completer.future;
  }
}
