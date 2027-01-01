import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/nostr/nostr_parsers.dart';
import '../../core/providers/network.dart';
import '../../core/routing/daostream_deep_link.dart';
import '../../data/repositories/video_repository.dart';
import '../../data/services/device_hardware_service.dart';
import '../../domain/entities/interaction.dart';
import '../../domain/entities/moderation.dart';
import '../../domain/entities/monetization.dart';
import '../../domain/entities/user_profile.dart';
import '../../domain/entities/video_post.dart';
import '../../domain/entities/work.dart';
import '../controllers/auth_controller.dart';
import '../controllers/feed_controller.dart';
import '../controllers/interaction_controller.dart';
import '../controllers/monetization_controller.dart';
import '../controllers/preferences_controller.dart';
import '../controllers/profile_controller.dart';
import '../controllers/video_feed_controller.dart';
import '../widgets/double_tap_heart_overlay.dart';
import '../widgets/native_ad_card.dart';
import '../widgets/report_content_sheet.dart';
import '../widgets/spoiler_shield.dart';
import '../widgets/video_player_card.dart';
import '../widgets/zap_dialog.dart';
import 'publish_video_screen.dart';
import 'user_profile_screen.dart';
import 'work_detail_screen.dart';

/// Feed vertical de Clipes / Reels (**NIP-71** `kind: 22` e `kind: 21`).
///
/// Mantém disciplina de memória passando `isActive: index == _currentPage` ao
/// [VideoPlayerCard], garantindo que apenas 1 vídeo por vez mantenha um
/// `VideoPlayerController` alocado.
class ReelsScreen extends ConsumerStatefulWidget {
  final String? initialVideoId;
  final List<VideoPostEntity>? overrideVideos;

  const ReelsScreen({
    super.key,
    this.initialVideoId,
    this.overrideVideos,
  });

  @override
  ConsumerState<ReelsScreen> createState() => _ReelsScreenState();
}

class _ReelsScreenState extends ConsumerState<ReelsScreen> {
  late final PageController _pageController;
  late final IDeviceHardwareService _deviceHardware;
  late int _currentPage;
  bool _appliedInitialJump = false;

  @override
  void initState() {
    super.initState();
    final initialIdx = _findInitialIndex(widget.overrideVideos);
    _currentPage = initialIdx;
    _pageController = PageController(initialPage: initialIdx);
    if (widget.overrideVideos != null) {
      _appliedInitialJump = true;
    }
    _deviceHardware = ref.read(deviceHardwareServiceProvider);
    unawaited(_deviceHardware.setKeepScreenOn(true));
    unawaited(_deviceHardware.setImmersiveFullscreen(true));
  }

  int _findInitialIndex(List<VideoPostEntity>? list) {
    final targetId = widget.initialVideoId?.trim().toLowerCase();
    if (targetId == null || targetId.isEmpty || list == null || list.isEmpty) {
      return 0;
    }
    final idx = list.indexWhere((v) => v.id.toLowerCase() == targetId);
    return idx >= 0 ? idx : 0;
  }

  @override
  void dispose() {
    unawaited(_deviceHardware.setKeepScreenOn(false));
    unawaited(_deviceHardware.setImmersiveFullscreen(false));
    _pageController.dispose();
    super.dispose();
  }

  List<_ReelSlot> _buildSlots(
    List<VideoPostEntity> videos,
    MonetizationState monetization,
  ) {
    final slots = <_ReelSlot>[];
    final ads = monetization.shouldShowAds
        ? monetization.adsFor(AdPlacement.feedInline)
        : const <NativeAdItem>[];
    var adCounter = 0;

    for (var i = 0; i < videos.length; i++) {
      slots.add(_ReelSlot.video(videos[i]));
      // Insere slide patrocinado discreto apenas a cada 8 clipes para contas Free.
      if (ads.isNotEmpty && (i + 1) % 8 == 0) {
        slots.add(_ReelSlot.ad(ads[adCounter % ads.length]));
        adCounter++;
      }
    }
    return slots;
  }

