import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/nostr/nostr_parsers.dart';
import '../../core/performance/image_memory_tuning.dart';
import '../../core/providers/network.dart';
import '../../data/services/chapter_page_resolver.dart';
import '../../data/services/external_url_launcher.dart';
import '../../data/services/offline_chapter_storage.dart';
import '../../domain/entities/chapter.dart';
import '../../domain/entities/work.dart';
import '../controllers/auth_controller.dart';
import '../controllers/library_controller.dart';
import '../controllers/offline_download_controller.dart';
import '../controllers/preferences_controller.dart';
import '../controllers/work_detail_controller.dart';
import '../theme/reader_settings.dart';
import '../utils/chapter_grouping.dart';
import '../widgets/spoiler_shield.dart';

enum ReaderViewMode {
  vertical('Vertical (Webtoon)'),
  rtl('Horizontal (Mangá RTL)'),
  ltr('Horizontal (LTR)'),
  doublePageRtl('Página Dupla (RTL)'),
  doublePageLtr('Página Dupla (LTR)');

  final String label;
  const ReaderViewMode(this.label);

  bool get isVertical => this == ReaderViewMode.vertical;
  bool get isDoublePage =>
      this == ReaderViewMode.doublePageRtl ||
      this == ReaderViewMode.doublePageLtr;
  bool get isRtl =>
      this == ReaderViewMode.rtl || this == ReaderViewMode.doublePageRtl;
}

enum ReaderTapZoneMode {
  standard('Padrão (Esq/Centro/Dir)'),
  inverted('Invertido'),
  disabled('Só alternar barra');

  final String label;
  const ReaderTapZoneMode(this.label);
}

