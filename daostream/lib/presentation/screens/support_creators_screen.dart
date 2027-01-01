import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/nostr/nostr_kinds.dart';
import '../../core/nostr/nostr_parsers.dart';
import '../../core/providers/network.dart';
import '../../domain/entities/user_profile.dart';
import '../widgets/zap_dialog.dart';
import 'user_profile_screen.dart';

/// Modelo consolidado de criador elegível para apoio direto via Zaps (NIP-57).
class CreatorSupportItem {
  final String pubKey;
  final String displayName;
  final String? pictureUrl;
  final String? nip05;
  final String? lud16;
  final String? about;
  final int worksCount;
  final String? featuredWorkTitle;
  final bool isOfficialCurator;

  const CreatorSupportItem({
    required this.pubKey,
    required this.displayName,
    this.pictureUrl,
    this.nip05,
    this.lud16,
    this.about,
    this.worksCount = 0,
    this.featuredWorkTitle,
    this.isOfficialCurator = false,
  });

  bool get hasLightningAddress => lud16 != null && lud16!.trim().isNotEmpty;
}

/// Constrói a lista deduplicada de criadores a partir das obras e perfis em cache local.
List<CreatorSupportItem> buildCreatorSupportList({
  required List<UserProfileEntity> profiles,
  required List<({String pubKey, String? fallbackName, String workTitle})>
  workCredits,
}) {
  final profilesByPk = <String, UserProfileEntity>{};
  for (final p in profiles) {
    final pk = p.pubKey.trim().toLowerCase();
    if (isValidHex64(pk)) {
      profilesByPk[pk] = p;
    }
  }

  final worksCountByPk = <String, int>{};
  final featuredTitleByPk = <String, String>{};
  final fallbackNameByPk = <String, String>{};

  for (final credit in workCredits) {
    final pk = credit.pubKey.trim().toLowerCase();
    if (!isValidHex64(pk)) continue;
    worksCountByPk[pk] = (worksCountByPk[pk] ?? 0) + 1;
    featuredTitleByPk.putIfAbsent(pk, () => credit.workTitle);
    if (credit.fallbackName != null && credit.fallbackName!.trim().isNotEmpty) {
      fallbackNameByPk.putIfAbsent(pk, () => credit.fallbackName!.trim());
    }
  }

  final allPks = <String>{
    ...worksCountByPk.keys,
    for (final entry in profilesByPk.entries)
      if (entry.value.lud16 != null && entry.value.lud16!.trim().isNotEmpty)
        entry.key,
  };

  final items = <CreatorSupportItem>[];
  for (final pk in allPks) {
    final profile = profilesByPk[pk];
    final lud16 = profile?.lud16?.trim();
    final name =
        profile != null &&
            profile.preferredName.trim().isNotEmpty &&
            profile.preferredName != profile.pubKey
        ? profile.preferredName
        : (fallbackNameByPk[pk] ?? Nip19Helper.formatShortPubKey(pk));

    items.add(
      CreatorSupportItem(
        pubKey: pk,
        displayName: name,
        pictureUrl: profile?.pictureUrl,
        nip05: profile?.nip05,
        lud16: (lud16 != null && lud16.isNotEmpty) ? lud16 : null,
        about: profile?.about,
        worksCount: worksCountByPk[pk] ?? 0,
        featuredWorkTitle: featuredTitleByPk[pk],
        isOfficialCurator: DaoStreamCurators.isOfficialCurator(pk),
      ),
    );
  }

  items.sort((a, b) {
    // 1) Criadores com Lightning Address primeiro
    if (a.hasLightningAddress != b.hasLightningAddress) {
      return a.hasLightningAddress ? -1 : 1;
    }
    // 2) Mais obras publicadas
    if (a.worksCount != b.worksCount) {
      return b.worksCount.compareTo(a.worksCount);
    }
    // 3) Ordem alfabética
    return a.displayName.toLowerCase().compareTo(b.displayName.toLowerCase());
  });

  return items;
}

