import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:video_player/video_player.dart';

import '../../core/providers/network.dart';
import '../../data/services/external_url_launcher.dart';

/// Indica se a plataforma atual suporta o decodificador inline do `video_player`
/// (Android, iOS, macOS e Web). Em Windows/Linux usamos fallback seguro com
/// poster + botão para abrir no player do sistema sem travar a UI.
bool get isInlineVideoPlayerSupported =>
    kIsWeb ||
    defaultTargetPlatform == TargetPlatform.android ||
    defaultTargetPlatform == TargetPlatform.iOS ||
    defaultTargetPlatform == TargetPlatform.macOS;

/// Provider substituível em testes de widget para evitar invocar platform channels.
final videoPlayerInlineSupportedProvider = Provider<bool>(
  (ref) => isInlineVideoPlayerSupported,
);

/// Player de vídeo multiplataforma com disciplina estrita de memória:
/// - Inicializa `VideoPlayerController` **somente** quando `isActive == true`
///   e (`autoPlay == true` ou o usuário tocou em Play);
/// - Faz `dispose()` imediato assim que `isActive` passa a `false` ou o widget
///   sai da árvore, garantindo no máximo 1 decodificador ativo no feed Reels;
/// - Em plataformas sem plugin nativo (Windows/Linux) ou em caso de falha de
///   codec/rede, exibe poster + botão "Abrir vídeo".
class VideoPlayerCard extends ConsumerStatefulWidget {
  final String videoUrl;
  final String? posterUrl;
  final String? durationLabel;
  final bool isActive;
  final bool autoPlay;
  final bool muted;
  final bool looping;
  final double? aspectRatio;
  final VoidCallback? onToggleMute;
  final bool showCompactControls;

  const VideoPlayerCard({
    super.key,
    required this.videoUrl,
    this.posterUrl,
    this.durationLabel,
    this.isActive = false,
    this.autoPlay = false,
    this.muted = false,
    this.looping = true,
    this.aspectRatio,
    this.onToggleMute,
    this.showCompactControls = true,
  });

  @override
  ConsumerState<VideoPlayerCard> createState() => _VideoPlayerCardState();
}

class _VideoPlayerCardState extends ConsumerState<VideoPlayerCard> {
  VideoPlayerController? _controller;
  bool _initializing = false;
  bool _initialized = false;
  bool _failed = false;
  bool _userRequestedPlay = false;
  bool _localMuted = false;

  bool get _effectiveMuted =>
      widget.onToggleMute != null ? widget.muted : _localMuted;