/// Leitor de Mangá/Manhwa/Manhua inspirado no **Kotatsu** com suporte a:
/// - Resolução plugável de páginas (NOSTR/Blossom `imeta` + MangaDex At-Home ao vivo + navegador integrado);
/// - Modos Webtoon Contínuo (com margem lateral e Auto-Scroll), Página Única (RTL/LTR) e Página Dupla (RTL/LTR);
/// - Filtros de cor (`ColorFilter.matrix`: brilho, contraste, escala de cinza, inverter cores, sépia);
/// - Zoom via pinch e toque duplo (`InteractiveViewer`);
/// - Atalhos de teclado (Desktop/Web), gaveta rápida de capítulos, seletor bilíngue e barra discreta persistente;
/// - Fallback resiliente de mirrors por página e discussão NIP-22 + NIP-36.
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
  late FocusNode _keyboardFocusNode;
  late int _currentPage;

  List<MediaAsset> _resolvedPages = const <MediaAsset>[];
  String _sourceLabel = 'NOSTR / Blossom';
  String? _resolveError;
  bool _isResolvingPages = false;
  bool _isExternalOnly = false;

  Offset? _lastDoubleTapLocalPosition;
  bool _isZoomed = false;
  bool _showChrome = true;
  bool _amoledBackground = true;
  double _nightDimOpacity = 0.0;
  ReaderExtraPreferences _extra = const ReaderExtraPreferences();

  Timer? _autoScrollTimer;
  bool _isAutoScrolling = false;

  int get _totalPages => _resolvedPages.length;
  int get _pageViewItemCount =>
      _mode.isDoublePage ? (_totalPages + 1) ~/ 2 : _totalPages;

  @override
  void initState() {
    super.initState();
    final prefs = ref.read(appPreferencesProvider);
    _amoledBackground = prefs.readerAmoledBackground;
    _nightDimOpacity = prefs.readerNightDimOpacity;
    _mode = _resolveInitialMode(prefs.preferredReaderMode);
    _tapZoneMode = _resolveTapZoneMode(prefs.readerTapZoneMode);
    _extra = prefs.readerExtra;

    final offlinePages = ref
        .read(offlineDownloadControllerProvider.notifier)
        .offlineMediaAssetsFor(widget.chapter.coordinate.toTagValue());

    if (offlinePages != null && offlinePages.isNotEmpty) {
      _resolvedPages = offlinePages;
      _isExternalOnly = false;
      _sourceLabel = 'Offline (Local)';
    } else if (widget.chapter.pages.isNotEmpty) {
      _resolvedPages = widget.chapter.pages;
      _isExternalOnly = false;
      _sourceLabel = widget.chapter.pages.first.isLocalFile
          ? 'Offline (Local)'
          : 'NOSTR / Blossom';
    } else {
      _resolvedPages = const <MediaAsset>[];
      _isExternalOnly = widget.chapter.isExternalOnly;
      _sourceLabel = 'Fonte oficial';
    }

    _currentPage = _totalPages == 0
        ? 0
        : widget.initialPage.clamp(0, _totalPages - 1);
    final initialPageViewIndex = _mode.isDoublePage
        ? _currentPage ~/ 2
        : _currentPage;
    _pageController = PageController(initialPage: initialPageViewIndex);
    _scrollController = ScrollController()..addListener(_onVerticalScroll);
    _zoomController = TransformationController()..addListener(_onZoomChanged);
    _keyboardFocusNode = FocusNode();

    if (_resolvedPages.isEmpty) {
      final resolver = ref.read(chapterPageResolverProvider);
      if (resolver.canResolveRemotely(
        work: widget.work,
        chapter: widget.chapter,
      )) {
        _isResolvingPages = true;
        unawaited(_resolvePages());
      }
    } else {
      _scheduleInitialVerticalJump();
    }
  }

  void _scheduleInitialVerticalJump() {
    if (_mode.isVertical &&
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

  Future<void> _resolvePages({bool forceRefresh = false}) async {
    if (mounted) {
      setState(() {
        _isResolvingPages = true;
        _resolveError = null;
      });
    }

    final resolver = ref.read(chapterPageResolverProvider);
    final result = await resolver.resolve(
      work: widget.work,
      chapter: widget.chapter,
      dataSaver: _extra.dataSaver,
      forceRefresh: forceRefresh,
    );

    if (!mounted) return;
    setState(() {
      _isResolvingPages = false;
      _resolvedPages = result.pages;
      _sourceLabel = result.sourceLabel;
      _isExternalOnly = result.isExternalOnly && result.pages.isEmpty;
      _resolveError = result.errorMessage;
      _currentPage = _totalPages == 0
          ? 0
          : _currentPage.clamp(0, _totalPages - 1);
    });

    if (_totalPages > 0) {
      _scheduleInitialVerticalJump();
      _preloadUpcomingPages(_currentPage);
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

  void _updateExtra(ReaderExtraPreferences next) {
    setState(() => _extra = next);
    unawaited(ref.read(appPreferencesProvider.notifier).setReaderExtra(next));
  }

  void _toggleAutoScroll() {
    if (_isAutoScrolling) {
      _stopAutoScroll();
      return;
    }
    if (!_mode.isVertical || _totalPages == 0) return;

    setState(() {
      _isAutoScrolling = true;
      _showChrome = false;
    });

    _autoScrollTimer?.cancel();
    _autoScrollTimer = Timer.periodic(const Duration(milliseconds: 32), (_) {
      if (!mounted || !_scrollController.hasClients) {
        _stopAutoScroll();
        return;
      }
      final pos = _scrollController.position;
      final step = 1.8 * _extra.autoScrollSpeed;
      final nextOffset = pos.pixels + step;
      if (nextOffset >= pos.maxScrollExtent) {
        _scrollController.jumpTo(pos.maxScrollExtent);
        _stopAutoScroll();
      } else {
        _scrollController.jumpTo(nextOffset);
      }
    });
  }

  void _stopAutoScroll() {
    _autoScrollTimer?.cancel();
    _autoScrollTimer = null;
    if (_isAutoScrolling && mounted) {
      setState(() => _isAutoScrolling = false);
    }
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
    _stopAutoScroll();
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

  void _stepNavigation({required bool goNext}) {
    if (_totalPages == 0) return;
    if (_mode.isVertical) {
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

    final currentViewIdx = _mode.isDoublePage ? _currentPage ~/ 2 : _currentPage;
    final nextViewIdx = goNext ? currentViewIdx + 1 : currentViewIdx - 1;
    if (nextViewIdx >= 0 && nextViewIdx <= _pageViewItemCount) {
      _resetZoom();
      if (_pageController.hasClients) {
        _pageController.animateToPage(
          nextViewIdx,
          duration: const Duration(milliseconds: 180),
          curve: Curves.easeOut,
        );
      }
    }
  }

  void _handleTapUp(TapUpDetails details) {
    if (_isAutoScrolling) {
      _stopAutoScroll();
      setState(() => _showChrome = true);
      return;
    }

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
    if (_mode.isRtl) {
      goNext = !goNext;
    }
    if (_tapZoneMode == ReaderTapZoneMode.inverted) {
      goNext = !goNext;
    }
    _stepNavigation(goNext: goNext);
  }

  void _handleKeyEvent(KeyEvent event) {
    if (event is! KeyDownEvent) return;
    final key = event.logicalKey;
    if (key == LogicalKeyboardKey.arrowRight ||
        key == LogicalKeyboardKey.space ||
        key == LogicalKeyboardKey.pageDown ||
        key == LogicalKeyboardKey.arrowDown) {
      final goNext =
          key == LogicalKeyboardKey.arrowRight && _mode.isRtl ? false : true;
      _stepNavigation(goNext: goNext);
    } else if (key == LogicalKeyboardKey.arrowLeft ||
        key == LogicalKeyboardKey.pageUp ||
        key == LogicalKeyboardKey.arrowUp) {
      final goNext =
          key == LogicalKeyboardKey.arrowLeft && _mode.isRtl ? true : false;
      _stepNavigation(goNext: goNext);
    } else if (key == LogicalKeyboardKey.keyH) {
      setState(() => _showChrome = !_showChrome);
    }
  }

  @override
  void dispose() {
    _stopAutoScroll();
    _scrollController.removeListener(_onVerticalScroll);
    _scrollController.dispose();
    _pageController.dispose();
    _zoomController.removeListener(_onZoomChanged);
    _zoomController.dispose();
    _keyboardFocusNode.dispose();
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

  void _onPageViewChanged(int viewIndex) {
    _resetZoom();
    final pageIndex = _mode.isDoublePage
        ? (viewIndex * 2).clamp(0, _totalPages == 0 ? 0 : _totalPages - 1)
        : viewIndex.clamp(0, _totalPages == 0 ? 0 : _totalPages - 1);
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
    if (!mounted || _totalPages == 0) return;
    final blossom = ref.read(blossomClientProvider);
    final config = ref.read(appConfigProvider);
    final targetWidth = ImageMemoryTuning.computeOptimalPageCacheWidth(
      context,
      maxWidthPx: config.maxDecodedImageWidthPx,
    );
    for (var offset = 1; offset <= 2; offset++) {
      final nextIndex = currentIndex + offset;
      if (nextIndex >= _totalPages) break;
      final page = _resolvedPages[nextIndex];
      if (page.isLocalFile) {
        final localProvider = buildOfflinePageImageProvider(
          page.localFilePath!,
          cacheWidth: targetWidth,
        );
        if (localProvider != null) {
          precacheImage(localProvider, context, onError: (_, _) {});
        }
        continue;
      }
      final candidates = blossom.resolveCandidateUrls(
        page,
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
    _stopAutoScroll();
    final clamped = index.clamp(0, _totalPages - 1);
    setState(() => _currentPage = clamped);
    if (_mode.isVertical) {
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
      final viewIndex = _mode.isDoublePage ? clamped ~/ 2 : clamped;
      _pageController.jumpToPage(viewIndex);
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
    _stopAutoScroll();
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
    _stopAutoScroll();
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

  void _openChaptersListSheet() {
    _stopAutoScroll();
    if (widget.allChapters.isEmpty) return;
    final groups = groupChaptersByNumber(widget.allChapters);
    final currentKey = chapterLogicalKey(widget.chapter);
    final currentLang = normalizeChapterLanguageKey(widget.chapter.language);

    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      builder: (ctx) {
        final theme = Theme.of(ctx);
        return SafeArea(
          child: SizedBox(
            height: MediaQuery.sizeOf(ctx).height * 0.65,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 4, 16, 8),
                  child: Text(
                    'Capítulos (${groups.length})',
                    style: theme.textTheme.titleMedium?.copyWith(
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ),
                Expanded(
                  child: ListView.separated(
                    padding: const EdgeInsets.fromLTRB(12, 0, 12, 16),
                    itemCount: groups.length,
                    separatorBuilder: (_, _) => const SizedBox(height: 6),
                    itemBuilder: (_, idx) {
                      final group = groups[idx];
                      final preferred = group.preferredTranslation(
                        preferredLangKey: currentLang,
                      );
                      final isCurrent = group.logicalKey == currentKey;
                      return Card(
                        color: isCurrent
                            ? theme.colorScheme.primaryContainer.withValues(
                                alpha: 0.45,
                              )
                            : null,
                        child: ListTile(
                          dense: true,
                          leading: Icon(
                            isCurrent
                                ? Icons.play_circle_filled
                                : Icons.menu_book_outlined,
                            color: isCurrent
                                ? theme.colorScheme.primary
                                : theme.colorScheme.onSurfaceVariant,
                          ),
                          title: Text(
                            'Cap. ${group.chapterNumberRaw} — ${preferred.title}',
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                          ),
                          trailing: Wrap(
                            spacing: 4,
                            children: [
                              for (final variant in group.translations)
                                ActionChip(
                                  visualDensity: VisualDensity.compact,
                                  label: Text(
                                    formatChapterLanguageBadge(
                                      variant.language,
                                    ),
                                    style: const TextStyle(fontSize: 11),
                                  ),
                                  onPressed: () {
                                    Navigator.of(ctx).pop();
                                    if (variant.coordinate !=
                                        widget.chapter.coordinate) {
                                      _openChapter(variant);
                                    }
                                  },
                                ),
                            ],
                          ),
                          onTap: () {
                            Navigator.of(ctx).pop();
                            if (preferred.coordinate !=
                                widget.chapter.coordinate) {
                              _openChapter(preferred);
                            }
                          },
                        ),
                      );
                    },
                  ),
                ),
              ],
            ),
          ),
        );
      },
    );
  }

  void _openSettingsSheet() {
    _stopAutoScroll();
    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setModalState) {
          final theme = Theme.of(ctx);
          final colorSettings = _extra.colorSettings;

          return SafeArea(
            child: ConstrainedBox(
              constraints: BoxConstraints(
                maxHeight: MediaQuery.sizeOf(ctx).height * 0.82,
              ),
              child: SingleChildScrollView(
                padding: const EdgeInsets.fromLTRB(16, 4, 16, 24),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Expanded(
                          child: Text(
                            'Configurações do leitor',
                            style: theme.textTheme.titleMedium?.copyWith(
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                        ),
                        Chip(
                          avatar: const Icon(Icons.layers_outlined, size: 15),
                          label: Text(
                            _sourceLabel,
                            style: const TextStyle(fontSize: 11),
                          ),
                          visualDensity: VisualDensity.compact,
                        ),
                      ],
                    ),
                    const SizedBox(height: 12),
                    Text('Modo de leitura', style: theme.textTheme.labelLarge),
                    const SizedBox(height: 6),
                    Wrap(
                      spacing: 8,
                      runSpacing: 8,
                      children: ReaderViewMode.values.map((m) {
                        return ChoiceChip(
                          label: Text(m.label),
                          selected: _mode == m,
                          onSelected: (_) {
                            setState(() {
                              _mode = m;
                              final targetViewIdx = m.isDoublePage
                                  ? _currentPage ~/ 2
                                  : _currentPage;
                              if (_pageController.hasClients && !m.isVertical) {
                                _pageController.jumpToPage(targetViewIdx);
                              }
                            });
                            setModalState(() {});
                            ref
                                .read(appPreferencesProvider.notifier)
                                .setPreferredReaderMode(m.name);
                          },
                        );
                      }).toList(),
                    ),
                    const SizedBox(height: 12),
                    Text('Zonas de toque', style: theme.textTheme.labelLarge),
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
                    if (_mode.isVertical) ...[
                      Row(
                        children: [
                          const Icon(Icons.fit_screen_outlined, size: 18),
                          const SizedBox(width: 8),
                          Text(
                            'Margem lateral (${(_extra.webtoonSidePadding * 100).round()}%)',
                          ),
                          Expanded(
                            child: Slider(
                              value: _extra.webtoonSidePadding,
                              min: 0.0,
                              max: 0.24,
                              divisions: 12,
                              onChanged: (val) {
                                _updateExtra(
                                  _extra.copyWith(webtoonSidePadding: val),
                                );
                                setModalState(() {});
                              },
                            ),
                          ),
                        ],
                      ),
                      Row(
                        children: [
                          const Icon(Icons.speed_outlined, size: 18),
                          const SizedBox(width: 8),
                          Text(
                            'Auto-scroll (${_extra.autoScrollSpeed.toStringAsFixed(1)}x)',
                          ),
                          Expanded(
                            child: Slider(
                              value: _extra.autoScrollSpeed,
                              min: 0.5,
                              max: 3.0,
                              divisions: 10,
                              onChanged: (val) {
                                _updateExtra(
                                  _extra.copyWith(autoScrollSpeed: val),
                                );
                                setModalState(() {});
                              },
                            ),
                          ),
                        ],
                      ),
                    ],
                    SwitchListTile(
                      contentPadding: EdgeInsets.zero,
                      title: const Text('Barra discreta de página'),
                      subtitle: const Text(
                        'Mostra página/capítulo mesmo com o HUD oculto',
                      ),
                      value: _extra.showPersistentFooter,
                      onChanged: (val) {
                        _updateExtra(_extra.copyWith(showPersistentFooter: val));
                        setModalState(() {});
                      },
                    ),
                    SwitchListTile(
                      contentPadding: EdgeInsets.zero,
                      title: const Text('Economia de dados (Data Saver)'),
                      subtitle: const Text(
                        'Usa imagens leves ao resolver capítulos do MangaDex',
                      ),
                      value: _extra.dataSaver,
                      onChanged: (val) {
                        _updateExtra(_extra.copyWith(dataSaver: val));
                        setModalState(() {});
                        if (widget.chapter.pages.isEmpty) {
                          unawaited(_resolvePages(forceRefresh: true));
                        }
                      },
                    ),
                    const Divider(height: 20),
                    Row(
                      children: [
                        Expanded(
                          child: Text(
                            'Filtros de cor (estilo Kotatsu)',
                            style: theme.textTheme.labelLarge,
                          ),
                        ),
                        if (!colorSettings.isIdentity || _nightDimOpacity > 0)
                          TextButton(
                            onPressed: () {
                              setState(() => _nightDimOpacity = 0.0);
                              ref
                                  .read(appPreferencesProvider.notifier)
                                  .setReaderNightDimOpacity(0.0);
                              _updateExtra(
                                _extra.copyWith(
                                  colorSettings: const ReaderColorSettings(),
                                ),
                              );
                              setModalState(() {});
                            },
                            child: const Text('Resetar'),
                          ),
                      ],
                    ),
                    const SizedBox(height: 6),
                    Wrap(
                      spacing: 8,
                      runSpacing: 8,
                      children: [
                        FilterChip(
                          label: const Text('Escala de cinza'),
                          selected: colorSettings.grayscale,
                          onSelected: (v) {
                            _updateExtra(
                              _extra.copyWith(
                                colorSettings: colorSettings.copyWith(
                                  grayscale: v,
                                ),
                              ),
                            );
                            setModalState(() {});
                          },
                        ),
                        FilterChip(
                          label: const Text('Inverter cores'),
                          selected: colorSettings.invertColors,
                          onSelected: (v) {
                            _updateExtra(
                              _extra.copyWith(
                                colorSettings: colorSettings.copyWith(
                                  invertColors: v,
                                ),
                              ),
                            );
                            setModalState(() {});
                          },
                        ),
                        FilterChip(
                          label: const Text('Sépia'),
                          selected: colorSettings.sepia,
                          onSelected: (v) {
                            _updateExtra(
                              _extra.copyWith(
                                colorSettings: colorSettings.copyWith(sepia: v),
                              ),
                            );
                            setModalState(() {});
                          },
                        ),
                      ],
                    ),
                    const SizedBox(height: 8),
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
                    Row(
                      children: [
                        const Icon(Icons.wb_sunny_outlined, size: 18),
                        const SizedBox(width: 8),
                        const Text('Brilho'),
                        Expanded(
                          child: Slider(
                            value: colorSettings.brightness,
                            min: -0.4,
                            max: 0.4,
                            onChanged: (val) {
                              _updateExtra(
                                _extra.copyWith(
                                  colorSettings: colorSettings.copyWith(
                                    brightness: val,
                                  ),
                                ),
                              );
                              setModalState(() {});
                            },
                          ),
                        ),
                      ],
                    ),
                    Row(
                      children: [
                        const Icon(Icons.contrast, size: 18),
                        const SizedBox(width: 8),
                        const Text('Contraste'),
                        Expanded(
                          child: Slider(
                            value: colorSettings.contrast,
                            min: 0.6,
                            max: 1.6,
                            onChanged: (val) {
                              _updateExtra(
                                _extra.copyWith(
                                  colorSettings: colorSettings.copyWith(
                                    contrast: val,
                                  ),
                                ),
                              );
                              setModalState(() {});
                            },
                          ),
                        ),
                      ],
                    ),
                  ],
                ),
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
    final colorMatrix = _extra.colorSettings.buildColorMatrix();

    Widget readerContent;
    if (_isResolvingPages) {
      readerContent = Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const CircularProgressIndicator(),
            const SizedBox(height: 14),
            Text(
              'Buscando páginas do capítulo...',
              style: TextStyle(color: Colors.white.withValues(alpha: 0.85)),
            ),
          ],
        ),
      );
    } else if (_totalPages > 0) {
      final rawPagesWidget = _mode.isVertical
          ? _buildVerticalReader(nextChapter)
          : _mode.isDoublePage
          ? _buildDoublePageReader(nextChapter)
          : _buildHorizontalReader(nextChapter);
      readerContent = colorMatrix != null
          ? ColorFiltered(
              colorFilter: ColorFilter.matrix(colorMatrix),
              child: rawPagesWidget,
            )
          : rawPagesWidget;
    } else if (_isExternalOnly) {
      readerContent = _ExternalChapterView(
        chapter: widget.chapter,
        errorMessage: _resolveError,
        translations: translations,
        onSelectTranslation: (alt) => _openChapter(alt),
        onRetryResolve: ref
                .read(chapterPageResolverProvider)
                .canResolveRemotely(work: widget.work, chapter: widget.chapter)
            ? () => _resolvePages(forceRefresh: true)
            : null,
        onOpenComments: _openChapterCommentsSheet,
      );
    } else {
      readerContent = Center(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                _resolveError ??
                    'Este capítulo ainda não possui páginas anexadas.',
                textAlign: TextAlign.center,
                style: TextStyle(color: Colors.white.withValues(alpha: 0.85)),
              ),
              if (ref
                  .read(chapterPageResolverProvider)
                  .canResolveRemotely(
                    work: widget.work,
                    chapter: widget.chapter,
                  )) ...[
                const SizedBox(height: 12),
                OutlinedButton.icon(
                  onPressed: () => _resolvePages(forceRefresh: true),
                  icon: const Icon(Icons.refresh),
                  label: const Text('Tentar novamente'),
                ),
              ],
            ],
          ),
        ),
      );
    }

    return KeyboardListener(
      focusNode: _keyboardFocusNode,
      autofocus: true,
      onKeyEvent: _handleKeyEvent,
      child: Scaffold(
        backgroundColor: bgColor,
        body: Stack(
          fit: StackFit.expand,
          children: [
            Positioned.fill(child: readerContent),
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
                  hasChaptersList: widget.allChapters.length > 1,
                  onOpenChaptersList: _openChaptersListSheet,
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
            if (!_showChrome && _extra.showPersistentFooter && _totalPages > 0)
              Positioned(
                right: 12,
                bottom: 12,
                child: SafeArea(
                  top: false,
                  child: IgnorePointer(
                    child: Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 10,
                        vertical: 4,
                      ),
                      decoration: BoxDecoration(
                        color: Colors.black.withValues(alpha: 0.62),
                        borderRadius: BorderRadius.circular(12),
                      ),
                      child: Text(
                        '${_currentPage + 1}/$_totalPages • Cap. ${widget.chapter.chapterNumberRaw} • ${formatChapterLanguageBadge(widget.chapter.language)}',
                        style: const TextStyle(
                          color: Colors.white70,
                          fontSize: 11,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ),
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
                    showAutoScroll: _mode.isVertical,
                    isAutoScrolling: _isAutoScrolling,
                    onToggleAutoScroll: _toggleAutoScroll,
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
      ),
    );
  }

  Widget _buildVerticalReader(ChapterEntity? nextChapter) {
    final sidePadding =
        MediaQuery.sizeOf(context).width * _extra.webtoonSidePadding;
    return InteractiveViewer(
      transformationController: _zoomController,
      panEnabled: _isZoomed,
      minScale: 1.0,
      maxScale: 3.0,
      child: NotificationListener<UserScrollNotification>(
        onNotification: (_) {
          if (_isAutoScrolling) _stopAutoScroll();
          return false;
        },
        child: GestureDetector(
          behavior: HitTestBehavior.translucent,
          onTapUp: _handleTapUp,
          onDoubleTapDown: (details) =>
              _lastDoubleTapLocalPosition = details.localPosition,
          onDoubleTap: _handleDoubleTap,
          child: ListView.builder(
            controller: _scrollController,
            padding: EdgeInsets.symmetric(horizontal: sidePadding),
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
                asset: _resolvedPages[index],
                pageNumber: index + 1,
              );
            },
          ),
        ),
      ),
    );
  }

  Widget _buildHorizontalReader(ChapterEntity? nextChapter) {
    return PageView.builder(
      controller: _pageController,
      physics: _isZoomed
          ? const NeverScrollableScrollPhysics()
          : const PageScrollPhysics(),
      reverse: _mode.isRtl,
      onPageChanged: _onPageViewChanged,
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
                  asset: _resolvedPages[index],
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

  Widget _buildDoublePageReader(ChapterEntity? nextChapter) {
    final spreadCount = _pageViewItemCount;
    final isRtl = _mode.isRtl;

    return PageView.builder(
      controller: _pageController,
      physics: _isZoomed
          ? const NeverScrollableScrollPhysics()
          : const PageScrollPhysics(),
      reverse: isRtl,
      onPageChanged: _onPageViewChanged,
      itemCount: spreadCount + 1,
      itemBuilder: (context, spreadIndex) {
        if (spreadIndex == spreadCount) {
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

        final firstIndex = spreadIndex * 2;
        final secondIndex = firstIndex + 1;
        final hasSecond = secondIndex < _totalPages;

        final firstWidget = Expanded(
          child: Center(
            child: _ResilientPageImage(
              asset: _resolvedPages[firstIndex],
              pageNumber: firstIndex + 1,
              fit: BoxFit.contain,
            ),
          ),
        );
        final secondWidget = hasSecond
            ? Expanded(
                child: Center(
                  child: _ResilientPageImage(
                    asset: _resolvedPages[secondIndex],
                    pageNumber: secondIndex + 1,
                    fit: BoxFit.contain,
                  ),
                ),
              )
            : null;

        final children = secondWidget == null
            ? <Widget>[firstWidget]
            : isRtl
            ? <Widget>[secondWidget, firstWidget]
            : <Widget>[firstWidget, secondWidget];

        return InteractiveViewer(
          transformationController: spreadIndex == (_currentPage ~/ 2)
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
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: children,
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
    final aspect = widget.asset.aspectRatio ?? 0.68;
    final cacheWidth = ImageMemoryTuning.computeOptimalPageCacheWidth(
      context,
      maxWidthPx: config.maxDecodedImageWidthPx,
    );

    if (widget.asset.isLocalFile) {
      final localProvider = buildOfflinePageImageProvider(
        widget.asset.localFilePath!,
        cacheWidth: cacheWidth,
      );
      if (localProvider != null) {
        return Image(
          image: localProvider,
          fit: widget.fit,
          width: double.infinity,
          filterQuality: FilterQuality.medium,
          errorBuilder: (_, _, _) => AspectRatio(
            aspectRatio: aspect,
            child: Container(
              color: const Color(0xFF1A1A22),
              alignment: Alignment.center,
              child: Text(
                'Arquivo offline ausente (pág. ${widget.pageNumber})',
                style: const TextStyle(color: Colors.white70),
              ),
            ),
          ),
        );
      }
    }

    final candidates = ref
        .read(blossomClientProvider)
        .resolveCandidateUrls(
          widget.asset,
          extraBlossomServers: config.blossomServers,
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
  final bool hasChaptersList;
  final VoidCallback onOpenChaptersList;
  final ValueChanged<ChapterEntity> onSelectTranslation;
  final VoidCallback onBack;
  final VoidCallback onOpenSettings;
  final VoidCallback onOpenComments;

  const _ReaderTopBar({
    required this.title,
    required this.subtitle,
    required this.currentChapter,
    required this.translations,
    required this.hasChaptersList,
    required this.onOpenChaptersList,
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
              if (hasChaptersList)
                IconButton(
                  tooltip: 'Lista de capítulos',
                  icon: const Icon(Icons.list_alt_rounded, color: Colors.white),
                  onPressed: onOpenChaptersList,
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
  final bool showAutoScroll;
  final bool isAutoScrolling;
  final VoidCallback onToggleAutoScroll;
  final ValueChanged<int> onJumpToPage;
  final VoidCallback? onPreviousChapter;
  final VoidCallback? onNextChapter;

  const _ReaderBottomBar({
    required this.currentPage,
    required this.totalPages,
    required this.showAutoScroll,
    required this.isAutoScrolling,
    required this.onToggleAutoScroll,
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
              if (showAutoScroll)
                IconButton(
                  tooltip: isAutoScrolling
                      ? 'Pausar auto-scroll'
                      : 'Iniciar auto-scroll',
                  icon: Icon(
                    isAutoScrolling
                        ? Icons.pause_circle_outline
                        : Icons.play_circle_outline,
                    color: Colors.white,
                  ),
                  onPressed: onToggleAutoScroll,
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
  final String? errorMessage;
  final List<ChapterEntity> translations;
  final ValueChanged<ChapterEntity> onSelectTranslation;
  final VoidCallback? onRetryResolve;
  final VoidCallback onOpenComments;

  const _ExternalChapterView({
    required this.chapter,
    this.errorMessage,
    this.translations = const [],
    required this.onSelectTranslation,
    this.onRetryResolve,
    required this.onOpenComments,
  });

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final url = chapter.externalUrl;
    final otherTranslations = translations
        .where((t) => t.coordinate != chapter.coordinate)
        .toList(growable: false);

    return Center(
      child: SingleChildScrollView(
        padding: const EdgeInsets.all(24),
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 460),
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
                    textAlign: TextAlign.center,
                    style: Theme.of(context).textTheme.titleMedium?.copyWith(
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                  const SizedBox(height: 6),
                  Text(
                    'Este capítulo não possui páginas hospedadas diretamente no NOSTR/MangaDex — a editora disponibiliza a leitura no link oficial abaixo.',
                    textAlign: TextAlign.center,
                    style: Theme.of(context).textTheme.bodySmall?.copyWith(
                      color: Theme.of(context).colorScheme.onSurfaceVariant,
                    ),
                  ),
                  if (errorMessage != null) ...[
                    const SizedBox(height: 8),
                    Text(
                      errorMessage!,
                      textAlign: TextAlign.center,
                      style: Theme.of(context).textTheme.bodySmall?.copyWith(
                        color: Theme.of(context).colorScheme.error,
                      ),
                    ),
                  ],
                  const SizedBox(height: 8),
                  SelectableText(
                    url ?? '',
                    textAlign: TextAlign.center,
                    style: Theme.of(context).textTheme.bodySmall,
                  ),
                  const SizedBox(height: 16),
                  Wrap(
                    spacing: 10,
                    runSpacing: 8,
                    alignment: WrapAlignment.center,
                    children: [
                      if (url != null && url.isNotEmpty) ...[
                        FilledButton.icon(
                          onPressed: () async {
                            final ok = await ref.read(
                              safeInAppUrlLauncherProvider,
                            )(url);
                            if (!ok && context.mounted) {
                              ScaffoldMessenger.of(context).showSnackBar(
                                const SnackBar(
                                  content: Text(
                                    'Não foi possível abrir o leitor integrado.',
                                  ),
                                ),
                              );
                            }
                          },
                          icon: const Icon(Icons.chrome_reader_mode_outlined),
                          label: const Text('Ler no navegador integrado'),
                        ),
                        OutlinedButton.icon(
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
                      ],
                      if (onRetryResolve != null)
                        OutlinedButton.icon(
                          onPressed: onRetryResolve,
                          icon: const Icon(Icons.refresh),
                          label: const Text('Buscar páginas'),
                        ),
                      OutlinedButton.icon(
                        onPressed: onOpenComments,
                        icon: const Icon(Icons.forum_outlined),
                        label: const Text('Abrir discussão do capítulo'),
                      ),
                    ],
                  ),
                  if (otherTranslations.isNotEmpty) ...[
                    const Divider(height: 24),
                    Text(
                      'Tentar outro idioma deste capítulo:',
                      style: Theme.of(context).textTheme.labelMedium,
                    ),
                    const SizedBox(height: 8),
                    Wrap(
                      spacing: 8,
                      runSpacing: 6,
                      alignment: WrapAlignment.center,
                      children: [
                        for (final alt in otherTranslations)
                          ActionChip(
                            avatar: const Icon(Icons.translate, size: 15),
                            label: Text(
                              formatChapterLanguageBadge(alt.language),
                            ),
                            onPressed: () => onSelectTranslation(alt),
                          ),
                      ],
                    ),
                  ],
                ],
              ),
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
          content: Text(
            'Entre com sua conta NOSTR na aba Perfil para comentar.',
          ),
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
