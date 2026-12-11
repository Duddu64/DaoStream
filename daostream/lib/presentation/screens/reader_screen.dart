import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/nostr/nostr_parsers.dart';
import '../../core/performance/image_memory_tuning.dart';
import '../../core/providers/network.dart';
import '../../data/services/external_url_launcher.dart';
import '../../domain/entities/chapter.dart';
import '../../domain/entities/work.dart';
import '../controllers/auth_controller.dart';
import '../controllers/library_controller.dart';
import '../controllers/preferences_controller.dart';
import '../controllers/work_detail_controller.dart';
import '../utils/chapter_grouping.dart';
import '../widgets/spoiler_shield.dart';

enum ReaderViewMode {
  vertical('Vertical (Webtoon)'),
  rtl('Horizontal (Mangá RTL)'),
  ltr('Horizontal (LTR)');

  final String label;
  const ReaderViewMode(this.label);
}

enum ReaderTapZoneMode {
  standard('Padrão (Esq/Centro/Dir)'),
  inverted('Invertido'),
  disabled('Só alternar barra');

  final String label;
  const ReaderTapZoneMode(this.label);
}

/// Leitor de Mangá/Manhwa/Manhua com suporte a:
/// - Modos Vertical Contínuo, Horizontal RTL e Horizontal LTR;
/// - Zoom via pinch (`InteractiveViewer`);
/// - Modo AMOLED + filtro de brilho noturno;
/// - Fallback resiliente de mirrors Blossom por página;
/// - Sincronização de progresso e discussão por capítulo (NIP-22 + NIP-36).
class ReaderScreen extends ConsumerStatefulWidget {
  final WorkEntity work;
  final ChapterEntity chapter;
  final List<ChapterEntity> allChapters;
  final int initialPage;
  final double initialScrollRatio;

  const ReaderScreen({
    super.key,
    required this.work,
    required this.chapter,
    this.allChapters = const [],
    this.initialPage = 0,
    this.initialScrollRatio = 0.0,
  });

  @override
  ConsumerState<ReaderScreen> createState() => _ReaderScreenState();
}

class _ReaderScreenState extends ConsumerState<ReaderScreen> {
  late ReaderViewMode _mode;
  late ReaderTapZoneMode _tapZoneMode;
  late PageController _pageController;
  late ScrollController _scrollController;
  late TransformationController _zoomController;
  late int _currentPage;
  Offset? _lastDoubleTapLocalPosition;
  bool _isZoomed = false;
  bool _showChrome = true;
  bool _amoledBackground = true;
  double _nightDimOpacity = 0.0;

  int get _totalPages => widget.chapter.pages.length;