  @override
  Widget build(BuildContext context) {
    final videosAsync = widget.overrideVideos != null
        ? AsyncData<List<VideoPostEntity>>(widget.overrideVideos!)
        : ref.watch(videoFeedProvider);
    final monetization = ref.watch(monetizationControllerProvider);
    final autoplayMode = ref.watch(
      appPreferencesProvider.select((p) => p.videoAutoplayMode),
    );
    final isMuted = ref.watch(reelsAudioMutedProvider);

    return Scaffold(
      backgroundColor: Colors.black,
      extendBodyBehindAppBar: true,
      appBar: AppBar(
        backgroundColor: Colors.transparent,
        foregroundColor: Colors.white,
        elevation: 0,
        title: const Text(
          'Clipes',
          style: TextStyle(fontWeight: FontWeight.w800),
        ),
        actions: [
          IconButton(
            tooltip: 'Atualizar clipes',
            icon: const Icon(Icons.refresh_rounded),
            onPressed: () => ref.read(videoFeedProvider.notifier).refresh(),
          ),
          Padding(
            padding: const EdgeInsets.only(right: 8),
            child: FilledButton.tonalIcon(
              onPressed: () {
                Navigator.of(context).push(
                  MaterialPageRoute<void>(
                    builder: (_) => const PublishVideoScreen(),
                  ),
                );
              },
              icon: const Icon(Icons.video_call_outlined, size: 18),
              label: const Text('Publicar'),
              style: FilledButton.styleFrom(
                visualDensity: VisualDensity.compact,
              ),
            ),
          ),
        ],
      ),
      body: videosAsync.when(
        loading: () => const Center(
          child: CircularProgressIndicator(color: Colors.white),
        ),
        error: (err, _) => Center(
          child: Padding(
            padding: const EdgeInsets.all(24),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                const Icon(
                  Icons.videocam_off_outlined,
                  color: Colors.white70,
                  size: 48,
                ),
                const SizedBox(height: 12),
                Text(
                  'Erro ao carregar clipes: $err',
                  style: const TextStyle(color: Colors.white),
                  textAlign: TextAlign.center,
                ),
                const SizedBox(height: 14),
                FilledButton.icon(
                  onPressed: () => ref.invalidate(videoFeedProvider),
                  icon: const Icon(Icons.refresh),
                  label: const Text('Tentar novamente'),
                ),
              ],
            ),
          ),
        ),
        data: (videos) {
          if (videos.isEmpty) {
            return Center(
              child: Padding(
                padding: const EdgeInsets.all(28),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    const Icon(
                      Icons.movie_filter_outlined,
                      color: Colors.white54,
                      size: 56,
                    ),
                    const SizedBox(height: 14),
                    const Text(
                      'Nenhum clipe encontrado ainda',
                      style: TextStyle(
                        color: Colors.white,
                        fontSize: 18,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                    const SizedBox(height: 6),
                    const Text(
                      'Seja o primeiro a publicar um clipe ou review de mangá/anime via NIP-71!',
                      style: TextStyle(color: Colors.white70),
                      textAlign: TextAlign.center,
                    ),
                    const SizedBox(height: 18),
                    FilledButton.icon(
                      onPressed: () {
                        Navigator.of(context).push(
                          MaterialPageRoute<void>(
                            builder: (_) => const PublishVideoScreen(),
                          ),
                        );
                      },
                      icon: const Icon(Icons.video_call_outlined),
                      label: const Text('Publicar primeiro clipe'),
                    ),
                  ],
                ),
              ),
            );
          }

          final slots = _buildSlots(videos, monetization);
          if (!_appliedInitialJump && widget.initialVideoId != null) {
            final idx = slots.indexWhere(
              (s) =>
                  s.video != null &&
                  s.video!.id.toLowerCase() ==
                      widget.initialVideoId!.trim().toLowerCase(),
            );
            _appliedInitialJump = true;
            if (idx > 0) {
              WidgetsBinding.instance.addPostFrameCallback((_) {
                if (mounted && _pageController.hasClients) {
                  _pageController.jumpToPage(idx);
                  setState(() => _currentPage = idx);
                }
              });
            }
          }
          return PageView.builder(
            controller: _pageController,
            scrollDirection: Axis.vertical,
            itemCount: slots.length,
            onPageChanged: (index) => setState(() => _currentPage = index),
            itemBuilder: (context, index) {
              final slot = slots[index];
              if (slot.ad != null) {
                return Center(
                  child: Padding(
                    padding: const EdgeInsets.all(20),
                    child: ConstrainedBox(
                      constraints: const BoxConstraints(maxWidth: 440),
                      child: NativeAdCard(ad: slot.ad!),
                    ),
                  ),
                );
              }
              return _ReelVideoPage(
                key: ValueKey(slot.video!.id),
                video: slot.video!,
                isActive: index == _currentPage,
                autoPlay: autoplayMode != 'off',
                muted: isMuted,
              );
            },
          );
        },
      ),
    );
  }
}

