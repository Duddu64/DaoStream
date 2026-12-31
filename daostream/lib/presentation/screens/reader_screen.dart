import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/performance/image_memory_tuning.dart';
import '../../core/providers/network.dart';
import '../../data/services/chapter_page_resolver.dart';
import '../../data/services/device_hardware_service.dart';
import '../../data/services/offline_chapter_storage.dart';
import '../../domain/entities/chapter.dart';
import '../../domain/entities/work.dart';
import '../controllers/library_controller.dart';
import '../controllers/monetization_controller.dart';
import '../controllers/offline_download_controller.dart';
import '../controllers/page_bookmarks_controller.dart';
import '../controllers/preferences_controller.dart';
import '../theme/reader_settings.dart';
import '../utils/chapter_grouping.dart';
import '../widgets/reader/reader_bars.dart';
import '../widgets/reader/reader_comments_sheet.dart';
import '../widgets/reader/reader_page_actions_sheet.dart';
import '../widgets/reader/reader_page_image.dart';
import '../widgets/reader/reader_sheets.dart';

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
  late final IDeviceHardwareService _deviceHardware;
  StreamSubscription<VolumeKeyDirection>? _volumeKeySub;
  final Set<int> _precachedPageIndices = <int>{};

  // Leitor Mobile Pro: brilho por gesto na borda esquerda + puxar p/ próximo cap.
  double _screenBrightness = 0.5;
  bool _brightnessLoaded = false;
  bool _showBrightnessHud = false;
  Timer? _brightnessHudTimer;
  double _pullNextProgress = 0.0;
  bool _pullNextArmed = false;
  bool _didTriggerPullNext = false;
  bool _didAutoDeleteReadDownload = false;

  BoxFit get _pageBoxFit => switch (_extra.scaleMode) {
    ReaderScaleMode.fitScreen => BoxFit.contain,
    ReaderScaleMode.fitWidth => BoxFit.fitWidth,
    ReaderScaleMode.fitHeight => BoxFit.fitHeight,
    ReaderScaleMode.stretch => BoxFit.cover,
  };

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
    _deviceHardware = ref.read(deviceHardwareServiceProvider);
    _syncDeviceModes();
    _volumeKeySub = _deviceHardware.volumeKeys.listen(_handleVolumeKey);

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
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _preloadUpcomingPages(_currentPage);
      });
    }
  }

  void _syncDeviceModes() {
    unawaited(_deviceHardware.setKeepScreenOn(_extra.keepScreenOn));
    unawaited(
      _deviceHardware.setVolumeKeysNavigation(_extra.volumeKeysNavigation),
    );
    unawaited(_deviceHardware.setPreferredOrientation(_extra.orientationMode));
    unawaited(
      _deviceHardware.setImmersiveFullscreen(
        !_showChrome && _extra.immersiveFullscreen,
      ),
    );
  }

  Future<void> _onBrightnessDragStart(DragStartDetails details) async {
    _stopAutoScroll();
    _brightnessHudTimer?.cancel();
    if (!_brightnessLoaded) {
      final current = await _deviceHardware.getScreenBrightness();
      if (!mounted) return;
      _screenBrightness = current;
      _brightnessLoaded = true;
    }
    if (mounted) {
      setState(() => _showBrightnessHud = true);
    }
  }

  void _onBrightnessDragUpdate(DragUpdateDetails details) {
    final screenH = MediaQuery.sizeOf(context).height;
    final scale = (screenH > 0 ? screenH * 0.55 : 360.0);
    final delta = -details.delta.dy / scale;
    final next = (_screenBrightness + delta).clamp(0.02, 1.0);
    if ((next - _screenBrightness).abs() >= 0.004 || !_showBrightnessHud) {
      setState(() {
        _screenBrightness = next;
        _showBrightnessHud = true;
      });
      unawaited(_deviceHardware.setScreenBrightness(next));
    }
  }

  void _onBrightnessDragEnd(DragEndDetails details) {
    _brightnessHudTimer?.cancel();
    _brightnessHudTimer = Timer(const Duration(milliseconds: 900), () {
      if (mounted) {
        setState(() => _showBrightnessHud = false);
      }
    });
  }

  Future<void> _toggleCurrentPageBookmark([int? explicitIndex]) async {
    final idx = explicitIndex ?? _currentPage;
    if (idx < 0 || idx >= _resolvedPages.length) return;
    final asset = _resolvedPages[idx];
    final added = await ref
        .read(pageBookmarksProvider.notifier)
        .toggleBookmark(
          work: widget.work,
          chapter: widget.chapter,
          pageIndex: idx,
          imageUrl: asset.url,
        );
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(
          added
              ? 'Página ${idx + 1} marcada nos favoritos!'
              : 'Marcador da página ${idx + 1} removido.',
        ),
        duration: const Duration(seconds: 2),
      ),
    );
  }

  void _openBookmarksListSheet() {
    _stopAutoScroll();
    final workKey = widget.work.coordinate.toTagValue();
    final bookmarks = ref.read(pageBookmarksProvider).forWork(workKey);
    showReaderBookmarksSheet(
      context: context,
      bookmarks: bookmarks,
      onSelectBookmark: (bm) {
        if (bm.chapterCoordinate == widget.chapter.coordinate) {
          _jumpToPage(bm.pageIndex);
          return;
        }
        ChapterEntity? target;
        for (final ch in widget.allChapters) {
          if (ch.coordinate == bm.chapterCoordinate) {
            target = ch;
            break;
          }
        }
        if (target != null) {
          _openChapter(target, initialPage: bm.pageIndex);
        }
      },
      onRemoveBookmark: (bm) {
        unawaited(
          ref.read(pageBookmarksProvider.notifier).removeBookmark(bm.id),
        );
      },
    );
  }

  void _openPageActions(int pageIndex) {
    if (pageIndex < 0 || pageIndex >= _resolvedPages.length) return;
    _stopAutoScroll();
    unawaited(HapticFeedback.selectionClick());
    final chapterKey = widget.chapter.coordinate.toTagValue();
    final isBookmarked = ref
        .read(pageBookmarksProvider)
        .isBookmarked(chapterKey, pageIndex);
    unawaited(
      showReaderPageActionsSheet(
        context: context,
        ref: ref,
        work: widget.work,
        chapter: widget.chapter,
        pageAsset: _resolvedPages[pageIndex],
        pageNumber: pageIndex + 1,
        onOpenComments: _openChapterCommentsSheet,
        isPageBookmarked: isBookmarked,
        onToggleBookmark: () => unawaited(_toggleCurrentPageBookmark(pageIndex)),
        onOpenBookmarksList: _openBookmarksListSheet,
      ),
    );
  }

  void _setShowChrome(bool visible) {
    if (_showChrome == visible) return;
    setState(() => _showChrome = visible);
    unawaited(
      _deviceHardware.setImmersiveFullscreen(
        !visible && _extra.immersiveFullscreen,
      ),
    );
  }

  void _handleVolumeKey(VolumeKeyDirection direction) {
    if (!mounted || !_extra.volumeKeysNavigation || _totalPages == 0) return;
    _stopAutoScroll();
    _stepNavigation(goNext: direction == VolumeKeyDirection.down);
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
    _syncDeviceModes();
    unawaited(ref.read(appPreferencesProvider.notifier).setReaderExtra(next));
  }

  void _toggleAutoScroll() {
    if (_isAutoScrolling) {
      _stopAutoScroll();
      return;
    }
    if (!_mode.isVertical || _totalPages == 0) return;

    setState(() => _isAutoScrolling = true);
    _setShowChrome(false);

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
    if (goNext &&
        currentViewIdx >= _pageViewItemCount &&
        _extra.pullToNextChapter) {
      final nextChapter = _adjacentChapter(1);
      if (nextChapter != null) {
        _openChapter(nextChapter, fromChapterEnd: true);
        return;
      }
    }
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
      _setShowChrome(true);
      return;
    }

    if (_tapZoneMode == ReaderTapZoneMode.disabled) {
      _setShowChrome(!_showChrome);
      return;
    }

    final width = MediaQuery.sizeOf(context).width;
    if (width <= 0) {
      _setShowChrome(!_showChrome);
      return;
    }

    final relX = details.globalPosition.dx / width;
    if (relX >= 0.30 && relX <= 0.70) {
      _setShowChrome(!_showChrome);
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
      _setShowChrome(!_showChrome);
    }
  }

  @override
  void dispose() {
    _stopAutoScroll();
    _brightnessHudTimer?.cancel();
    _volumeKeySub?.cancel();
    unawaited(_deviceHardware.setVolumeKeysNavigation(false));
    unawaited(_deviceHardware.setKeepScreenOn(false));
    unawaited(_deviceHardware.setImmersiveFullscreen(false));
    unawaited(_deviceHardware.setScreenBrightness(null));
    unawaited(
      _deviceHardware.setPreferredOrientation(ReaderOrientationMode.auto),
    );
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
      _preloadUpcomingPages(estimatedPage);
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

    if (reachedEnd &&
        !_didAutoDeleteReadDownload &&
        ref.read(appPreferencesProvider).autoDeleteReadDownloads) {
      final chapterKey = widget.chapter.coordinate.toTagValue();
      if (ref.read(offlineDownloadControllerProvider).isDownloaded(chapterKey)) {
        _didAutoDeleteReadDownload = true;
        unawaited(
          ref
              .read(offlineDownloadControllerProvider.notifier)
              .deleteDownloadedChapter(chapterKey),
        );
      }
    }
  }

  void _preloadUpcomingPages(int currentIndex) {
    if (!mounted || _totalPages == 0) return;
    final blossom = ref.read(blossomClientProvider);
    final config = ref.read(appConfigProvider);
    final targetWidth = ImageMemoryTuning.computeOptimalPageCacheWidth(
      context,
      maxWidthPx: config.maxDecodedImageWidthPx,
    );
    for (var offset = 1; offset <= 3; offset++) {
      final nextIndex = currentIndex + offset;
      if (nextIndex >= _totalPages) break;
      if (!_precachedPageIndices.add(nextIndex)) continue;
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

  void _openChapter(
    ChapterEntity target, {
    int initialPage = 0,
    bool fromChapterEnd = false,
  }) {
    _stopAutoScroll();
    if (fromChapterEnd) {
      unawaited(
        ref.read(monetizationControllerProvider.notifier).onChapterCompleted(),
      );
    }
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
      builder: (_) => ReaderChapterCommentsSheet(
        chapterCoordinate: widget.chapter.coordinate,
        chapterTitle: 'Cap. ${widget.chapter.chapterNumberRaw}',
      ),
    );
  }

  void _openChaptersListSheet() {
    _stopAutoScroll();
    if (widget.allChapters.isEmpty) return;
    showReaderChaptersSheet(
      context: context,
      allChapters: widget.allChapters,
      currentChapter: widget.chapter,
      onOpenChapter: _openChapter,
    );
  }

  void _openSettingsSheet() {
    _stopAutoScroll();
    showReaderSettingsSheet(
      context: context,
      sourceLabel: _sourceLabel,
      getMode: () => _mode,
      getTapZoneMode: () => _tapZoneMode,
      getExtra: () => _extra,
      getAmoledBackground: () => _amoledBackground,
      getNightDimOpacity: () => _nightDimOpacity,
      onModeChanged: (m) {
        setState(() {
          _mode = m;
          final targetViewIdx = m.isDoublePage
              ? _currentPage ~/ 2
              : _currentPage;
          if (_pageController.hasClients && !m.isVertical) {
            _pageController.jumpToPage(targetViewIdx);
          }
        });
        ref
            .read(appPreferencesProvider.notifier)
            .setPreferredReaderMode(m.name);
      },
      onTapZoneChanged: (tz) {
        setState(() => _tapZoneMode = tz);
        ref
            .read(appPreferencesProvider.notifier)
            .setReaderTapZoneMode(tz.name);
      },
      onExtraChanged: _updateExtra,
      onDataSaverChanged: (val) {
        _updateExtra(_extra.copyWith(dataSaver: val));
        if (widget.chapter.pages.isEmpty) {
          unawaited(_resolvePages(forceRefresh: true));
        }
      },
      onAmoledChanged: (val) {
        setState(() => _amoledBackground = val);
        ref
            .read(appPreferencesProvider.notifier)
            .setReaderAmoledBackground(val);
      },
      onNightDimChanged: (val) => setState(() => _nightDimOpacity = val),
      onNightDimChangeEnd: (val) {
        ref
            .read(appPreferencesProvider.notifier)
            .setReaderNightDimOpacity(val);
      },
      onResetColorFilters: () {
        setState(() => _nightDimOpacity = 0.0);
        ref
            .read(appPreferencesProvider.notifier)
            .setReaderNightDimOpacity(0.0);
        _updateExtra(
          _extra.copyWith(colorSettings: const ReaderColorSettings()),
        );
      },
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
    final bookmarksState = ref.watch(pageBookmarksProvider);
    final chapterKey = widget.chapter.coordinate.toTagValue();
    final isCurrentPageBookmarked =
        _totalPages > 0 &&
        bookmarksState.isBookmarked(chapterKey, _currentPage);
    final workBookmarksCount = bookmarksState
        .forWork(widget.work.coordinate.toTagValue())
        .length;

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
      readerContent = ReaderExternalChapterView(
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
            if (_extra.brightnessEdgeGesture && _totalPages > 0 && !_isZoomed)
              Positioned(
                left: 0,
                top: 84,
                bottom: 84,
                width: 34,
                child: GestureDetector(
                  key: const ValueKey<String>('reader_brightness_edge'),
                  behavior: HitTestBehavior.translucent,
                  onVerticalDragStart: _onBrightnessDragStart,
                  onVerticalDragUpdate: _onBrightnessDragUpdate,
                  onVerticalDragEnd: _onBrightnessDragEnd,
                ),
              ),
            if (_nightDimOpacity > 0)
              Positioned.fill(
                child: IgnorePointer(
                  child: ColoredBox(
                    color: Colors.black.withValues(alpha: _nightDimOpacity),
                  ),
                ),
              ),
            if (_showBrightnessHud)
              Positioned(
                left: 22,
                top: 0,
                bottom: 0,
                child: IgnorePointer(
                  child: Center(
                    child: Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 10,
                        vertical: 14,
                      ),
                      decoration: BoxDecoration(
                        color: Colors.black.withValues(alpha: 0.78),
                        borderRadius: BorderRadius.circular(24),
                        border: Border.all(
                          color: Colors.white.withValues(alpha: 0.16),
                        ),
                      ),
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          const Icon(
                            Icons.wb_sunny_rounded,
                            color: Colors.amberAccent,
                            size: 18,
                          ),
                          const SizedBox(height: 8),
                          SizedBox(
                            width: 6,
                            height: 110,
                            child: ClipRRect(
                              borderRadius: BorderRadius.circular(4),
                              child: RotatedBox(
                                quarterTurns: 3,
                                child: LinearProgressIndicator(
                                  value: _screenBrightness,
                                  backgroundColor: Colors.white24,
                                  valueColor:
                                      const AlwaysStoppedAnimation<Color>(
                                        Colors.amberAccent,
                                      ),
                                ),
                              ),
                            ),
                          ),
                          const SizedBox(height: 8),
                          Text(
                            '${(_screenBrightness * 100).round()}%',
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
                ),
              ),
            if (_pullNextProgress > 0.05 && nextChapter != null)
              Positioned(
                left: 24,
                right: 24,
                bottom: _showChrome ? 92 : 28,
                child: IgnorePointer(
                  child: Center(
                    child: Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 16,
                        vertical: 10,
                      ),
                      decoration: BoxDecoration(
                        color: _pullNextArmed
                            ? Theme.of(context).colorScheme.primary
                            : Colors.black.withValues(alpha: 0.82),
                        borderRadius: BorderRadius.circular(20),
                      ),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          SizedBox(
                            width: 18,
                            height: 18,
                            child: CircularProgressIndicator(
                              strokeWidth: 2.2,
                              value: _pullNextProgress.clamp(0.0, 1.0),
                              color: Colors.white,
                            ),
                          ),
                          const SizedBox(width: 10),
                          Text(
                            _pullNextArmed
                                ? 'Solte para ir ao Cap. ${nextChapter.chapterNumberRaw}'
                                : 'Puxe para o próximo capítulo...',
                            style: const TextStyle(
                              color: Colors.white,
                              fontSize: 12,
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                        ],
                      ),
                    ),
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
                child: ReaderTopBar(
                  title: widget.work.title,
                  subtitle:
                      'Cap. ${widget.chapter.chapterNumberRaw} • ${formatChapterLanguageBadge(widget.chapter.language)} • ${_mode.label}',
                  currentChapter: widget.chapter,
                  translations: translations,
                  hasChaptersList: widget.allChapters.length > 1,
                  isCurrentPageBookmarked: isCurrentPageBookmarked,
                  workBookmarksCount: workBookmarksCount,
                  onTogglePageBookmark: _totalPages > 0
                      ? () => unawaited(_toggleCurrentPageBookmark())
                      : null,
                  onOpenBookmarksList: _openBookmarksListSheet,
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
                  child: ReaderBottomBar(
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
      child: NotificationListener<ScrollNotification>(
        onNotification: (notification) {
          if (notification is UserScrollNotification && _isAutoScrolling) {
            _stopAutoScroll();
          }
          if (nextChapter != null &&
              _extra.pullToNextChapter &&
              !_didTriggerPullNext) {
            if (notification is OverscrollNotification &&
                notification.overscroll > 0) {
              final nextProgress =
                  (_pullNextProgress + notification.overscroll / 95.0).clamp(
                    0.0,
                    1.2,
                  );
              final nowArmed = nextProgress >= 1.0;
              if (nowArmed && !_pullNextArmed) {
                unawaited(HapticFeedback.mediumImpact());
              }
              setState(() {
                _pullNextProgress = nextProgress;
                _pullNextArmed = nowArmed;
              });
            } else if (notification is ScrollEndNotification &&
                _pullNextProgress > 0) {
              final shouldOpen = _pullNextArmed;
              setState(() {
                _pullNextProgress = 0.0;
                _pullNextArmed = false;
              });
              if (shouldOpen) {
                _didTriggerPullNext = true;
                _openChapter(nextChapter, fromChapterEnd: true);
              }
            }
          }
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
                return ReaderChapterEndCard(
                  chapter: widget.chapter,
                  nextChapter: nextChapter,
                  workSlug: widget.work.id,
                  workTitle: widget.work.title,
                  onOpenComments: _openChapterCommentsSheet,
                  onNextChapter: nextChapter != null
                      ? () => _openChapter(nextChapter, fromChapterEnd: true)
                      : null,
                );
              }
              return GestureDetector(
                behavior: HitTestBehavior.translucent,
                onLongPress: () => _openPageActions(index),
                child: ReaderPageImage(
                  asset: _resolvedPages[index],
                  pageNumber: index + 1,
                ),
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
            child: ReaderChapterEndCard(
              chapter: widget.chapter,
              nextChapter: nextChapter,
              workSlug: widget.work.id,
              workTitle: widget.work.title,
              onOpenComments: _openChapterCommentsSheet,
              onNextChapter: nextChapter != null
                  ? () => _openChapter(nextChapter, fromChapterEnd: true)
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
            onLongPress: () => _openPageActions(index),
            child: SizedBox.expand(
              child: Center(
                child: ReaderPageImage(
                  asset: _resolvedPages[index],
                  pageNumber: index + 1,
                  fit: _pageBoxFit,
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
            child: ReaderChapterEndCard(
              chapter: widget.chapter,
              nextChapter: nextChapter,
              workSlug: widget.work.id,
              workTitle: widget.work.title,
              onOpenComments: _openChapterCommentsSheet,
              onNextChapter: nextChapter != null
                  ? () => _openChapter(nextChapter, fromChapterEnd: true)
                  : null,
            ),
          );
        }

        final firstIndex = spreadIndex * 2;
        final secondIndex = firstIndex + 1;
        final hasSecond = secondIndex < _totalPages;

        final firstWidget = Expanded(
          child: GestureDetector(
            behavior: HitTestBehavior.translucent,
            onLongPress: () => _openPageActions(firstIndex),
            child: Center(
              child: ReaderPageImage(
                asset: _resolvedPages[firstIndex],
                pageNumber: firstIndex + 1,
                fit: _pageBoxFit,
              ),
            ),
          ),
        );
        final secondWidget = hasSecond
            ? Expanded(
                child: GestureDetector(
                  behavior: HitTestBehavior.translucent,
                  onLongPress: () => _openPageActions(secondIndex),
                  child: Center(
                    child: ReaderPageImage(
                      asset: _resolvedPages[secondIndex],
                      pageNumber: secondIndex + 1,
                      fit: _pageBoxFit,
                    ),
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
