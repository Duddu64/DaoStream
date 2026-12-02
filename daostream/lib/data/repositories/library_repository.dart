import 'dart:convert';

import 'package:crypto/crypto.dart';
import 'package:dart_nostr/dart_nostr.dart';

import '../../core/nostr/nostr_kinds.dart';
import '../../core/nostr/nostr_parsers.dart';
import '../../domain/entities/follow_list.dart';
import '../../domain/entities/moderation.dart';
import '../../domain/entities/reading_list.dart';
import '../../domain/entities/reading_progress.dart';
import '../../domain/entities/relay_status.dart';
import '../../domain/repositories/library_repository.dart';
import '../../domain/services/nostr_signer.dart';
import '../datasources/local_event_store.dart';
import '../datasources/nostr_data_source.dart';
import '../mappers/follow_list_mapper.dart';
import '../mappers/moderation_mapper.dart';
import '../mappers/reading_list_mapper.dart';
import '../mappers/relay_list_mapper.dart';

class LibraryRepository implements ILibraryRepository {
  final INostrDataSource _nostrDataSource;
  final ILocalEventStore _localStore;
  final ReadingListMapper _readingListMapper;
  final ModerationMapper _moderationMapper;
  final RelayListMapper _relayListMapper;
  final FollowListMapper _followListMapper;

  LibraryRepository({
    required INostrDataSource nostrDataSource,
    required ILocalEventStore localStore,
    ReadingListMapper? readingListMapper,
    ModerationMapper? moderationMapper,
    RelayListMapper? relayListMapper,
    FollowListMapper? followListMapper,
  }) : _nostrDataSource = nostrDataSource,
       _localStore = localStore,
       _readingListMapper = readingListMapper ?? ReadingListMapper(),
       _moderationMapper = moderationMapper ?? ModerationMapper(),
       _relayListMapper = relayListMapper ?? RelayListMapper(),
       _followListMapper = followListMapper ?? FollowListMapper();

  @override
  Stream<ReadingListEntity> listenToReadingLists(String ownerPubKey) async* {
    final normalized = ownerPubKey.trim().toLowerCase();
    if (!isValidHex64(normalized)) return;

    for (final cached in _localStore.getReadingLists(normalized)) {
      yield cached;
    }

    await _nostrDataSource.initRelays();

    await for (final event in _nostrDataSource.subscribeFilters([
      NostrFilter(
        kinds: const [NostrKinds.bookmarkSet],
        authors: [normalized],
      ),
    ])) {
      if (!_localStore.upsertEvent(event)) continue;
      final list = _readingListMapper.tryFromNostrEvent(event);
      if (list != null) yield list;
    }
  }

  @override
  Future<ReadingListEntity> saveReadingList({
    required ReadingListEntity list,
    required NostrSigner signer,
  }) async {
    final event = await _nostrDataSource.publishEvent(
      kind: NostrKinds.bookmarkSet,
      content: '',
      tags: _readingListMapper.toTags(list),
      signer: signer,
    );
    _localStore.upsertEvent(event);
    return _readingListMapper.tryFromNostrEvent(event) ?? list;
  }

  static const String _progressDPrefix = 'daostream:progress:v1:';

  @override
  Stream<ReadingProgressEntity> listenToReadingProgress(
    NostrSigner signer,
  ) async* {
    final selfPubKey = (await signer.getPublicKey()).toLowerCase();
    await _nostrDataSource.initRelays();

    await for (final event in _nostrDataSource.subscribeFilters([
      NostrFilter(
        kinds: const [NostrKinds.appSpecificData],
        authors: [selfPubKey],
      ),
    ])) {
      final tags = event.tags ?? const <List<String>>[];
      final dTag = tags
          .where((t) => t.length >= 2 && t[0] == 'd')
          .map((t) => t[1])
          .firstOrNull;
      if (dTag == null || !dTag.startsWith(_progressDPrefix)) continue;

      final encryptedContent = event.content;
      if (encryptedContent == null || encryptedContent.isEmpty) continue;

      try {
        final plaintext = await signer.nip44Decrypt(
          selfPubKey,
          encryptedContent,
        );
        final decoded = jsonDecode(plaintext);
        if (decoded is! Map<String, dynamic>) continue;
        final progress = ReadingProgressEntity.tryFromPayloadJson(decoded);
        if (progress != null) yield progress;
      } catch (_) {
        // Ignora registros corrompidos ou de outra versão/chave sem quebrar o stream.
      }
    }
  }

  @override
  Future<void> saveReadingProgress({
    required ReadingProgressEntity progress,
    required NostrSigner signer,
  }) async {
    final selfPubKey = (await signer.getPublicKey()).toLowerCase();
    final workHash = sha256
        .convert(utf8.encode(progress.workCoordinate.toTagValue()))
        .toString()
        .substring(0, 16);
    final encrypted = await signer.nip44Encrypt(
      selfPubKey,
      jsonEncode(progress.toPayloadJson()),
    );

    final event = await _nostrDataSource.publishEvent(
      kind: NostrKinds.appSpecificData,
      content: encrypted,
      tags: <List<String>>[
        ['d', '$_progressDPrefix$workHash'],
        ['schema', DaoStreamSchemas.progressV1],
        ['encrypted', 'nip44'],
        ['alt', 'Progresso de leitura privado (DaoStream)'],
      ],
      signer: signer,
    );
    _localStore.upsertEvent(event);
  }