  @override
  void initState() {
    super.initState();
    final prefs = ref.read(appPreferencesProvider);
    _amoledBackground = prefs.readerAmoledBackground;
    _nightDimOpacity = prefs.readerNightDimOpacity;
    _mode = _resolveInitialMode(prefs.preferredReaderMode);
    _tapZoneMode = _resolveTapZoneMode(prefs.readerTapZoneMode);

    _currentPage = _totalPages == 0
        ? 0
        : widget.initialPage.clamp(0, _totalPages - 1);
    _pageController = PageController(initialPage: _currentPage);
    _scrollController = ScrollController()..addListener(_onVerticalScroll);
    _zoomController = TransformationController()..addListener(_onZoomChanged);

    if (_mode == ReaderViewMode.vertical &&
        (widget.initialScrollRatio > 0 || _currentPage > 0) &&
        _totalPages > 0) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted || !_scrollController.hasClients) return;
        final maxExtent = _scrollController.position.maxScrollExtent;
        if (maxExtent <= 0) return;
        final ratio = widget.initialScrollRatio > 0
            ? widget.initialScrollRatio.clamp(0.0, 1.0)
            : (_totalPages <= 1 ? 0.0 : _currentPage / (_totalPages - 1));
        _scrollController.jumpTo(maxExtent * ratio);
      });
    }
  }

  ReaderViewMode _resolveInitialMode(String? savedModeName) {
    if (savedModeName != null) {
      for (final m in ReaderViewMode.values) {
        if (m.name == savedModeName) return m;
      }
    }
    return switch (widget.work.readingDirection) {
      ReadingDirection.rtl => ReaderViewMode.rtl,
      ReadingDirection.ltr => ReaderViewMode.ltr,
      ReadingDirection.vertical => ReaderViewMode.vertical,
    };
  }

  ReaderTapZoneMode _resolveTapZoneMode(String raw) {
    for (final mode in ReaderTapZoneMode.values) {
      if (mode.name == raw) return mode;
    }
    return ReaderTapZoneMode.standard;
  }

  void _onZoomChanged() {
    final scale = _zoomController.value.getMaxScaleOnAxis();
    final zoomed = scale > 1.05;
    if (zoomed != _isZoomed && mounted) {
      setState(() => _isZoomed = zoomed);
    }
  }

  void _resetZoom() {
    if (_zoomController.value != Matrix4.identity()) {
      _zoomController.value = Matrix4.identity();
    }
  }

  void _handleDoubleTap() {
    final currentScale = _zoomController.value.getMaxScaleOnAxis();
    if (currentScale > 1.05) {
      _resetZoom();
      return;
    }
    const targetScale = 2.2;
    final pos = _lastDoubleTapLocalPosition ?? Offset.zero;
    final dx = -pos.dx * (targetScale - 1.0);
    final dy = -pos.dy * (targetScale - 1.0);
    final matrix = Matrix4.diagonal3Values(targetScale, targetScale, 1.0)
      ..setTranslationRaw(dx, dy, 0.0);
    _zoomController.value = matrix;
  }

  void _handleTapUp(TapUpDetails details) {
    if (_tapZoneMode == ReaderTapZoneMode.disabled) {
      setState(() => _showChrome = !_showChrome);
      return;
    }

    final width = MediaQuery.sizeOf(context).width;
    if (width <= 0) {
      setState(() => _showChrome = !_showChrome);
      return;
    }

    final relX = details.globalPosition.dx / width;
    if (relX >= 0.30 && relX <= 0.70) {
      setState(() => _showChrome = !_showChrome);
      return;
    }

    final tappedLeft = relX < 0.30;
    var goNext = !tappedLeft;
    if (_mode == ReaderViewMode.rtl) {
      goNext = !goNext;
    }
    if (_tapZoneMode == ReaderTapZoneMode.inverted) {
      goNext = !goNext;
    }

    if (_mode == ReaderViewMode.vertical) {
      if (!_scrollController.hasClients) return;
      final viewport = MediaQuery.sizeOf(context).height * 0.72;
      final delta = goNext ? viewport : -viewport;
      final target = (_scrollController.offset + delta).clamp(
        0.0,
        _scrollController.position.maxScrollExtent,
      );
      _scrollController.animateTo(
        target,
        duration: const Duration(milliseconds: 220),
        curve: Curves.easeOut,
      );
      return;
    }

    final nextIndex = goNext ? _currentPage + 1 : _currentPage - 1;
    if (nextIndex >= 0 && nextIndex <= _totalPages) {
      _resetZoom();
      if (_pageController.hasClients) {
        _pageController.animateToPage(
          nextIndex,
          duration: const Duration(milliseconds: 180),
          curve: Curves.easeOut,
        );
      }
    }
  }

  @override
  void dispose() {
    _scrollController.removeListener(_onVerticalScroll);
    _scrollController.dispose();
    _pageController.dispose();
    _zoomController.removeListener(_onZoomChanged);
    _zoomController.dispose();
    super.dispose();
  }

  void _onVerticalScroll() {
    if (_totalPages == 0 || !_scrollController.hasClients) return;
    final maxExtent = _scrollController.position.maxScrollExtent;
    if (maxExtent <= 0) return;
    final ratio = (_scrollController.offset / maxExtent).clamp(0.0, 1.0);
    final estimatedPage = (ratio * (_totalPages - 1)).round();
    if (estimatedPage != _currentPage) {
      setState(() => _currentPage = estimatedPage);
      _persistProgress(estimatedPage, ratio);
    }
  }

  void _onPageChanged(int pageIndex) {
    _resetZoom();
    setState(() => _currentPage = pageIndex);
    final ratio = _totalPages <= 1 ? 1.0 : pageIndex / (_totalPages - 1);
    _persistProgress(pageIndex, ratio);
    _preloadUpcomingPages(pageIndex);
  }

  void _persistProgress(int pageIndex, double ratio) {
    final reachedEnd = _totalPages > 0 && pageIndex >= _totalPages - 1;
    ref.read(libraryControllerProvider.notifier).updateReadingProgress(
      work: widget.work,
      chapter: widget.chapter,
      currentPage: pageIndex,
      scrollRatio: ratio,
      markChapterRead: reachedEnd,
    );
  }

  void _preloadUpcomingPages(int currentIndex) {
    if (!mounted) return;
    final blossom = ref.read(blossomClientProvider);
    final config = ref.read(appConfigProvider);
    final targetWidth = ImageMemoryTuning.computeOptimalPageCacheWidth(
      context,
      maxWidthPx: config.maxDecodedImageWidthPx,
    );
    for (var offset = 1; offset <= 2; offset++) {
      final nextIndex = currentIndex + offset;
      if (nextIndex >= _totalPages) break;
      final candidates = blossom.resolveCandidateUrls(
        widget.chapter.pages[nextIndex],
        extraBlossomServers: config.blossomServers,
      );
      if (candidates.isNotEmpty) {
        precacheImage(
          ResizeImage.resizeIfNeeded(
            targetWidth,
            null,
            NetworkImage(candidates.first),
          ),
          context,
          onError: (_, _) {},
        );
      }
    }
  }

  void _jumpToPage(int index) {
    if (_totalPages == 0) return;
    final clamped = index.clamp(0, _totalPages - 1);
    setState(() => _currentPage = clamped);
    if (_mode == ReaderViewMode.vertical) {
      if (_scrollController.hasClients &&
          _scrollController.position.maxScrollExtent > 0) {
        final targetOffset =
            (_scrollController.position.maxScrollExtent *
                (clamped / (_totalPages <= 1 ? 1 : _totalPages - 1)));
        _scrollController.animateTo(
          targetOffset,
          duration: const Duration(milliseconds: 220),
          curve: Curves.easeOut,
        );
      }
    } else if (_pageController.hasClients) {
      _pageController.jumpToPage(clamped);
    }
    _persistProgress(
      clamped,
      _totalPages <= 1 ? 1.0 : clamped / (_totalPages - 1),
    );
  }

  ChapterEntity? _adjacentChapter(int delta) {
    return findAdjacentChapterForLanguage(
      widget.allChapters,
      widget.chapter,
      delta,
    );
  }

  void _openChapter(ChapterEntity target, {int initialPage = 0}) {
    Navigator.of(context).pushReplacement(
      MaterialPageRoute<void>(
        builder: (_) => ReaderScreen(
          work: widget.work,
          chapter: target,
          allChapters: widget.allChapters,
          initialPage: initialPage,
        ),
      ),
    );
  }

  void _openChapterCommentsSheet() {
    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      builder: (_) => _ChapterCommentsSheet(
        chapterCoordinate: widget.chapter.coordinate,
        chapterTitle: 'Cap. ${widget.chapter.chapterNumberRaw}',
      ),
    );
  }

  void _openSettingsSheet() {
    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setModalState) {
          return SafeArea(
            child: SingleChildScrollView(
              padding: const EdgeInsets.fromLTRB(16, 4, 16, 24),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    'Configurações do leitor',
                    style: Theme.of(ctx).textTheme.titleMedium?.copyWith(
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                  const SizedBox(height: 12),
                  Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    children: ReaderViewMode.values.map((m) {
                      return ChoiceChip(
                        label: Text(m.label),
                        selected: _mode == m,
                        onSelected: (_) {
                          setState(() => _mode = m);
                          setModalState(() {});
                          ref
                              .read(appPreferencesProvider.notifier)
                              .setPreferredReaderMode(m.name);
                        },
                      );
                    }).toList(),
                  ),
                  const SizedBox(height: 12),
                  Text(
                    'Zonas de toque',
                    style: Theme.of(ctx).textTheme.labelLarge,
                  ),
                  const SizedBox(height: 6),
                  Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    children: ReaderTapZoneMode.values.map((tz) {
                      return ChoiceChip(
                        label: Text(tz.label),
                        selected: _tapZoneMode == tz,
                        onSelected: (_) {
                          setState(() => _tapZoneMode = tz);
                          setModalState(() {});
                          ref
                              .read(appPreferencesProvider.notifier)
                              .setReaderTapZoneMode(tz.name);
                        },
                      );
                    }).toList(),
                  ),
                  const SizedBox(height: 12),
                  SwitchListTile(
                    contentPadding: EdgeInsets.zero,
                    title: const Text('Fundo AMOLED (preto puro)'),
                    value: _amoledBackground,
                    onChanged: (val) {
                      setState(() => _amoledBackground = val);
                      setModalState(() {});
                      ref
                          .read(appPreferencesProvider.notifier)
                          .setReaderAmoledBackground(val);
                    },
                  ),
                  Row(
                    children: [
                      const Icon(Icons.brightness_low, size: 18),
                      const SizedBox(width: 8),
                      const Text('Filtro noturno'),
                      Expanded(
                        child: Slider(
                          value: _nightDimOpacity,
                          min: 0.0,
                          max: 0.6,
                          onChanged: (val) {
                            setState(() => _nightDimOpacity = val);
                            setModalState(() {});
                          },
                          onChangeEnd: (val) {
                            ref
                                .read(appPreferencesProvider.notifier)
                                .setReaderNightDimOpacity(val);
                          },
                        ),
                      ),
                    ],
                  ),
                ],
              ),
            ),
          );
        },
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final bgColor = _amoledBackground ? Colors.black : const Color(0xFF16161C);
    final prevChapter = _adjacentChapter(-1);
    final nextChapter = _adjacentChapter(1);
    final translations = findAlternativeTranslations(
      widget.allChapters,
      widget.chapter,
    );

    return Scaffold(
      backgroundColor: bgColor,
      body: Stack(
        fit: StackFit.expand,
        children: [
          Positioned.fill(
            child: widget.chapter.isExternalOnly
                ? _ExternalChapterView(
                    chapter: widget.chapter,
                    onOpenComments: _openChapterCommentsSheet,
                  )
                : _totalPages == 0
                ? Center(
                    child: Text(
                      'Este capítulo ainda não possui páginas anexadas.',
                      style: TextStyle(color: Colors.white.withValues(alpha: 0.85)),
                    ),
                  )
                : _mode == ReaderViewMode.vertical
                ? _buildVerticalReader(nextChapter)
                : _buildHorizontalReader(nextChapter),
          ),
          if (_nightDimOpacity > 0)
            Positioned.fill(
              child: IgnorePointer(
                child: ColoredBox(
                  color: Colors.black.withValues(alpha: _nightDimOpacity),
                ),
              ),
            ),
          Positioned(
            top: 0,
            left: 0,
            right: 0,
            child: AnimatedSlide(
              offset: _showChrome ? Offset.zero : const Offset(0, -1),
              duration: const Duration(milliseconds: 180),
              child: _ReaderTopBar(
                title: widget.work.title,
                subtitle:
                    'Cap. ${widget.chapter.chapterNumberRaw} • ${formatChapterLanguageBadge(widget.chapter.language)} • ${_mode.label}',
                currentChapter: widget.chapter,
                translations: translations,
                onSelectTranslation: (alt) {
                  if (alt.coordinate == widget.chapter.coordinate) return;
                  _openChapter(alt, initialPage: _currentPage);
                },
                onBack: () => Navigator.of(context).pop(),
                onOpenSettings: _openSettingsSheet,
                onOpenComments: _openChapterCommentsSheet,
              ),
            ),
          ),
          if (_totalPages > 0)
            Positioned(
              left: 0,
              right: 0,
              bottom: 0,
              child: AnimatedSlide(
                offset: _showChrome ? Offset.zero : const Offset(0, 1),
                duration: const Duration(milliseconds: 180),
                child: _ReaderBottomBar(
                  currentPage: _currentPage,
                  totalPages: _totalPages,
                  onJumpToPage: _jumpToPage,
                  onPreviousChapter: prevChapter != null
                      ? () => _openChapter(prevChapter)
                      : null,
                  onNextChapter: nextChapter != null
                      ? () => _openChapter(nextChapter)
                      : null,
                ),
              ),
            ),
        ],
      ),
    );
  }

  Widget _buildVerticalReader(ChapterEntity? nextChapter) {
    return InteractiveViewer(
      transformationController: _zoomController,
      panEnabled: _isZoomed,
      minScale: 1.0,
      maxScale: 3.0,
      child: GestureDetector(
        behavior: HitTestBehavior.translucent,
        onTapUp: _handleTapUp,
        onDoubleTapDown: (details) =>
            _lastDoubleTapLocalPosition = details.localPosition,
        onDoubleTap: _handleDoubleTap,
        child: ListView.builder(
          controller: _scrollController,
          padding: EdgeInsets.zero,
          cacheExtent: 1200,
          addAutomaticKeepAlives: false,
          itemCount: _totalPages + 1,
          itemBuilder: (context, index) {
            if (index == _totalPages) {
              return _ChapterEndCard(
                chapter: widget.chapter,
                nextChapter: nextChapter,
                onOpenComments: _openChapterCommentsSheet,
                onNextChapter: nextChapter != null
                    ? () => _openChapter(nextChapter)
                    : null,
              );
            }
            return _ResilientPageImage(
              asset: widget.chapter.pages[index],
              pageNumber: index + 1,
            );
          },
        ),
      ),
    );
  }

  Widget _buildHorizontalReader(ChapterEntity? nextChapter) {
    final isRtl = _mode == ReaderViewMode.rtl;
    return PageView.builder(
      controller: _pageController,
      physics: _isZoomed
          ? const NeverScrollableScrollPhysics()
          : const PageScrollPhysics(),
      reverse: isRtl,
      onPageChanged: _onPageChanged,
      itemCount: _totalPages + 1,
      itemBuilder: (context, index) {
        if (index == _totalPages) {
          return Center(
            child: _ChapterEndCard(
              chapter: widget.chapter,
              nextChapter: nextChapter,
              onOpenComments: _openChapterCommentsSheet,
              onNextChapter: nextChapter != null
                  ? () => _openChapter(nextChapter)
                  : null,
            ),
          );
        }
        return InteractiveViewer(
          transformationController: index == _currentPage
              ? _zoomController
              : null,
          panEnabled: _isZoomed,
          minScale: 1.0,
          maxScale: 3.5,
          child: GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTapUp: _handleTapUp,
            onDoubleTapDown: (details) =>
                _lastDoubleTapLocalPosition = details.localPosition,
            onDoubleTap: _handleDoubleTap,
            child: SizedBox.expand(
              child: Center(
                child: _ResilientPageImage(
                  asset: widget.chapter.pages[index],
                  pageNumber: index + 1,
                  fit: BoxFit.contain,
                ),
              ),
            ),
          ),
        );
      },
    );
  }
}