class _ReelSlot {
  final VideoPostEntity? video;
  final NativeAdItem? ad;

  const _ReelSlot.video(this.video) : ad = null;
  const _ReelSlot.ad(this.ad) : video = null;
}

class _ReelVideoPage extends ConsumerStatefulWidget {
  final VideoPostEntity video;
  final bool isActive;
  final bool autoPlay;
  final bool muted;

  const _ReelVideoPage({
    super.key,
    required this.video,
    required this.isActive,
    required this.autoPlay,
    required this.muted,
  });

  @override
  ConsumerState<_ReelVideoPage> createState() => _ReelVideoPageState();
}

class _ReelVideoPageState extends ConsumerState<_ReelVideoPage> {
  bool _liked = false;
  bool _reposted = false;
  bool _busy = false;

  Future<void> _handleLike(bool alreadyLiked) async {
    if (_busy || alreadyLiked) return;
    final session = await ref.read(authControllerProvider.future);
    if (!mounted) return;
    if (!session.isAuthenticated || session.signer == null) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Entre com uma conta NOSTR na aba Perfil para curtir.'),
        ),
      );
      return;
    }

    setState(() {
      _liked = true;
      _busy = true;
    });
    try {
      await ref.read(interactionRepositoryProvider).publishReaction(
        targetEventId: widget.video.id,
        targetPubKey: widget.video.authorPubKey,
        targetKind: widget.video.kind,
        signer: session.signer!,
      );
    } catch (e) {
      if (mounted) {
        setState(() => _liked = false);
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(SnackBar(content: Text('Erro ao curtir: $e')));
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _handleRepost(bool alreadyReposted) async {
    if (_busy || alreadyReposted) return;
    final session = await ref.read(authControllerProvider.future);
    if (!mounted) return;
    if (!session.isAuthenticated || session.signer == null) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text(
            'Entre com uma conta NOSTR na aba Perfil para repostar.',
          ),
        ),
      );
      return;
    }

    setState(() {
      _reposted = true;
      _busy = true;
    });
    try {
      await ref.read(interactionRepositoryProvider).publishRepost(
        targetEventId: widget.video.id,
        targetPubKey: widget.video.authorPubKey,
        targetKind: widget.video.kind,
        signer: session.signer!,
      );
    } catch (e) {
      if (mounted) {
        setState(() => _reposted = false);
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(SnackBar(content: Text('Erro ao repostar: $e')));
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  void _handleZap(UserProfileEntity? profile, String authorLabel) {
    final lud16 = profile?.lud16;
    if (lud16 == null || lud16.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Este autor não configurou endereço Lightning (lud16).'),
        ),
      );
      return;
    }
    showDialog<void>(
      context: context,
      builder: (_) => ZapDialog(
        recipientPubKey: widget.video.authorPubKey,
        recipientName: authorLabel,
        lud16: lud16,
        targetEventId: widget.video.id,
        targetAddress: widget.video.referencedWorkCoordinate,
      ),
    );
  }

  Future<void> _handleReport() async {
    final result = await showReportContentSheet(
      context,
      targetLabel: 'vídeo',
      targetPubKey: widget.video.authorPubKey,
      targetEventId: widget.video.id,
    );
    if (result == null || !mounted) return;
    if (result.alsoMuteAuthor) {
      ref
          .read(mutedPubKeysProvider.notifier)
          .mutePubKey(widget.video.authorPubKey);
      final session = ref.read(authControllerProvider).value;
      if (session != null && session.isAuthenticated && session.signer != null) {
        try {
          await ref.read(libraryRepositoryProvider).saveMuteList(
            muteList: MuteListEntity(
              ownerPubKey: session.pubKeyHex!,
              mutedPubKeys: ref.read(mutedPubKeysProvider),
              mutedWords: ref.read(appPreferencesProvider).mutedWords,
              updatedAt: DateTime.now().toUtc(),
            ),
            signer: session.signer!,
          );
        } catch (e) {
          ref.read(appLoggerProvider).warning(
            'ReelsScreen',
            'Falha ao sincronizar lista de silenciados (NIP-51)',
            error: e,
          );
        }
      }
    }
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(
          'Denúncia NIP-56 (${result.category.wireValue}) enviada aos relays.',
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final video = widget.video;
    final profile = ref.watch(profileByPubKeyProvider(video.authorPubKey)).value;
    final summary =
        ref.watch(postInteractionSummaryProvider(video.id)).value ??
        const InteractionSummary();
    final isLiked = _liked || summary.likedByCurrentUser;
    final isReposted = _reposted || summary.repostedByCurrentUser;
    final likesCount =
        summary.likesCount + (_liked && !summary.likedByCurrentUser ? 1 : 0);
    final repostsCount =
        summary.repostsCount +
        (_reposted && !summary.repostedByCurrentUser ? 1 : 0);

    final referencedCoord = video.referencedWorkCoordinate;
    final resolvedWork = referencedCoord != null
        ? ref.watch(workByCoordinateProvider(referencedCoord)).value
        : null;

    final shortNpub = Nip19Helper.formatShortPubKey(video.authorPubKey);
    final authorLabel =
        profile?.preferredName.isNotEmpty == true &&
            profile!.preferredName != video.authorPubKey
        ? profile.preferredName
        : shortNpub;

    final player = DoubleTapHeartOverlay(
      onDoubleTap: () => _handleLike(isLiked),
      child: VideoPlayerCard(
        videoUrl: video.videoUrl,
        posterUrl: video.posterUrl,
        durationLabel: video.formattedDuration,
        isActive: widget.isActive,
        autoPlay: widget.autoPlay,
        muted: widget.muted,
        showCompactControls: false,
        onToggleMute: () => ref.read(reelsAudioMutedProvider.notifier).toggle(),
      ),
    );

    return Stack(
      fit: StackFit.expand,
      children: [
        if (video.hasSpoilerWarning)
          Center(
            child: Padding(
              padding: const EdgeInsets.all(24),
              child: SpoilerShield(
                warning: video.spoilerWarning!,
                child: SizedBox.expand(child: player),
              ),
            ),
          )
        else
          player,

        // Bottom readability scrim
        const Positioned(
          left: 0,
          right: 0,
          bottom: 0,
          height: 240,
          child: IgnorePointer(
            child: DecoratedBox(
              decoration: BoxDecoration(
                gradient: LinearGradient(
                  begin: Alignment.topCenter,
                  end: Alignment.bottomCenter,
                  colors: [Colors.transparent, Colors.black87],
                ),
              ),
            ),
          ),
        ),

        // Right vertical interaction rail
        Positioned(
          right: 12,
          bottom: 36,
          child: SafeArea(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                _ReelRailAction(
                  tooltip: 'Curtir (NIP-25)',
                  icon: isLiked
                      ? Icons.favorite_rounded
                      : Icons.favorite_border_rounded,
                  color: isLiked ? Colors.redAccent : Colors.white,
                  label: likesCount > 0 ? '$likesCount' : 'Curtir',
                  onTap: () => _handleLike(isLiked),
                ),
                const SizedBox(height: 14),
                _ReelRailAction(
                  tooltip: 'Comentários (NIP-22)',
                  icon: Icons.chat_bubble_outline_rounded,
                  color: Colors.white,
                  label: 'Comentar',
                  onTap: () {
                    showModalBottomSheet<void>(
                      context: context,
                      isScrollControlled: true,
                      showDragHandle: true,
                      builder: (_) => _VideoCommentsSheet(video: video),
                    );
                  },
                ),
                const SizedBox(height: 14),
                _ReelRailAction(
                  tooltip: 'Repostar (NIP-18)',
                  icon: Icons.repeat_rounded,
                  color: isReposted ? Colors.lightGreenAccent : Colors.white,
                  label: repostsCount > 0 ? '$repostsCount' : 'Repostar',
                  onTap: () => _handleRepost(isReposted),
                ),
                const SizedBox(height: 14),
                _ReelRailAction(
                  tooltip: 'Enviar Zap (NIP-57)',
                  icon: Icons.bolt_rounded,
                  color: Colors.amberAccent,
                  label: summary.zapsSatsTotal > 0
                      ? '${summary.zapsSatsTotal}'
                      : 'Zap',
                  onTap: () => _handleZap(profile, authorLabel),
                ),
                const SizedBox(height: 14),
                _ReelRailAction(
                  tooltip: widget.muted ? 'Ativar áudio' : 'Silenciar áudio',
                  icon: widget.muted
                      ? Icons.volume_off_rounded
                      : Icons.volume_up_rounded,
                  color: Colors.white,
                  label: widget.muted ? 'Mudo' : 'Áudio',
                  onTap: () =>
                      ref.read(reelsAudioMutedProvider.notifier).toggle(),
                ),
                const SizedBox(height: 14),
                _ReelRailAction(
                  tooltip: 'Compartilhar vídeo',
                  icon: Icons.share_outlined,
                  color: Colors.white,
                  label: 'Enviar',
                  onTap: () async {
                    final deepLink = DaoStreamDeepLink.buildClipUri(video.id);
                    final openedNative = await ref
                        .read(deviceHardwareServiceProvider)
                        .shareText(
                          text:
                              '${video.title} — por $authorLabel no DaoStream\n$deepLink\n${video.videoUrl}',
                          subject: video.title,
                        );
                    if (!openedNative && context.mounted) {
                      ScaffoldMessenger.of(context).showSnackBar(
                        const SnackBar(
                          content: Text(
                            'Link do clipe copiado para compartilhar.',
                          ),
                        ),
                      );
                    }
                  },
                ),
                const SizedBox(height: 14),
                _ReelRailAction(
                  tooltip: 'Denunciar vídeo (NIP-56)',
                  icon: Icons.flag_outlined,
                  color: Colors.white70,
                  label: 'Denunciar',
                  onTap: _handleReport,
                ),
              ],
            ),
          ),
        ),

        // Bottom-left metadata overlay
        Positioned(
          left: 16,
          right: 84,
          bottom: 28,
          child: SafeArea(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                InkWell(
                  onTap: () {
                    Navigator.of(context).push(
                      MaterialPageRoute<void>(
                        builder: (_) =>
                            UserProfileScreen(pubKeyHex: video.authorPubKey),
                      ),
                    );
                  },
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      CircleAvatar(
                        radius: 15,
                        backgroundColor: Colors.white24,
                        foregroundImage: profile?.pictureUrl != null
                            ? ResizeImage.resizeIfNeeded(
                                128,
                                null,
                                NetworkImage(profile!.pictureUrl!),
                              )
                            : null,
                        child: Text(
                          authorLabel.isNotEmpty
                              ? authorLabel.characters.first.toUpperCase()
                              : '?',
                          style: const TextStyle(
                            color: Colors.white,
                            fontSize: 12,
                          ),
                        ),
                      ),
                      const SizedBox(width: 8),
                      Flexible(
                        child: Text(
                          authorLabel,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(
                            color: Colors.white,
                            fontWeight: FontWeight.w700,
                            fontSize: 14,
                          ),
                        ),
                      ),
                      if (video.formattedDuration.isNotEmpty) ...[
                        const SizedBox(width: 8),
                        Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 6,
                            vertical: 2,
                          ),
                          decoration: BoxDecoration(
                            color: Colors.white24,
                            borderRadius: BorderRadius.circular(6),
                          ),
                          child: Text(
                            video.formattedDuration,
                            style: const TextStyle(
                              color: Colors.white,
                              fontSize: 10,
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                        ),
                      ],
                    ],
                  ),
                ),
                const SizedBox(height: 8),
                Text(
                  video.title,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    color: Colors.white,
                    fontWeight: FontWeight.w800,
                    fontSize: 15,
                  ),
                ),
                if (video.description.isNotEmpty) ...[
                  const SizedBox(height: 4),
                  Text(
                    video.description,
                    maxLines: 3,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                      color: Colors.white70,
                      fontSize: 13,
                    ),
                  ),
                ],
                if (referencedCoord != null) ...[
                  const SizedBox(height: 8),
                  ActionChip(
                    avatar: const Icon(Icons.auto_stories_outlined, size: 15),
                    label: Text(
                      'Obra: ${resolvedWork?.title ?? referencedCoord.identifier}',
                      overflow: TextOverflow.ellipsis,
                    ),
                    visualDensity: VisualDensity.compact,
                    onPressed: () {
                      final targetWork =
                          resolvedWork ??
                          WorkEntity(
                            id: referencedCoord.identifier,
                            coordinate: referencedCoord,
                            creatorPubKey: referencedCoord.pubkey,
                            title: referencedCoord.identifier,
                            updatedAt: video.createdAt,
                          );
                      Navigator.of(context).push(
                        MaterialPageRoute<void>(
                          builder: (_) => WorkDetailScreen(work: targetWork),
                        ),
                      );
                    },
                  ),
                ],
                if (video.tags.isNotEmpty) ...[
                  const SizedBox(height: 6),
                  Wrap(
                    spacing: 8,
                    runSpacing: 4,
                    children: video.tags
                        .take(5)
                        .map(
                          (t) => Text(
                            '#${t.name}',
                            style: const TextStyle(
                              color: Colors.lightBlueAccent,
                              fontSize: 12,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                        )
                        .toList(growable: false),
                  ),
                ],
              ],
            ),
          ),
        ),
      ],
    );
  }
}