/// Tela de Apoio Direto a Criadores via Zaps Lightning (NIP-57).
///
/// 100% dos satoshis vão diretamente para o endereço Lightning (`lud16`)
/// configurado no perfil NOSTR de cada autor/tradutor, sem intermediários.
class SupportCreatorsScreen extends ConsumerStatefulWidget {
  const SupportCreatorsScreen({super.key});

  @override
  ConsumerState<SupportCreatorsScreen> createState() =>
      _SupportCreatorsScreenState();
}

class _SupportCreatorsScreenState extends ConsumerState<SupportCreatorsScreen> {
  final _searchController = TextEditingController();
  String _query = '';
  bool _onlyWithLightning = true;

  @override
  void dispose() {
    _searchController.dispose();
    super.dispose();
  }

  List<CreatorSupportItem> _loadCreators() {
    final store = ref.read(localEventStoreProvider);
    final works = store.searchWorks(includeNsfw: true);
    final profiles = store.searchProfiles('', limit: 150);

    final credits = <({String pubKey, String? fallbackName, String workTitle})>[];
    for (final work in works) {
      String? creatorFallbackName;
      for (final author in work.authors) {
        if (author.pubkey == work.creatorPubKey &&
            author.name.trim().isNotEmpty) {
          creatorFallbackName ??= author.name.trim();
        }
      }
      for (final artist in work.artists) {
        if (artist.pubkey == work.creatorPubKey &&
            artist.name.trim().isNotEmpty) {
          creatorFallbackName ??= artist.name.trim();
        }
      }
      credits.add((
        pubKey: work.creatorPubKey,
        fallbackName: creatorFallbackName,
        workTitle: work.title,
      ));
      for (final author in work.authors) {
        if (author.pubkey != null && author.pubkey != work.creatorPubKey) {
          credits.add((
            pubKey: author.pubkey!,
            fallbackName: author.name,
            workTitle: work.title,
          ));
        }
      }
      for (final artist in work.artists) {
        if (artist.pubkey != null && artist.pubkey != work.creatorPubKey) {
          credits.add((
            pubKey: artist.pubkey!,
            fallbackName: artist.name,
            workTitle: work.title,
          ));
        }
      }
    }

    // Garante lookup individual de perfis para autores de obras que não apareceram no limite acima.
    final knownPks = {for (final p in profiles) p.pubKey.toLowerCase()};
    final enrichedProfiles = List<UserProfileEntity>.of(profiles);
    for (final c in credits) {
      final pk = c.pubKey.toLowerCase();
      if (knownPks.add(pk)) {
        final p = store.getProfile(pk);
        if (p != null) enrichedProfiles.add(p);
      }
    }

    return buildCreatorSupportList(
      profiles: enrichedProfiles,
      workCredits: credits,
    );
  }