  @override
  void initState() {
    super.initState();
    _localMuted = widget.muted;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _syncPlaybackLifecycle();
    });
  }

  @override
  void didUpdateWidget(covariant VideoPlayerCard oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.videoUrl != widget.videoUrl) {
      _disposeController();
      _failed = false;
      _userRequestedPlay = false;
      _syncPlaybackLifecycle();
      return;
    }

    if (oldWidget.isActive != widget.isActive ||
        oldWidget.autoPlay != widget.autoPlay) {
      if (!widget.isActive) {
        _userRequestedPlay = false;
        _disposeController();
      } else {
        _syncPlaybackLifecycle();
      }
    }

    if (oldWidget.muted != widget.muted) {
      _localMuted = widget.muted;
      _controller?.setVolume(_effectiveMuted ? 0.0 : 1.0);
    }
  }

  @override
  void dispose() {
    _disposeController(notify: false);
    super.dispose();
  }

  void _syncPlaybackLifecycle() {
    final inlineSupported = ref.read(videoPlayerInlineSupportedProvider);
    if (!inlineSupported || !widget.isActive) {
      _disposeController();
      return;
    }
    if (widget.autoPlay || _userRequestedPlay) {
      if (_controller == null && !_initializing && !_failed) {
        unawaited(_initController());
      } else if (_initialized && _controller != null) {
        unawaited(_controller!.setVolume(_effectiveMuted ? 0.0 : 1.0));
        if (!_controller!.value.isPlaying) {
          unawaited(_controller!.play());
        }
      }
    }
  }

  Future<void> _initController() async {
    if (_initializing || _controller != null) return;
    final uri = Uri.tryParse(widget.videoUrl);
    if (uri == null || uri.scheme != 'https') {
      if (mounted) setState(() => _failed = true);
      return;
    }

    setState(() {
      _initializing = true;
      _failed = false;
    });

    VideoPlayerController? created;
    try {
      created = VideoPlayerController.networkUrl(uri);
      await created.initialize();
      await created.setLooping(widget.looping);
      await created.setVolume(_effectiveMuted ? 0.0 : 1.0);

      if (!mounted || !widget.isActive) {
        await created.dispose();
        return;
      }

      _controller = created;
      _controller!.addListener(_onControllerTick);
      await _controller!.play();
      if (mounted) {
        setState(() {
          _initialized = true;
          _initializing = false;
        });
      }
    } catch (e) {
      ref.read(appLoggerProvider).warning(
        'VideoPlayerCard',
        'Falha ao inicializar player de vídeo',
        error: e,
      );
      try {
        await created?.dispose();
      } catch (disposeError) {
        ref.read(appLoggerProvider).warning(
          'VideoPlayerCard',
          'Falha ao descartar controller após erro de inicialização',
          error: disposeError,
        );
      }
      if (mounted) {
        setState(() {
          _controller = null;
          _initialized = false;
          _initializing = false;
          _failed = true;
        });
      }
    }
  }

  void _onControllerTick() {
    if (!mounted) return;
    final c = _controller;
    if (c == null) return;
    if (c.value.hasError && !_failed) {
      setState(() => _failed = true);
      return;
    }
    setState(() {});
  }

  void _disposeController({bool notify = true}) {
    final c = _controller;
    _controller = null;
    _initialized = false;
    _initializing = false;
    if (c != null) {
      c.removeListener(_onControllerTick);
      unawaited(c.dispose());
    }
    if (notify && mounted) {
      setState(() {});
    }
  }

  void _togglePlayPause() {
    final inlineSupported = ref.read(videoPlayerInlineSupportedProvider);
    if (!inlineSupported || _failed) {
      unawaited(_openExternal());
      return;
    }

    if (_controller == null) {
      setState(() => _userRequestedPlay = true);
      unawaited(_initController());
      return;
    }

    if (_controller!.value.isPlaying) {
      unawaited(_controller!.pause());
    } else {
      unawaited(_controller!.play());
    }
    setState(() {});
  }

  void _handleMuteToggle() {
    if (widget.onToggleMute != null) {
      widget.onToggleMute!();
      return;
    }
    setState(() => _localMuted = !_localMuted);
    _controller?.setVolume(_effectiveMuted ? 0.0 : 1.0);
  }

  Future<void> _openExternal() async {
    await ref.read(safeUrlLauncherProvider)(widget.videoUrl);
  }

  @override
  Widget build(BuildContext context) {
    final inlineSupported = ref.watch(videoPlayerInlineSupportedProvider);
    final cs = Theme.of(context).colorScheme;

    final content = GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: _togglePlayPause,
      child: ColoredBox(
        color: Colors.black,
        child: Stack(
          fit: StackFit.expand,
          children: [
            if (_initialized && _controller != null)
              Center(
                child: AspectRatio(
                  aspectRatio: _controller!.value.aspectRatio > 0
                      ? _controller!.value.aspectRatio
                      : (widget.aspectRatio ?? 9 / 16),
                  child: VideoPlayer(_controller!),
                ),
              )
            else
              _PosterBackdrop(posterUrl: widget.posterUrl),

            // Buffering / initializing indicator
            if (_initializing ||
                (_initialized &&
                    _controller != null &&
                    _controller!.value.isBuffering))
              const Center(
                child: CircularProgressIndicator(color: Colors.white),
              ),

            // Play button overlay when paused or awaiting tap
            if (inlineSupported &&
                !_failed &&
                !_initializing &&
                (!_initialized ||
                    (_controller != null && !_controller!.value.isPlaying)))
              Center(
                child: Container(
                  padding: const EdgeInsets.all(14),
                  decoration: BoxDecoration(
                    color: Colors.black.withValues(alpha: 0.55),
                    shape: BoxShape.circle,
                  ),
                  child: const Icon(
                    Icons.play_arrow_rounded,
                    color: Colors.white,
                    size: 40,
                  ),
                ),
              ),

            // Desktop / unsupported / codec failure fallback
            if (!inlineSupported || _failed)
              Center(
                child: Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 14,
                    vertical: 10,
                  ),
                  decoration: BoxDecoration(
                    color: Colors.black.withValues(alpha: 0.68),
                    borderRadius: BorderRadius.circular(14),
                    border: Border.all(
                      color: Colors.white.withValues(alpha: 0.18),
                    ),
                  ),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      const Icon(
                        Icons.play_circle_outline_rounded,
                        color: Colors.white,
                        size: 36,
                      ),
                      const SizedBox(height: 6),
                      Text(
                        _failed
                            ? 'Não foi possível reproduzir aqui'
                            : 'Player nativo disponível no mobile/web',
                        style: const TextStyle(
                          color: Colors.white70,
                          fontSize: 12,
                        ),
                        textAlign: TextAlign.center,
                      ),
                      const SizedBox(height: 8),
                      FilledButton.tonalIcon(
                        onPressed: _openExternal,
                        icon: const Icon(Icons.open_in_new, size: 16),
                        label: const Text('Abrir vídeo'),
                        style: FilledButton.styleFrom(
                          visualDensity: VisualDensity.compact,
                        ),
                      ),
                    ],
                  ),
                ),
              ),

            // Top-right duration badge + compact mute button
            if (widget.showCompactControls)
              Positioned(
                top: 8,
                right: 8,
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    if (widget.durationLabel != null &&
                        widget.durationLabel!.isNotEmpty)
                      Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 7,
                          vertical: 3,
                        ),
                        decoration: BoxDecoration(
                          color: Colors.black54,
                          borderRadius: BorderRadius.circular(8),
                        ),
                        child: Text(
                          widget.durationLabel!,
                          style: const TextStyle(
                            color: Colors.white,
                            fontSize: 11,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                      ),
                    if (_initialized) ...[
                      const SizedBox(width: 6),
                      Material(
                        color: Colors.black54,
                        shape: const CircleBorder(),
                        child: InkWell(
                          customBorder: const CircleBorder(),
                          onTap: _handleMuteToggle,
                          child: Padding(
                            padding: const EdgeInsets.all(6),
                            child: Icon(
                              _effectiveMuted
                                  ? Icons.volume_off_rounded
                                  : Icons.volume_up_rounded,
                              color: Colors.white,
                              size: 16,
                            ),
                          ),
                        ),
                      ),
                    ],
                  ],
                ),
              ),

            // Bottom progress indicator
            if (_initialized && _controller != null)
              Positioned(
                left: 0,
                right: 0,
                bottom: 0,
                child: VideoProgressIndicator(
                  _controller!,
                  allowScrubbing: true,
                  padding: const EdgeInsets.symmetric(vertical: 2),
                  colors: VideoProgressColors(
                    playedColor: cs.primary,
                    bufferedColor: Colors.white38,
                    backgroundColor: Colors.white12,
                  ),
                ),
              ),
          ],
        ),
      ),
    );

    if (widget.aspectRatio != null) {
      return ClipRRect(
        borderRadius: BorderRadius.circular(12),
        child: AspectRatio(aspectRatio: widget.aspectRatio!, child: content),
      );
    }

    return content;
  }
}

class _PosterBackdrop extends StatelessWidget {
  final String? posterUrl;

  const _PosterBackdrop({this.posterUrl});

  @override
  Widget build(BuildContext context) {
    if (posterUrl != null && posterUrl!.isNotEmpty) {
      return Image.network(
        posterUrl!,
        fit: BoxFit.cover,
        cacheWidth: 960,
        errorBuilder: (_, _, _) => const _FallbackVideoSurface(),
      );
    }
    return const _FallbackVideoSurface();
  }
}

class _FallbackVideoSurface extends StatelessWidget {
  const _FallbackVideoSurface();

  @override
  Widget build(BuildContext context) {
    return Container(
      decoration: const BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: [Color(0xFF141824), Color(0xFF0A0C12)],
        ),
      ),
      alignment: Alignment.center,
      child: Icon(
        Icons.movie_creation_outlined,
        size: 48,
        color: Colors.white.withValues(alpha: 0.16),
      ),
    );
  }
}
