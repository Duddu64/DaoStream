import 'package:flutter/material.dart';

import '../../../domain/entities/chapter.dart';
import '../../../l10n/l10n.dart';
import '../../controllers/page_bookmarks_controller.dart';
import '../../screens/reader_screen.dart';
import '../../theme/reader_settings.dart';
import '../../utils/chapter_grouping.dart';

Future<void> showReaderChaptersSheet({
  required BuildContext context,
  required List<ChapterEntity> allChapters,
  required ChapterEntity currentChapter,
  required ValueChanged<ChapterEntity> onOpenChapter,
}) {
  final groups = groupChaptersByNumber(allChapters);
  final currentKey = chapterLogicalKey(currentChapter);
  final currentLang = normalizeChapterLanguageKey(currentChapter.language);

  return showModalBottomSheet<void>(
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
                                  formatChapterLanguageBadge(variant.language),
                                  style: const TextStyle(fontSize: 11),
                                ),
                                onPressed: () {
                                  Navigator.of(ctx).pop();
                                  if (variant.coordinate !=
                                      currentChapter.coordinate) {
                                    onOpenChapter(variant);
                                  }
                                },
                              ),
                          ],
                        ),
                        onTap: () {
                          Navigator.of(ctx).pop();
                          if (preferred.coordinate !=
                              currentChapter.coordinate) {
                            onOpenChapter(preferred);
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

Future<void> showReaderSettingsSheet({
  required BuildContext context,
  required String sourceLabel,
  required ReaderViewMode Function() getMode,
  required ReaderTapZoneMode Function() getTapZoneMode,
  required ReaderExtraPreferences Function() getExtra,
  required bool Function() getAmoledBackground,
  required double Function() getNightDimOpacity,
  required ValueChanged<ReaderViewMode> onModeChanged,
  required ValueChanged<ReaderTapZoneMode> onTapZoneChanged,
  required ValueChanged<ReaderExtraPreferences> onExtraChanged,
  required ValueChanged<bool> onDataSaverChanged,
  required ValueChanged<bool> onAmoledChanged,
  required ValueChanged<double> onNightDimChanged,
  required ValueChanged<double> onNightDimChangeEnd,
  required VoidCallback onResetColorFilters,
}) {
  return showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    showDragHandle: true,
    builder: (ctx) => StatefulBuilder(
      builder: (ctx, setModalState) {
        final theme = Theme.of(ctx);
        final l10n = ctx.l10n;
        final mode = getMode();
        final tapZoneMode = getTapZoneMode();
        final extra = getExtra();
        final colorSettings = extra.colorSettings;
        final amoledBackground = getAmoledBackground();
        final nightDimOpacity = getNightDimOpacity();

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
                          l10n.readerSettingsTitle,
                          style: theme.textTheme.titleMedium?.copyWith(
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                      ),
                      Chip(
                        avatar: const Icon(Icons.layers_outlined, size: 15),
                        label: Text(
                          sourceLabel,
                          style: const TextStyle(fontSize: 11),
                        ),
                        visualDensity: VisualDensity.compact,
                      ),
                    ],
                  ),
                  const SizedBox(height: 12),
                  Text(l10n.readerReadingMode, style: theme.textTheme.labelLarge),
                  const SizedBox(height: 6),
                  Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    children: ReaderViewMode.values.map((m) {
                      return ChoiceChip(
                        label: Text(m.label),
                        selected: mode == m,
                        onSelected: (_) {
                          onModeChanged(m);
                          setModalState(() {});
                        },
                      );
                    }).toList(),
                  ),
                  const SizedBox(height: 12),
                  Text(l10n.readerTapZones, style: theme.textTheme.labelLarge),
                  const SizedBox(height: 6),
                  Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    children: ReaderTapZoneMode.values.map((tz) {
                      return ChoiceChip(
                        label: Text(tz.label),
                        selected: tapZoneMode == tz,
                        onSelected: (_) {
                          onTapZoneChanged(tz);
                          setModalState(() {});
                        },
                      );
                    }).toList(),
                  ),
                  const SizedBox(height: 12),
                  if (mode.isVertical) ...[
                    Row(
                      children: [
                        const Icon(Icons.fit_screen_outlined, size: 18),
                        const SizedBox(width: 8),
                        Text(
                          'Margem lateral (${(extra.webtoonSidePadding * 100).round()}%)',
                        ),
                        Expanded(
                          child: Slider(
                            value: extra.webtoonSidePadding,
                            min: 0.0,
                            max: 0.24,
                            divisions: 12,
                            onChanged: (val) {
                              onExtraChanged(
                                extra.copyWith(webtoonSidePadding: val),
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
                          'Auto-scroll (${extra.autoScrollSpeed.toStringAsFixed(1)}x)',
                        ),
                        Expanded(
                          child: Slider(
                            value: extra.autoScrollSpeed,
                            min: 0.5,
                            max: 3.0,
                            divisions: 10,
                            onChanged: (val) {
                              onExtraChanged(
                                extra.copyWith(autoScrollSpeed: val),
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
                    title: const Text('Tela cheia imersiva'),
                    subtitle: const Text(
                      'Oculta barra de status e navegação quando o HUD recolhe',
                    ),
                    value: extra.immersiveFullscreen,
                    onChanged: (val) {
                      onExtraChanged(extra.copyWith(immersiveFullscreen: val));
                      setModalState(() {});
                    },
                  ),
                  SwitchListTile(
                    contentPadding: EdgeInsets.zero,
                    title: const Text('Manter tela ligada'),
                    subtitle: const Text(
                      'Evita desligar a tela automaticamente durante a leitura',
                    ),
                    value: extra.keepScreenOn,
                    onChanged: (val) {
                      onExtraChanged(extra.copyWith(keepScreenOn: val));
                      setModalState(() {});
                    },
                  ),
                  SwitchListTile(
                    contentPadding: EdgeInsets.zero,
                    title: const Text('Botões de Volume (+/-) para virar páginas'),
                    subtitle: const Text(
                      'Volume - avança e Volume + volta no celular Android',
                    ),
                    value: extra.volumeKeysNavigation,
                    onChanged: (val) {
                      onExtraChanged(extra.copyWith(volumeKeysNavigation: val));
                      setModalState(() {});
                    },
                  ),
                  SwitchListTile(
                    contentPadding: EdgeInsets.zero,
                    title: const Text('Gesto de brilho na borda esquerda'),
                    subtitle: const Text(
                      'Arraste para cima ou baixo na borda esquerda para ajustar o brilho',
                    ),
                    value: extra.brightnessEdgeGesture,
                    onChanged: (val) {
                      onExtraChanged(
                        extra.copyWith(brightnessEdgeGesture: val),
                      );
                      setModalState(() {});
                    },
                  ),
                  SwitchListTile(
                    contentPadding: EdgeInsets.zero,
                    title: const Text('Transição contínua de capítulo'),
                    subtitle: const Text(
                      'Puxar no fim do capítulo abre automaticamente o próximo',
                    ),
                    value: extra.pullToNextChapter,
                    onChanged: (val) {
                      onExtraChanged(extra.copyWith(pullToNextChapter: val));
                      setModalState(() {});
                    },
                  ),
                  const SizedBox(height: 8),
                  Text('Orientação da tela', style: theme.textTheme.labelLarge),
                  const SizedBox(height: 6),
                  Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    children: ReaderOrientationMode.values.map((o) {
                      return ChoiceChip(
                        label: Text(o.label),
                        selected: extra.orientationMode == o,
                        onSelected: (_) {
                          onExtraChanged(extra.copyWith(orientationMode: o));
                          setModalState(() {});
                        },
                      );
                    }).toList(),
                  ),
                  if (!mode.isVertical) ...[
                    const SizedBox(height: 10),
                    Text(
                      'Escala da página',
                      style: theme.textTheme.labelLarge,
                    ),
                    const SizedBox(height: 6),
                    Wrap(
                      spacing: 8,
                      runSpacing: 8,
                      children: ReaderScaleMode.values.map((s) {
                        return ChoiceChip(
                          label: Text(s.label),
                          selected: extra.scaleMode == s,
                          onSelected: (_) {
                            onExtraChanged(extra.copyWith(scaleMode: s));
                            setModalState(() {});
                          },
                        );
                      }).toList(),
                    ),
                  ],
                  const SizedBox(height: 8),
                  SwitchListTile(
                    contentPadding: EdgeInsets.zero,
                    title: const Text('Barra discreta de página'),
                    subtitle: const Text(
                      'Mostra página/capítulo mesmo com o HUD oculto',
                    ),
                    value: extra.showPersistentFooter,
                    onChanged: (val) {
                      onExtraChanged(extra.copyWith(showPersistentFooter: val));
                      setModalState(() {});
                    },
                  ),
                  SwitchListTile(
                    contentPadding: EdgeInsets.zero,
                    title: const Text('Economia de dados (Data Saver)'),
                    subtitle: const Text(
                      'Usa imagens leves ao resolver capítulos do MangaDex',
                    ),
                    value: extra.dataSaver,
                    onChanged: (val) {
                      onDataSaverChanged(val);
                      setModalState(() {});
                    },
                  ),
                  const Divider(height: 20),
                  Row(
                    children: [
                      Expanded(
                        child: Text(
                          l10n.readerColorFilters,
                          style: theme.textTheme.labelLarge,
                        ),
                      ),
                      if (!colorSettings.isIdentity || nightDimOpacity > 0)
                        TextButton(
                          onPressed: () {
                            onResetColorFilters();
                            setModalState(() {});
                          },
                          child: Text(l10n.readerReset),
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
                          onExtraChanged(
                            extra.copyWith(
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
                          onExtraChanged(
                            extra.copyWith(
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
                          onExtraChanged(
                            extra.copyWith(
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
                    title: Text(l10n.readerAmoledBg),
                    value: amoledBackground,
                    onChanged: (val) {
                      onAmoledChanged(val);
                      setModalState(() {});
                    },
                  ),
                  Row(
                    children: [
                      const Icon(Icons.brightness_low, size: 18),
                      const SizedBox(width: 8),
                      Text(l10n.readerNightFilter),
                      Expanded(
                        child: Slider(
                          value: nightDimOpacity,
                          min: 0.0,
                          max: 0.6,
                          onChanged: (val) {
                            onNightDimChanged(val);
                            setModalState(() {});
                          },
                          onChangeEnd: onNightDimChangeEnd,
                        ),
                      ),
                    ],
                  ),
                  Row(
                    children: [
                      const Icon(Icons.wb_sunny_outlined, size: 18),
                      const SizedBox(width: 8),
                      Text(l10n.readerBrightness),
                      Expanded(
                        child: Slider(
                          value: colorSettings.brightness,
                          min: -0.4,
                          max: 0.4,
                          onChanged: (val) {
                            onExtraChanged(
                              extra.copyWith(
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
                      Text(l10n.readerContrast),
                      Expanded(
                        child: Slider(
                          value: colorSettings.contrast,
                          min: 0.6,
                          max: 1.6,
                          onChanged: (val) {
                            onExtraChanged(
                              extra.copyWith(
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

Future<void> showReaderBookmarksSheet({
  required BuildContext context,
  required List<PageBookmark> bookmarks,
  required ValueChanged<PageBookmark> onSelectBookmark,
  required ValueChanged<PageBookmark> onRemoveBookmark,
}) {
  return showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    showDragHandle: true,
    builder: (ctx) {
      final theme = Theme.of(ctx);
      return SafeArea(
        child: SizedBox(
          height: MediaQuery.sizeOf(ctx).height * 0.55,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 4, 16, 8),
                child: Text(
                  'Páginas marcadas (${bookmarks.length})',
                  style: theme.textTheme.titleMedium?.copyWith(
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ),
              if (bookmarks.isEmpty)
                const Expanded(
                  child: Center(
                    child: Padding(
                      padding: EdgeInsets.all(24),
                      child: Text(
                        'Nenhuma página marcada nesta obra ainda. Toque no ícone de marcador no topo do leitor para salvar cenas favoritas.',
                        textAlign: TextAlign.center,
                      ),
                    ),
                  ),
                )
              else
                Expanded(
                  child: ListView.separated(
                    padding: const EdgeInsets.fromLTRB(12, 0, 12, 16),
                    itemCount: bookmarks.length,
                    separatorBuilder: (_, _) => const SizedBox(height: 6),
                    itemBuilder: (_, idx) {
                      final bm = bookmarks[idx];
                      return Card(
                        child: ListTile(
                          dense: true,
                          leading: const Icon(
                            Icons.bookmark_rounded,
                            color: Colors.amber,
                          ),
                          title: Text(
                            'Cap. ${bm.chapterNumberRaw} • Página ${bm.pageIndex + 1}',
                            style: theme.textTheme.titleSmall?.copyWith(
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                          subtitle: bm.note.isNotEmpty ? Text(bm.note) : null,
                          trailing: IconButton(
                            tooltip: 'Remover marcador',
                            icon: const Icon(Icons.close, size: 18),
                            onPressed: () {
                              Navigator.of(ctx).pop();
                              onRemoveBookmark(bm);
                            },
                          ),
                          onTap: () {
                            Navigator.of(ctx).pop();
                            onSelectBookmark(bm);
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