  void _openZapDialog(CreatorSupportItem creator) {
    final lud16 = creator.lud16;
    if (lud16 == null || lud16.isEmpty) return;
    showDialog<void>(
      context: context,
      builder: (_) => ZapDialog(
        recipientPubKey: creator.pubKey,
        recipientName: creator.displayName,
        lud16: lud16,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    final allCreators = _loadCreators();
    final lightningCount = allCreators
        .where((c) => c.hasLightningAddress)
        .length;

    final q = _query.trim().toLowerCase();
    final filtered = allCreators
        .where((creator) {
          if (_onlyWithLightning && !creator.hasLightningAddress) return false;
          if (q.isEmpty) return true;
          final hay = [
            creator.displayName,
            creator.nip05 ?? '',
            creator.lud16 ?? '',
            creator.featuredWorkTitle ?? '',
            creator.pubKey,
          ].join(' ').toLowerCase();
          return hay.contains(q);
        })
        .toList(growable: false);

    return Scaffold(
      appBar: AppBar(title: const Text('Apoiar Criadores (Zaps)')),
      body: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 720),
          child: ListView(
            padding: const EdgeInsets.all(16),
            children: [
              Card(
                color: cs.primaryContainer.withValues(alpha: 0.42),
                child: Padding(
                  padding: const EdgeInsets.all(16),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          const Icon(Icons.bolt_rounded, color: Colors.amber),
                          const SizedBox(width: 8),
                          Expanded(
                            child: Text(
                              'Zaps diretos via Lightning (NIP-57)',
                              style: theme.textTheme.titleMedium?.copyWith(
                                fontWeight: FontWeight.w800,
                              ),
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 6),
                      Text(
                        'Envie satoshis diretamente para autores, ilustradores e tradutores. '
                        '100% do valor vai para o endereço Lightning (lud16) do criador, sem taxas ou intermediários.',
                        style: theme.textTheme.bodySmall,
                      ),
                      const SizedBox(height: 10),
                      Wrap(
                        spacing: 8,
                        runSpacing: 6,
                        children: [
                          Chip(
                            avatar: const Icon(
                              Icons.bolt,
                              size: 16,
                              color: Colors.amber,
                            ),
                            label: Text('$lightningCount com Lightning'),
                            visualDensity: VisualDensity.compact,
                          ),
                          Chip(
                            avatar: Icon(
                              Icons.groups_outlined,
                              size: 16,
                              color: cs.primary,
                            ),
                            label: Text('${allCreators.length} criadores no catálogo'),
                            visualDensity: VisualDensity.compact,
                          ),
                        ],
                      ),
                    ],
                  ),
                ),
              ),
              const SizedBox(height: 14),
              TextField(
                controller: _searchController,
                onChanged: (v) => setState(() => _query = v),
                decoration: InputDecoration(
                  prefixIcon: const Icon(Icons.search),
                  hintText: 'Buscar criador, obra ou endereço Lightning...',
                  suffixIcon: _query.isNotEmpty
                      ? IconButton(
                          icon: const Icon(Icons.clear),
                          onPressed: () {
                            _searchController.clear();
                            setState(() => _query = '');
                          },
                        )
                      : null,
                  border: const OutlineInputBorder(),
                  isDense: true,
                ),
              ),
              const SizedBox(height: 10),
              Wrap(
                spacing: 8,
                children: [
                  FilterChip(
                    selected: _onlyWithLightning,
                    avatar: const Icon(
                      Icons.bolt,
                      size: 16,
                      color: Colors.amber,
                    ),
                    label: const Text('Com Lightning (Zap)'),
                    onSelected: (v) => setState(() => _onlyWithLightning = v),
                  ),
                  FilterChip(
                    selected: !_onlyWithLightning,
                    label: const Text('Todos os criadores'),
                    onSelected: (v) => setState(() => _onlyWithLightning = !v),
                  ),
                ],
              ),
              const SizedBox(height: 12),
              if (filtered.isEmpty)
                Card(
                  child: Padding(
                    padding: const EdgeInsets.all(24),
                    child: Column(
                      children: [
                        Icon(
                          Icons.bolt_outlined,
                          size: 40,
                          color: cs.onSurfaceVariant,
                        ),
                        const SizedBox(height: 8),
                        Text(
                          _onlyWithLightning && allCreators.isNotEmpty
                              ? 'Nenhum criador com endereço Lightning encontrado para este filtro.'
                              : 'Nenhum criador carregado ainda.',
                          textAlign: TextAlign.center,
                          style: theme.textTheme.titleSmall,
                        ),
                        const SizedBox(height: 6),
                        Text(
                          'Navegue pelo Explorar ou Feed para descobrir autores e carregar seus perfis NOSTR.',
                          textAlign: TextAlign.center,
                          style: theme.textTheme.bodySmall?.copyWith(
                            color: cs.onSurfaceVariant,
                          ),
                        ),
                        if (_onlyWithLightning && allCreators.isNotEmpty) ...[
                          const SizedBox(height: 12),
                          OutlinedButton(
                            onPressed: () =>
                                setState(() => _onlyWithLightning = false),
                            child: const Text('Ver todos os criadores'),
                          ),
                        ],
                      ],
                    ),
                  ),
                )
              else
                for (final creator in filtered)
                  Padding(
                    padding: const EdgeInsets.only(bottom: 10),
                    child: _CreatorZapCard(
                      creator: creator,
                      onOpenProfile: () {
                        Navigator.of(context).push(
                          MaterialPageRoute<void>(
                            builder: (_) =>
                                UserProfileScreen(pubKeyHex: creator.pubKey),
                          ),
                        );
                      },
                      onSendZap: creator.hasLightningAddress
                          ? () => _openZapDialog(creator)
                          : null,
                    ),
                  ),
            ],
          ),
        ),
      ),
    );
  }
}