class _ResilientPageImage extends ConsumerStatefulWidget {
  final MediaAsset asset;
  final int pageNumber;
  final BoxFit fit;

  const _ResilientPageImage({
    required this.asset,
    required this.pageNumber,
    this.fit = BoxFit.fitWidth,
  });

  @override
  ConsumerState<_ResilientPageImage> createState() =>
      _ResilientPageImageState();
}

class _ResilientPageImageState extends ConsumerState<_ResilientPageImage> {
  int _candidateIndex = 0;

  @override
  Widget build(BuildContext context) {
    final config = ref.read(appConfigProvider);
    final candidates = ref
        .read(blossomClientProvider)
        .resolveCandidateUrls(
          widget.asset,
          extraBlossomServers: config.blossomServers,
        );
    final aspect = widget.asset.aspectRatio ?? 0.68;
    final cacheWidth = ImageMemoryTuning.computeOptimalPageCacheWidth(
      context,
      maxWidthPx: config.maxDecodedImageWidthPx,
    );

    if (candidates.isEmpty || _candidateIndex >= candidates.length) {
      return AspectRatio(
        aspectRatio: aspect,
        child: Container(
          color: const Color(0xFF1A1A22),
          alignment: Alignment.center,
          padding: const EdgeInsets.all(16),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const Icon(Icons.broken_image_outlined, color: Colors.white70),
              const SizedBox(height: 8),
              Text(
                'Falha ao carregar página ${widget.pageNumber}',
                style: const TextStyle(color: Colors.white70),
              ),
              const SizedBox(height: 8),
              OutlinedButton(
                onPressed: () => setState(() => _candidateIndex = 0),
                child: const Text('Tentar novamente'),
              ),
            ],
          ),
        ),
      );
    }

    final url = candidates[_candidateIndex];
    return Image.network(
      url,
      fit: widget.fit,
      width: double.infinity,
      cacheWidth: cacheWidth,
      filterQuality: FilterQuality.medium,
      loadingBuilder: (context, child, progress) {
        if (progress == null) return child;
        return AspectRatio(
          aspectRatio: aspect,
          child: Container(
            color: const Color(0xFF111116),
            alignment: Alignment.center,
            child: CircularProgressIndicator(
              value: progress.expectedTotalBytes != null
                  ? progress.cumulativeBytesLoaded /
                        progress.expectedTotalBytes!
                  : null,
            ),
          ),
        );
      },
      errorBuilder: (_, _, _) {
        if (_candidateIndex + 1 < candidates.length) {
          WidgetsBinding.instance.addPostFrameCallback((_) {
            if (mounted) setState(() => _candidateIndex++);
          });
        }
        return AspectRatio(
          aspectRatio: aspect,
          child: Container(
            color: const Color(0xFF1A1A22),
            alignment: Alignment.center,
            child: Text(
              'Tentando mirror alternativo (pág. ${widget.pageNumber})...',
              style: const TextStyle(color: Colors.white70),
            ),
          ),
        );
      },
    );
  }
}

