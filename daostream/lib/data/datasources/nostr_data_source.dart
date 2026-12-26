import 'dart:async';
import 'dart:collection';

import 'package:dart_nostr/dart_nostr.dart';

import '../../core/nostr/nostr_event_validator.dart';
import '../../core/nostr/nostr_kinds.dart';
import '../../core/nostr/nostr_parsers.dart';
import '../../core/observability/app_logger.dart';
import '../../core/observability/relay_telemetry.dart';
import '../../domain/services/nostr_signer.dart';

abstract interface class INostrDataSource {
  Future<void> initRelays({List<String>? relaysUrl});

  Stream<NostrEvent> subscribeFilters(List<NostrFilter> filters);

  Stream<NostrEvent> subscribeManhuaContent({
    List<String> hashtags = const ['manhua', 'manga', 'webtoon'],
    int limit = 50,
    DateTime? until,
  });

  Future<NostrEvent> publishEvent({
    required int kind,
    required String content,
    required List<List<String>> tags,
    required NostrSigner signer,
    DateTime? createdAt,
  });

  Future<void> publishSignedEvent(NostrEvent event);

  Future<void> publishPost({
    required String content,
    required NostrSigner signer,
    List<String> hashtags = const ['manhua'],
    AddressableCoordinate? referencedWork,
    String? spoilerWarning,
  });
}

/// Data source responsável pela comunicação de baixo nível com relays NOSTR.
///
/// Garantias:
/// - Single-flight em [initRelays] com reset em caso de falha;
/// - Fechamento explícito de subscriptions (`CLOSE`) via `onCancel` para evitar leaks;
/// - Validação estrutural e criptográfica (SHA-256 `id` + Schnorr BIP-340) em todo evento;
/// - Deduplicação por `event.id` por subscription;
/// - Telemetria ao vivo de saúde de relays, subscriptions e rejeições via [RelayTelemetry];
/// - Publicação desacoplada da chave privada via [NostrSigner].
class NostrDataSource implements INostrDataSource {
  static const int _maxVerifiedCacheEntries = 4000;

  final Nostr _nostr;
  final NostrEventValidator _validator;
  final List<String> _defaultRelays;
  final RelayTelemetry? _telemetry;
  final AppLogger? _logger;
  final LinkedHashMap<String, String> _verifiedSigById =
      LinkedHashMap<String, String>();

  Future<void>? _initFuture;

  NostrDataSource({
    Nostr? nostr,
    NostrEventValidator? validator,
    List<String>? defaultRelays,
    RelayTelemetry? telemetry,
    AppLogger? logger,
  }) : _nostr = nostr ?? Nostr.instance,
       _validator = validator ?? NostrEventValidator(),
       _defaultRelays =
           defaultRelays ?? NostrRelayConfig.resolveBootstrapRelays(),
       _telemetry = telemetry,
       _logger = logger;

  @override
  Future<void> initRelays({List<String>? relaysUrl}) {
    final targetRelays = relaysUrl ?? _defaultRelays;
    _telemetry?.registerRelays(targetRelays);

    return _initFuture ??= _nostr.services.relays
        .init(
          relaysUrl: targetRelays,
          connectionTimeout: const Duration(seconds: 6),
          retryOnError: true,
          retryOnClose: true,
          ignoreConnectionException: true,
          onRelayListening: (relayUrl, _, _) {
            _telemetry?.recordRelayConnected(relayUrl);
          },
          onRelayConnectionError: (relayUrl, error, _) {
            _telemetry?.recordRelayError(relayUrl, error);
            _logger?.warning(
              'NostrDataSource',
              'Erro de conexão no relay $relayUrl',
              error: error,
            );
          },
          onRelayConnectionDone: (relayUrl, _) {
            _telemetry?.recordRelayDisconnected(relayUrl);
            _logger?.info(
              'NostrDataSource',
              'Conexão encerrada com o relay $relayUrl',
            );
          },
        )
        .catchError((Object error, StackTrace stackTrace) {
          _initFuture = null;
          _logger?.error(
            'NostrDataSource',
            'Falha ao inicializar pool de relays',
            error: error,
            stackTrace: stackTrace,
          );
          Error.throwWithStackTrace(error, stackTrace);
        });
  }

  @override
  Stream<NostrEvent> subscribeFilters(List<NostrFilter> filters) {
    if (filters.isEmpty) {
      return const Stream<NostrEvent>.empty();
    }
    return _subscribeVerified(NostrRequest(filters: filters));
  }

  @override
  Stream<NostrEvent> subscribeManhuaContent({
    List<String> hashtags = const ['manhua', 'manga', 'webtoon'],
    int limit = 50,
    DateTime? until,
  }) {
    final normalizedTags = hashtags
        .map((t) => t.trim().toLowerCase())
        .where((t) => t.isNotEmpty)
        .toSet()
        .toList(growable: false);

    return subscribeFilters([
      NostrFilter(
        kinds: const [NostrKinds.shortTextNote],
        t: normalizedTags.isEmpty ? const ['manhua'] : normalizedTags,
        limit: limit,
        until: until,
      ),
    ]);
  }

