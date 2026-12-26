import 'package:dart_nostr/dart_nostr.dart';

import '../../core/nostr/imeta_parser.dart';
import '../../core/nostr/nostr_kinds.dart';
import '../../core/nostr/nostr_parsers.dart';
import '../../core/routing/daostream_deep_link.dart';
import '../../domain/entities/post.dart';
import '../../domain/entities/tag.dart';
import '../../domain/entities/work.dart';

class PostMapper {
  static final RegExp _inlineImageUrlRe = RegExp(
    r'https://[^\s<>"\)\]]+\.(?:jpg|jpeg|png|webp|gif)(?:\?[^\s<>"\)\]]*)?',
    caseSensitive: false,
  );
  static final RegExp _inlineHashtagRe = RegExp(
    r'(?:^|\s)#([\p{L}\p{N}_]{2,40})',
    unicode: true,
  );
  static final RegExp _inlineQuoteRe = RegExp(
    r'nostr:(note1[0-9a-z]+|nevent1[0-9a-z]+)',
    caseSensitive: false,
  );

  /// Tenta converter um [NostrEvent] em [PostEntity].
  /// Retorna `null` para eventos estruturalmente incompletos, evitando derrubar streams.
  PostEntity? tryFromNostrEvent(NostrEvent event) {
    final id = event.id;
    final content = event.content;
    final createdAt = event.createdAt;
    if (id == null ||
        content == null ||
        createdAt == null ||
        !isValidHex64(id) ||
        !isValidHex64(event.pubkey)) {
      return null;
    }

    final tags = event.tags ?? const <List<String>>[];
    final replyRefs = Nip10ReplyRefs.parse(tags);

    AddressableCoordinate? workCoordinate;
    String? spoilerWarning;
    String? quotedEventId;
    final seenTags = <String>{};
    final extractedTags = <TagEntity>[];
    final media = <MediaAsset>[];
    final seenMediaUrls = <String>{};
    final mentionedPubKeys = <String>[];
    final seenMentions = <String>{};
    final pollOptions = <PollOption>[];
    final seenPollOptionIds = <String>{};
    DateTime? pollEndsAt;

    for (final tagList in tags) {
      if (tagList.isEmpty) continue;

      final key = tagList[0];
      final value = tagList.length > 1 ? tagList[1].trim() : '';

      if (key == 't' && value.isNotEmpty) {
        final normalized = value.toLowerCase();
        if (seenTags.add(normalized)) {
          extractedTags.add(TagEntity(id: normalized, name: normalized));
        }
      } else if (key == 'a' && workCoordinate == null && value.isNotEmpty) {
        final coord = AddressableCoordinate.tryParse(value);
        if (coord != null && coord.kind == NostrKinds.daoStreamWork) {
          workCoordinate = coord;
        }
      } else if (key == 'q' && quotedEventId == null && isValidHex64(value)) {
        final normQuote = value.toLowerCase();
        if (normQuote != id.toLowerCase()) {
          quotedEventId = normQuote;
        }
      } else if (key == 'option' && tagList.length >= 3) {
        final optId = value;
        final optLabel = tagList[2].trim();
        if (optId.isNotEmpty &&
            optLabel.isNotEmpty &&
            seenPollOptionIds.add(optId) &&
            pollOptions.length < 4) {
          pollOptions.add(PollOption(id: optId, label: optLabel));
        }
      } else if (key == 'endsAt' && pollEndsAt == null && value.isNotEmpty) {
        final unixSec = int.tryParse(value);
        if (unixSec != null && unixSec > 0) {
          pollEndsAt = DateTime.fromMillisecondsSinceEpoch(
            unixSec * 1000,
            isUtc: true,
          );
        }
      } else if (key == 'content-warning' && spoilerWarning == null) {
        // NIP-36: motivo vazio ainda indica conteúdo sensível/spoiler.
        spoilerWarning = value.isEmpty ? 'Conteúdo sensível / Spoiler' : value;
      } else if (key == 'imeta') {
        final asset = ImetaParser.tryParseTag(tagList);
        if (asset != null && seenMediaUrls.add(asset.url)) {
          media.add(asset);
        }
      } else if (key == 'p' && isValidHex64(value)) {
        final normPk = value.toLowerCase();
        if (seenMentions.add(normPk)) {
          mentionedPubKeys.add(normPk);
        }
      }
    }

    // Fallback NIP-18/NIP-27: detecta `nostr:note1...` / `nostr:nevent1...` no texto se não houver tag `q`.
    if (quotedEventId == null) {
      final quoteMatch = _inlineQuoteRe.firstMatch(content);
      if (quoteMatch != null) {
        final decoded = Nip19Codec.tryDecode(quoteMatch.group(1)!);
        final candidate = decoded?.eventIdHex;
        if (candidate != null && candidate != id.toLowerCase()) {
          quotedEventId = candidate;
        }
      }
    }

    // Extrai URLs HTTPS de imagem inline (compatibilidade com Primal/Damus/Amethyst).
    for (final match in _inlineImageUrlRe.allMatches(content)) {
      final rawUrl = match.group(0);
      final safeUrl = NostrUrlValidator.sanitizeHttpsUrl(rawUrl);
      if (safeUrl != null && seenMediaUrls.add(safeUrl)) {
        media.add(MediaAsset(url: safeUrl));
      }
    }

    // Extrai hashtags inline (#tag) para suportar filtro clicável mesmo sem tag `t`.
    for (final match in _inlineHashtagRe.allMatches(content)) {
      final tagVal = (match.group(1) ?? '').trim().toLowerCase();
      if (tagVal.isNotEmpty && seenTags.add(tagVal)) {
        extractedTags.add(TagEntity(id: tagVal, name: tagVal));
      }
    }

    final pollSpec = pollOptions.length >= 2
        ? PollSpec(
            options: List<PollOption>.unmodifiable(pollOptions),
            endsAt: pollEndsAt,
          )
        : null;

    return PostEntity(
      id: id.toLowerCase(),
      authorPubKey: event.pubkey.toLowerCase(),
      content: content,
      createdAt: createdAt.toUtc(),
      rootEventId: replyRefs.rootEventId,
      replyToEventId: replyRefs.replyToEventId,
      quotedEventId: quotedEventId,
      referencedWorkCoordinate: workCoordinate,
      spoilerWarning: spoilerWarning,
      tags: List.unmodifiable(extractedTags),
      media: List.unmodifiable(media),
      mentionedPubKeys: List.unmodifiable(mentionedPubKeys),
      poll: pollSpec,
    );
  }

  PostEntity fromNostrEvent(NostrEvent event) {
    final mapped = tryFromNostrEvent(event);
    if (mapped == null) {
      throw const FormatException('NostrEvent inválido para PostEntity.');
    }
    return mapped;
  }
}