class _ReaderTopBar extends StatelessWidget {
  final String title;
  final String subtitle;
  final ChapterEntity currentChapter;
  final List<ChapterEntity> translations;
  final ValueChanged<ChapterEntity> onSelectTranslation;
  final VoidCallback onBack;
  final VoidCallback onOpenSettings;
  final VoidCallback onOpenComments;

  const _ReaderTopBar({
    required this.title,
    required this.subtitle,
    required this.currentChapter,
    required this.translations,
    required this.onSelectTranslation,
    required this.onBack,
    required this.onOpenSettings,
    required this.onOpenComments,
  });

  @override
  Widget build(BuildContext context) {
    return Material(
      color: Colors.black.withValues(alpha: 0.82),
      child: SafeArea(
        bottom: false,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 6),
          child: Row(
            children: [
              IconButton(
                tooltip: 'Voltar',
                icon: const Icon(Icons.arrow_back, color: Colors.white),
                onPressed: onBack,
              ),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(
                      title,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        color: Colors.white,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                    Text(
                      subtitle,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        color: Colors.white70,
                        fontSize: 12,
                      ),
                    ),
                  ],
                ),
              ),
              if (translations.length > 1)
                PopupMenuButton<ChapterEntity>(
                  tooltip: 'Trocar idioma do capítulo',
                  onSelected: onSelectTranslation,
                  itemBuilder: (_) => [
                    for (final variant in translations)
                      PopupMenuItem<ChapterEntity>(
                        value: variant,
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Icon(
                              variant.coordinate == currentChapter.coordinate
                                  ? Icons.check_circle
                                  : Icons.translate,
                              size: 16,
                            ),
                            const SizedBox(width: 8),
                            Text(
                              '${formatChapterLanguageBadge(variant.language)}'
                              '${variant.groupName != null ? ' • ${variant.groupName}' : ''}',
                            ),
                          ],
                        ),
                      ),
                  ],
                  child: Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 8,
                      vertical: 5,
                    ),
                    decoration: BoxDecoration(
                      color: Colors.white.withValues(alpha: 0.14),
                      borderRadius: BorderRadius.circular(8),
                    ),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        const Icon(
                          Icons.translate,
                          size: 14,
                          color: Colors.white,
                        ),
                        const SizedBox(width: 4),
                        Text(
                          formatChapterLanguageBadge(currentChapter.language),
                          style: const TextStyle(
                            color: Colors.white,
                            fontSize: 11,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              IconButton(
                tooltip: 'Discussão do capítulo',
                icon: const Icon(Icons.forum_outlined, color: Colors.white),
                onPressed: onOpenComments,
              ),
              IconButton(
                tooltip: 'Configurações do leitor',
                icon: const Icon(Icons.tune, color: Colors.white),
                onPressed: onOpenSettings,
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _ReaderBottomBar extends StatelessWidget {
  final int currentPage;
  final int totalPages;
  final ValueChanged<int> onJumpToPage;
  final VoidCallback? onPreviousChapter;
  final VoidCallback? onNextChapter;

  const _ReaderBottomBar({
    required this.currentPage,
    required this.totalPages,
    required this.onJumpToPage,
    this.onPreviousChapter,
    this.onNextChapter,
  });

  @override
  Widget build(BuildContext context) {
    return Material(
      color: Colors.black.withValues(alpha: 0.82),
      child: SafeArea(
        top: false,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
          child: Row(
            children: [
              IconButton(
                tooltip: 'Capítulo anterior',
                icon: const Icon(Icons.skip_previous, color: Colors.white),
                onPressed: onPreviousChapter,
              ),
              Text(
                '${currentPage + 1}/$totalPages',
                style: const TextStyle(color: Colors.white, fontSize: 13),
              ),
              Expanded(
                child: Slider(
                  value: currentPage.toDouble().clamp(
                    0,
                    (totalPages - 1).toDouble(),
                  ),
                  min: 0,
                  max: totalPages <= 1 ? 1 : (totalPages - 1).toDouble(),
                  divisions: totalPages <= 1 ? 1 : totalPages - 1,
                  onChanged: (v) => onJumpToPage(v.round()),
                ),
              ),
              IconButton(
                tooltip: 'Próximo capítulo',
                icon: const Icon(Icons.skip_next, color: Colors.white),
                onPressed: onNextChapter,
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _ChapterEndCard extends StatelessWidget {
  final ChapterEntity chapter;
  final ChapterEntity? nextChapter;
  final VoidCallback onOpenComments;
  final VoidCallback? onNextChapter;

  const _ChapterEndCard({
    required this.chapter,
    required this.nextChapter,
    required this.onOpenComments,
    this.onNextChapter,
  });

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(20, 32, 20, 96),
      child: Card(
        child: Padding(
          padding: const EdgeInsets.all(20),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                'Fim do Capítulo ${chapter.chapterNumberRaw}',
                style: Theme.of(context).textTheme.titleMedium?.copyWith(
                  fontWeight: FontWeight.w700,
                ),
              ),
              const SizedBox(height: 12),
              Wrap(
                spacing: 10,
                runSpacing: 8,
                alignment: WrapAlignment.center,
                children: [
                  OutlinedButton.icon(
                    onPressed: onOpenComments,
                    icon: const Icon(Icons.forum_outlined),
                    label: const Text('Discussão do capítulo'),
                  ),
                  if (onNextChapter != null && nextChapter != null)
                    FilledButton.icon(
                      onPressed: onNextChapter,
                      icon: const Icon(Icons.arrow_forward),
                      label: Text('Cap. ${nextChapter!.chapterNumberRaw}'),
                    ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _ExternalChapterView extends ConsumerWidget {
  final ChapterEntity chapter;
  final VoidCallback onOpenComments;

  const _ExternalChapterView({
    required this.chapter,
    required this.onOpenComments,
  });

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final url = chapter.externalUrl;
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(24),
        child: Card(
          child: Padding(
            padding: const EdgeInsets.all(20),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                const Icon(Icons.open_in_new, size: 40),
                const SizedBox(height: 12),
                Text(
                  'Capítulo disponível em fonte oficial',
                  style: Theme.of(context).textTheme.titleMedium,
                ),
                const SizedBox(height: 8),
                SelectableText(
                  url ?? '',
                  style: Theme.of(context).textTheme.bodySmall,
                ),
                const SizedBox(height: 16),
                Wrap(
                  spacing: 10,
                  runSpacing: 8,
                  alignment: WrapAlignment.center,
                  children: [
                    if (url != null && url.isNotEmpty)
                      FilledButton.icon(
                        onPressed: () async {
                          final ok = await ref.read(safeUrlLauncherProvider)(
                            url,
                          );
                          if (!ok && context.mounted) {
                            ScaffoldMessenger.of(context).showSnackBar(
                              const SnackBar(
                                content: Text(
                                  'Não foi possível abrir a URL oficial.',
                                ),
                              ),
                            );
                          }
                        },
                        icon: const Icon(Icons.open_in_new),
                        label: const Text('Abrir no site oficial'),
                      ),
                    OutlinedButton.icon(
                      onPressed: onOpenComments,
                      icon: const Icon(Icons.forum_outlined),
                      label: const Text('Abrir discussão do capítulo'),
                    ),
                  ],
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _ChapterCommentsSheet extends ConsumerStatefulWidget {
  final AddressableCoordinate chapterCoordinate;
  final String chapterTitle;

  const _ChapterCommentsSheet({
    required this.chapterCoordinate,
    required this.chapterTitle,
  });

  @override
  ConsumerState<_ChapterCommentsSheet> createState() =>
      _ChapterCommentsSheetState();
}

class _ChapterCommentsSheetState extends ConsumerState<_ChapterCommentsSheet> {
  final _controller = TextEditingController();
  bool _isSpoiler = true;
  bool _sending = false;

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  Future<void> _send() async {
    final text = _controller.text.trim();
    if (text.isEmpty) return;

    final session = ref.read(authControllerProvider).value;
    if (session == null || !session.isAuthenticated) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Entre com sua conta NOSTR na aba Perfil para comentar.'),
        ),
      );
      return;
    }

    setState(() => _sending = true);
    try {
      await ref.read(workRepositoryProvider).publishComment(
        rootAddress: widget.chapterCoordinate,
        content: text,
        signer: session.signer!,
        spoilerWarning: _isSpoiler ? 'Spoiler: ${widget.chapterTitle}' : null,
      );
      _controller.clear();
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Erro ao comentar: $e')),
      );
    } finally {
      if (mounted) setState(() => _sending = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final commentsAsync = ref.watch(
      addressCommentsProvider(widget.chapterCoordinate),
    );
    final bottomInset = MediaQuery.viewInsetsOf(context).bottom;

    return Padding(
      padding: EdgeInsets.fromLTRB(16, 4, 16, 16 + bottomInset),
      child: SizedBox(
        height: MediaQuery.sizeOf(context).height * 0.6,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              'Discussão — ${widget.chapterTitle} (NIP-22)',
              style: Theme.of(context).textTheme.titleMedium?.copyWith(
                fontWeight: FontWeight.w700,
              ),
            ),
            const SizedBox(height: 8),
            Expanded(
              child: commentsAsync.when(
                loading: () => const Center(child: CircularProgressIndicator()),
                error: (err, _) => Center(child: Text('Erro: $err')),
                data: (comments) {
                  if (comments.isEmpty) {
                    return const Center(
                      child: Text('Nenhum comentário neste capítulo ainda.'),
                    );
                  }
                  return ListView.separated(
                    itemCount: comments.length,
                    separatorBuilder: (_, _) => const SizedBox(height: 8),
                    itemBuilder: (_, index) {
                      final c = comments[index];
                      final body = Text(c.content);
                      return Card(
                        child: Padding(
                          padding: const EdgeInsets.all(10),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                Nip19Helper.formatShortPubKey(c.authorPubKey),
                                style: Theme.of(context).textTheme.labelSmall,
                              ),
                              const SizedBox(height: 4),
                              if (c.hasSpoilerWarning)
                                SpoilerShield(
                                  warning: c.spoilerWarning!,
                                  child: body,
                                )
                              else
                                body,
                            ],
                          ),
                        ),
                      );
                    },
                  );
                },
              ),
            ),
            const SizedBox(height: 8),
            Row(
              children: [
                FilterChip(
                  label: const Text('Spoiler'),
                  selected: _isSpoiler,
                  onSelected: (v) => setState(() => _isSpoiler = v),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: TextField(
                    controller: _controller,
                    decoration: const InputDecoration(
                      hintText: 'Comente sobre este capítulo...',
                    ),
                  ),
                ),
                const SizedBox(width: 8),
                IconButton.filled(
                  onPressed: _sending ? null : _send,
                  icon: const Icon(Icons.send_rounded),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}