  Stream<NostrEvent> _subscribeVerified(NostrRequest request) {
    late final StreamController<NostrEvent> controller;
    NostrEventsStream? nostrSub;
    StreamSubscription<NostrEvent>? rawSub;
    final seenEventIds = <String>{};
    var openedRecorded = false;

    controller = StreamController<NostrEvent>(
      onListen: () {
        try {
          nostrSub = _nostr.services.relays.startEventsSubscription(
            request: request,
          );
          _telemetry?.recordSubscriptionOpened();
          openedRecorded = true;
        } catch (error, stackTrace) {
          controller.addError(error, stackTrace);
          controller.close();
          return;
        }

        rawSub = nostrSub!.stream.listen(
          (event) {
            final rawId = event.id;
            final rawSig = event.sig;
            final eventId = rawId?.toLowerCase();

            // 1. Deduplicação ANTES de validar Schnorr (corta ~66% da CPU com 3 relays).
            if (eventId != null && seenEventIds.contains(eventId)) {
              _telemetry?.recordEventDuplicate();
              return;
            }

            // 2. Cache global LRU de eventos já verificados criptograficamente (id + sig).
            final cachedSig = eventId != null ? _verifiedSigById[eventId] : null;
            final alreadyVerified =
                cachedSig != null &&
                rawSig != null &&
                cachedSig == rawSig.toLowerCase();

            if (alreadyVerified) {
              _telemetry?.recordSchnorrCacheHit();
            } else {
              final result = _validator.validate(event);
              if (!result.isValid) {
                if (result.reason != null) {
                  _telemetry?.recordEventRejected(result.reason!);
                }
                _logger?.debug(
                  'NostrDataSource',
                  'Evento NOSTR descartado (${result.reason?.name}): ${event.id}',
                );
                return;
              }
              if (eventId != null && rawSig != null) {
                _rememberVerified(eventId, rawSig.toLowerCase());
              }
            }

            if (eventId == null || !seenEventIds.add(eventId)) {
              _telemetry?.recordEventDuplicate();
              return;
            }

            _telemetry?.recordEventAccepted();
            if (!controller.isClosed) {
              controller.add(event);
            }
          },
          onError: (Object error, StackTrace stackTrace) {
            if (!controller.isClosed) {
              controller.addError(error, stackTrace);
            }
          },
        );
      },
      onCancel: () async {
        await rawSub?.cancel();
        rawSub = null;
        try {
          nostrSub?.close();
        } catch (error) {
          _logger?.warning(
            'NostrDataSource',
            'Erro ao fechar subscription NOSTR',
            error: error,
          );
        } finally {
          if (openedRecorded) {
            _telemetry?.recordSubscriptionClosed();
            openedRecorded = false;
          }
          nostrSub = null;
          seenEventIds.clear();
        }
      },
    );

    return controller.stream;
  }

  void _rememberVerified(String eventId, String sigLower) {
    _verifiedSigById.remove(eventId);
    _verifiedSigById[eventId] = sigLower;
    if (_verifiedSigById.length > _maxVerifiedCacheEntries) {
      _verifiedSigById.remove(_verifiedSigById.keys.first);
    }
  }

  @override
  Future<NostrEvent> publishEvent({
    required int kind,
    required String content,
    required List<List<String>> tags,
    required NostrSigner signer,
    DateTime? createdAt,
  }) async {
    await initRelays();
    final event = await signer.signEvent(
      kind: kind,
      content: content,
      tags: tags,
      createdAt: createdAt,
    );
    await publishSignedEvent(event);
    return event;
  }

  @override
  Future<void> publishSignedEvent(NostrEvent event) async {
    await initRelays();
    await _nostr.services.relays.sendEventToRelaysAsync(
      event,
      timeout: const Duration(seconds: 5),
    );
  }

  @override
  Future<void> publishPost({
    required String content,
    required NostrSigner signer,
    List<String> hashtags = const ['manhua'],
    AddressableCoordinate? referencedWork,
    String? spoilerWarning,
  }) async {
    final trimmedContent = content.trim();
    if (trimmedContent.isEmpty) {
      throw ArgumentError.value(
        content,
        'content',
        'Conteúdo não pode ser vazio.',
      );
    }

    final tags = <List<String>>[
      for (final tag in hashtags.map((t) => t.trim().toLowerCase()).toSet())
        if (tag.isNotEmpty) ['t', tag],
      if (referencedWork != null) ['a', referencedWork.toTagValue()],
      if (spoilerWarning != null && spoilerWarning.trim().isNotEmpty)
        ['content-warning', spoilerWarning.trim()],
    ];

    await publishEvent(
      kind: NostrKinds.shortTextNote,
      content: trimmedContent,
      tags: tags,
      signer: signer,
    );
  }
}
