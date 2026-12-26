import 'dart:async';

import '../../domain/entities/relay_status.dart';
import '../nostr/nostr_event_validator.dart';

class RelayMetrics {
  final String url;
  final RelayStatus status;
  final int errorCount;
  final DateTime? lastConnectedAt;
  final DateTime? lastErrorAt;
  final String? lastErrorMessage;

  const RelayMetrics({
    required this.url,
    this.status = RelayStatus.disconnected,
    this.errorCount = 0,
    this.lastConnectedAt,
    this.lastErrorAt,
    this.lastErrorMessage,
  });

  RelayMetrics copyWith({
    RelayStatus? status,
    int? errorCount,
    DateTime? lastConnectedAt,
    DateTime? lastErrorAt,
    String? lastErrorMessage,
  }) {
    return RelayMetrics(
      url: url,
      status: status ?? this.status,
      errorCount: errorCount ?? this.errorCount,
      lastConnectedAt: lastConnectedAt ?? this.lastConnectedAt,
      lastErrorAt: lastErrorAt ?? this.lastErrorAt,
      lastErrorMessage: lastErrorMessage ?? this.lastErrorMessage,
    );
  }
}

class RelayTelemetrySnapshot {
  final Map<String, RelayMetrics> relays;
  final int activeSubscriptions;
  final int totalEventsAccepted;
  final int totalEventsDuplicate;
  final int schnorrCacheHits;
  final Map<EventRejectionReason, int> rejectedByReason;

  const RelayTelemetrySnapshot({
    this.relays = const {},
    this.activeSubscriptions = 0,
    this.totalEventsAccepted = 0,
    this.totalEventsDuplicate = 0,
    this.schnorrCacheHits = 0,
    this.rejectedByReason = const {},
  });

  int get totalEventsRejected =>
      rejectedByReason.values.fold(0, (a, b) => a + b);

  int get connectedRelayCount =>
      relays.values.where((r) => r.status == RelayStatus.connected).length;
}

/// Telemetria reativa de saúde de relays, subscriptions ativas e validações NOSTR.
class RelayTelemetry {
  final Map<String, RelayMetrics> _relays = <String, RelayMetrics>{};
  final Map<EventRejectionReason, int> _rejectedByReason =
      <EventRejectionReason, int>{};
  int _activeSubscriptions = 0;
  int _totalAccepted = 0;
  int _totalDuplicate = 0;
  int _schnorrCacheHits = 0;
  Timer? _coalesceTimer;

  final StreamController<RelayTelemetrySnapshot> _controller =
      StreamController<RelayTelemetrySnapshot>.broadcast();

  RelayTelemetrySnapshot get snapshot => RelayTelemetrySnapshot(
    relays: Map.unmodifiable(_relays),
    activeSubscriptions: _activeSubscriptions,
    totalEventsAccepted: _totalAccepted,
    totalEventsDuplicate: _totalDuplicate,
    schnorrCacheHits: _schnorrCacheHits,
    rejectedByReason: Map.unmodifiable(_rejectedByReason),
  );

  Stream<RelayTelemetrySnapshot> get stream => _controller.stream;

  void registerRelays(Iterable<String> relayUrls) {
    var changed = false;
    for (final url in relayUrls) {
      if (!_relays.containsKey(url)) {
        _relays[url] = RelayMetrics(url: url, status: RelayStatus.connecting);
        changed = true;
      }
    }
    if (changed) _emit();
  }

  void recordRelayConnected(String url) {
    final prev = _relays[url] ?? RelayMetrics(url: url);
    _relays[url] = prev.copyWith(
      status: RelayStatus.connected,
      lastConnectedAt: DateTime.now().toUtc(),
    );
    _emit();
  }

  void recordRelayDisconnected(String url) {
    final prev = _relays[url] ?? RelayMetrics(url: url);
    _relays[url] = prev.copyWith(status: RelayStatus.disconnected);
    _emit();
  }

  void recordRelayError(String url, Object? error) {
    final prev = _relays[url] ?? RelayMetrics(url: url);
    _relays[url] = prev.copyWith(
      status: RelayStatus.error,
      errorCount: prev.errorCount + 1,
      lastErrorAt: DateTime.now().toUtc(),
      lastErrorMessage: error?.toString(),
    );
    _emit();
  }

  void recordSubscriptionOpened() {
    _activeSubscriptions++;
    _emit();
  }

  void recordSubscriptionClosed() {
    if (_activeSubscriptions > 0) _activeSubscriptions--;
    _emit();
  }

  void recordEventAccepted() {
    _totalAccepted++;
    _emitCoalesced();
  }

  void recordEventDuplicate() {
    _totalDuplicate++;
    _emitCoalesced();
  }

  void recordSchnorrCacheHit() {
    _schnorrCacheHits++;
    _emitCoalesced();
  }

  void recordEventRejected(EventRejectionReason reason) {
    _rejectedByReason[reason] = (_rejectedByReason[reason] ?? 0) + 1;
    _emitCoalesced();
  }

  void _emitCoalesced() {
    if (_controller.isClosed || _coalesceTimer != null) return;
    _coalesceTimer = Timer(const Duration(milliseconds: 180), () {
      _coalesceTimer = null;
      _emit();
    });
  }

  void _emit() {
    if (!_controller.isClosed) {
      _controller.add(snapshot);
    }
  }

  void dispose() {
    _coalesceTimer?.cancel();
    _coalesceTimer = null;
    _controller.close();
  }
}