class _CreatorZapCard extends StatelessWidget {
  final CreatorSupportItem creator;
  final VoidCallback onOpenProfile;
  final VoidCallback? onSendZap;

  const _CreatorZapCard({
    required this.creator,
    required this.onOpenProfile,
    required this.onSendZap,
  });

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    final initial = creator.displayName.trim().isNotEmpty
        ? creator.displayName.trim().characters.first.toUpperCase()
        : '?';

    return Card(
      child: InkWell(
        borderRadius: BorderRadius.circular(12),
        onTap: onOpenProfile,
        child: Padding(
          padding: const EdgeInsets.all(14),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              CircleAvatar(
                radius: 22,
                backgroundColor: cs.primaryContainer,
                backgroundImage:
                    creator.pictureUrl != null &&
                        NostrUrlValidator.isSafeHttpsUrl(creator.pictureUrl)
                    ? ResizeImage.resizeIfNeeded(
                        160,
                        null,
                        NetworkImage(creator.pictureUrl!),
                      )
                    : null,
                child:
                    creator.pictureUrl == null ||
                        !NostrUrlValidator.isSafeHttpsUrl(creator.pictureUrl)
                    ? Text(
                        initial,
                        style: TextStyle(
                          fontWeight: FontWeight.w700,
                          color: cs.onPrimaryContainer,
                        ),
                      )
                    : null,
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Flexible(
                          child: Text(
                            creator.displayName,
                            style: theme.textTheme.titleSmall?.copyWith(
                              fontWeight: FontWeight.w700,
                            ),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                          ),
                        ),
                        if (creator.isOfficialCurator) ...[
                          const SizedBox(width: 4),
                          Icon(
                            Icons.verified_rounded,
                            size: 16,
                            color: cs.primary,
                          ),
                        ],
                      ],
                    ),
                    if (creator.nip05 != null && creator.nip05!.isNotEmpty)
                      Text(
                        creator.nip05!,
                        style: theme.textTheme.bodySmall?.copyWith(
                          color: cs.primary,
                        ),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                    if (creator.worksCount > 0)
                      Padding(
                        padding: const EdgeInsets.only(top: 2),
                        child: Text(
                          creator.featuredWorkTitle != null
                              ? '${creator.worksCount} obra(s) • ${creator.featuredWorkTitle}'
                              : '${creator.worksCount} obra(s) no catálogo',
                          style: theme.textTheme.bodySmall?.copyWith(
                            color: cs.onSurfaceVariant,
                          ),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                    if (creator.hasLightningAddress)
                      Padding(
                        padding: const EdgeInsets.only(top: 4),
                        child: Row(
                          children: [
                            const Icon(
                              Icons.bolt,
                              size: 14,
                              color: Colors.amber,
                            ),
                            const SizedBox(width: 4),
                            Expanded(
                              child: Text(
                                creator.lud16!,
                                style: theme.textTheme.labelSmall,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                              ),
                            ),
                          ],
                        ),
                      ),
                  ],
                ),
              ),
              const SizedBox(width: 8),
              if (onSendZap != null)
                FilledButton.tonalIcon(
                  onPressed: onSendZap,
                  icon: const Icon(
                    Icons.bolt_rounded,
                    size: 18,
                    color: Colors.amber,
                  ),
                  label: const Text('Zap'),
                )
              else
                Chip(
                  label: const Text('Sem LN'),
                  visualDensity: VisualDensity.compact,
                ),
            ],
          ),
        ),
      ),
    );
  }
}