  @override
  Stream<MuteListEntity> listenToMuteList(String ownerPubKey) async* {
    final normalized = ownerPubKey.trim().toLowerCase();
    if (!isValidHex64(normalized)) return;

    final cached = _localStore.getMuteList(normalized);
    if (cached != null) yield cached;

    await _nostrDataSource.initRelays();

    await for (final event in _nostrDataSource.subscribeFilters([
      NostrFilter(
        kinds: const [NostrKinds.muteList],
        authors: [normalized],
        limit: 1,
      ),
    ])) {
      if (!_localStore.upsertEvent(event)) continue;
      final muteList = _moderationMapper.tryParseMuteList(event);
      if (muteList != null) yield muteList;
    }
  }

  @override
  Future<void> saveMuteList({
    required MuteListEntity muteList,
    required NostrSigner signer,
  }) async {
    final event = await _nostrDataSource.publishEvent(
      kind: NostrKinds.muteList,
      content: '',
      tags: _moderationMapper.buildMuteListTags(muteList),
      signer: signer,
    );
    _localStore.upsertEvent(event);
  }

  @override
  Stream<RelayListEntity> listenToRelayList(String ownerPubKey) async* {
    final normalized = ownerPubKey.trim().toLowerCase();
    if (!isValidHex64(normalized)) return;

    final cached = _localStore.getRelayList(normalized);
    if (cached != null) yield cached;

    await _nostrDataSource.initRelays();

    await for (final event in _nostrDataSource.subscribeFilters([
      NostrFilter(
        kinds: const [NostrKinds.relayList],
        authors: [normalized],
        limit: 1,
      ),
    ])) {
      if (!_localStore.upsertEvent(event)) continue;
      final relayList = _relayListMapper.tryFromNostrEvent(event);
      if (relayList != null) yield relayList;
    }
  }

  @override
  Future<void> saveRelayList({
    required List<RelayEntity> relays,
    required NostrSigner signer,
  }) async {
    final event = await _nostrDataSource.publishEvent(
      kind: NostrKinds.relayList,
      content: '',
      tags: _relayListMapper.toTags(relays),
      signer: signer,
    );
    _localStore.upsertEvent(event);
  }

  @override
  Stream<FollowListEntity> listenToFollowList(String ownerPubKey) async* {
    final normalized = ownerPubKey.trim().toLowerCase();
    if (!isValidHex64(normalized)) return;

    await _nostrDataSource.initRelays();

    await for (final event in _nostrDataSource.subscribeFilters([
      NostrFilter(
        kinds: const [NostrKinds.followList],
        authors: [normalized],
        limit: 1,
      ),
    ])) {
      if (!_localStore.upsertEvent(event)) continue;
      final parsed = _followListMapper.tryFromNostrEvent(event);
      if (parsed != null) yield parsed;
    }
  }

  @override
  Future<void> saveFollowList({
    required FollowListEntity followList,
    required NostrSigner signer,
  }) async {
    final event = await _nostrDataSource.publishEvent(
      kind: NostrKinds.followList,
      content: '',
      tags: _followListMapper.toTags(followList),
      signer: signer,
    );
    _localStore.upsertEvent(event);
  }

  @override
  Future<void> publishDeletion({
    required NostrSigner signer,
    List<String> eventIds = const [],
    List<AddressableCoordinate> coordinates = const [],
    List<int> kinds = const [],
    String reason = '',
  }) async {
    final tags = _moderationMapper.buildDeletionTags(
      eventIds: eventIds,
      coordinates: coordinates,
      kinds: kinds,
    );
    if (tags.isEmpty) {
      throw ArgumentError('Informe ao menos um eventId ou coordinate para deleção.');
    }

    final event = await _nostrDataSource.publishEvent(
      kind: NostrKinds.eventDeletion,
      content: reason.trim(),
      tags: tags,
      signer: signer,
    );
    _localStore.upsertEvent(event);
  }

  @override
  Future<void> publishReport({
    required NostrSigner signer,
    required ReportCategory category,
    String? targetPubKey,
    String? targetEventId,
    AddressableCoordinate? targetCoordinate,
    String details = '',
  }) async {
    final tags = _moderationMapper.buildReportTags(
      category: category,
      targetPubKey: targetPubKey,
      targetEventId: targetEventId,
      targetCoordinate: targetCoordinate,
    );
    if (tags.isEmpty) {
      throw ArgumentError('Informe um alvo (pubkey, eventId ou coordinate) para denúncia.');
    }

    await _nostrDataSource.publishEvent(
      kind: NostrKinds.report,
      content: details.trim(),
      tags: tags,
      signer: signer,
    );
  }
}