class _ReelRailAction extends StatelessWidget {
  final String tooltip;
  final IconData icon;
  final Color color;
  final String label;
  final VoidCallback onTap;

  const _ReelRailAction({
    required this.tooltip,
    required this.icon,
    required this.color,
    required this.label,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return Tooltip(
      message: tooltip,
      child: InkWell(
        borderRadius: BorderRadius.circular(24),
        onTap: onTap,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Container(
              padding: const EdgeInsets.all(8),
              decoration: BoxDecoration(
                color: Colors.black.withValues(alpha: 0.42),
                shape: BoxShape.circle,
              ),
              child: Icon(icon, color: color, size: 24),
            ),
            const SizedBox(height: 3),
            Text(
              label,
              style: const TextStyle(
                color: Colors.white,
                fontSize: 11,
                fontWeight: FontWeight.w600,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// Gaveta de comentários **NIP-22 (`kind: 1111`)** exibida sobre o vídeo no Reels.
class _VideoCommentsSheet extends ConsumerStatefulWidget {
  final VideoPostEntity video;

  const _VideoCommentsSheet({required this.video});

  @override
  ConsumerState<_VideoCommentsSheet> createState() =>
      _VideoCommentsSheetState();
}

class _VideoCommentsSheetState extends ConsumerState<_VideoCommentsSheet> {
  final _inputController = TextEditingController();
  final List<VideoCommentEntity> _localPosted = <VideoCommentEntity>[];
  bool _sending = false;

  @override
  void dispose() {
    _inputController.dispose();
    super.dispose();
  }

  Future<void> _sendComment() async {
    final text = _inputController.text.trim();
    if (text.isEmpty || _sending) return;

    final session = await ref.read(authControllerProvider.future);
    if (!mounted) return;
    if (!session.isAuthenticated || session.signer == null) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text(
            'Conecte sua identidade NOSTR na aba Perfil para comentar.',
          ),
        ),
      );
      return;
    }

    setState(() => _sending = true);
    try {
      final created = await ref
          .read(videoRepositoryProvider)
          .publishVideoComment(
            video: widget.video,
            content: text,
            signer: session.signer!,
          );
      if (!mounted) return;
      _inputController.clear();
      setState(() => _localPosted.add(created));
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Erro ao publicar comentário NIP-22: $e')),
      );
    } finally {
      if (mounted) setState(() => _sending = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final commentsAsync = ref.watch(videoCommentsProvider(widget.video.id));
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    final bottomInset = MediaQuery.of(context).viewInsets.bottom;

    final remoteList = commentsAsync.value ?? const <VideoCommentEntity>[];
    final mergedById = <String, VideoCommentEntity>{
      for (final c in remoteList) c.id: c,
      for (final c in _localPosted) c.id: c,
    };
    final comments = mergedById.values.toList()
      ..sort((a, b) => a.createdAt.compareTo(b.createdAt));

    return Padding(
      padding: EdgeInsets.only(bottom: bottomInset),
      child: SizedBox(
        height: MediaQuery.sizeOf(context).height * 0.62,
        child: Column(
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 0, 16, 10),
              child: Row(
                children: [
                  const Icon(Icons.chat_bubble_outline_rounded, size: 18),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      'Comentários (${comments.length})',
                      style: theme.textTheme.titleMedium?.copyWith(
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  ),
                ],
              ),
            ),
            const Divider(height: 1),
            Expanded(
              child: commentsAsync.isLoading && comments.isEmpty
                  ? const Center(child: CircularProgressIndicator())
                  : comments.isEmpty
                  ? Center(
                      child: Padding(
                        padding: const EdgeInsets.all(24),
                        child: Text(
                          'Nenhum comentário ainda. Seja o primeiro a comentar neste clipe!',
                          textAlign: TextAlign.center,
                          style: theme.textTheme.bodyMedium?.copyWith(
                            color: cs.onSurfaceVariant,
                          ),
                        ),
                      ),
                    )
                  : ListView.separated(
                      padding: const EdgeInsets.all(14),
                      itemCount: comments.length,
                      separatorBuilder: (_, _) => const SizedBox(height: 10),
                      itemBuilder: (context, index) {
                        final item = comments[index];
                        final author = ref
                            .watch(profileByPubKeyProvider(item.authorPubKey))
                            .value;
                        final name =
                            author?.preferredName.isNotEmpty == true &&
                                author!.preferredName != item.authorPubKey
                            ? author.preferredName
                            : Nip19Helper.formatShortPubKey(item.authorPubKey);
                        return Row(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            CircleAvatar(
                              radius: 15,
                              backgroundColor: cs.primaryContainer,
                              foregroundImage: author?.pictureUrl != null
                                  ? ResizeImage.resizeIfNeeded(
                                      128,
                                      null,
                                      NetworkImage(author!.pictureUrl!),
                                    )
                                  : null,
                              child: Text(
                                name.isNotEmpty
                                    ? name.characters.first.toUpperCase()
                                    : '?',
                                style: theme.textTheme.labelSmall,
                              ),
                            ),
                            const SizedBox(width: 10),
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text(
                                    name,
                                    style: theme.textTheme.labelMedium?.copyWith(
                                      fontWeight: FontWeight.w700,
                                    ),
                                  ),
                                  const SizedBox(height: 2),
                                  Text(
                                    item.content,
                                    style: theme.textTheme.bodyMedium,
                                  ),
                                ],
                              ),
                            ),
                          ],
                        );
                      },
                    ),
            ),
            const Divider(height: 1),
            SafeArea(
              top: false,
              child: Padding(
                padding: const EdgeInsets.fromLTRB(12, 8, 12, 10),
                child: Row(
                  children: [
                    Expanded(
                      child: TextField(
                        controller: _inputController,
                        enabled: !_sending,
                        textInputAction: TextInputAction.send,
                        onSubmitted: (_) => _sendComment(),
                        decoration: const InputDecoration(
                          hintText: 'Escreva um comentário (NIP-22)...',
                          border: OutlineInputBorder(),
                          isDense: true,
                        ),
                      ),
                    ),
                    const SizedBox(width: 8),
                    IconButton.filled(
                      tooltip: 'Enviar comentário',
                      onPressed: _sending ? null : _sendComment,
                      icon: _sending
                          ? const SizedBox(
                              width: 16,
                              height: 16,
                              child: CircularProgressIndicator(strokeWidth: 2),
                            )
                          : const Icon(Icons.send_rounded, size: 18),
                    ),
                  ],
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
