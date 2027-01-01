import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/nostr/nostr_parsers.dart';
import '../../data/services/local_file_reader.dart';
import '../../data/services/wallpaper_storage.dart';
import '../controllers/monetization_controller.dart';
import '../controllers/theme_controller.dart';
import '../theme/app_theme.dart';
import '../theme/theme_factory.dart';
import '../widgets/community_theme_store_tab.dart';
import '../widgets/theme_wallpaper_backdrop.dart';
import 'plans_screen.dart';

/// Loja e Estúdio de Temas do DaoStream (**Theme Factory**).
///
/// Permite aplicar pacotes prontos, customizar cor primária e secundária,
/// alternar pacotes de ícones, definir plano de fundo (arte embutida, gradiente,
/// galeria local ou URL `https://`), ajustar escurecimento/transparência e
/// exportar/importar temas em JSON.
class ThemeFactoryScreen extends ConsumerStatefulWidget {
  const ThemeFactoryScreen({super.key});

  @override
  ConsumerState<ThemeFactoryScreen> createState() => _ThemeFactoryScreenState();
}

class _ThemeFactoryScreenState extends ConsumerState<ThemeFactoryScreen> {
  bool _pickingImage = false;

  Future<void> _pickWallpaperFromDevice() async {
    if (_pickingImage) return;
    setState(() => _pickingImage = true);
    try {
      final result = await FilePicker.platform.pickFiles(
        type: FileType.image,
        allowMultiple: false,
        withData: true,
      );
      if (result == null || result.files.isEmpty) return;

      final file = result.files.first;
      LocalImagePayload payload;
      if (file.bytes != null) {
        payload = validateImageBytes(file.bytes!, fileName: file.name);
      } else if (file.path != null && file.path!.isNotEmpty) {
        payload = await readLocalImageFile(file.path!);
      } else {
        throw const FormatException('Não foi possível ler a imagem escolhida.');
      }

      final ext = switch (payload.mimeType) {
        'image/png' => 'png',
        'image/webp' => 'webp',
        'image/avif' => 'avif',
        _ => 'jpg',
      };
      final savedPath = await saveCustomWallpaperBytes(
        payload.bytes,
        extension: ext,
      );
      if (savedPath == null) {
        throw UnsupportedError(
          'Planos de fundo locais em arquivo não são suportados na Web; use uma URL https://.',
        );
      }

      await ref.read(daoThemeConfigProvider.notifier).setWallpaper(
        type: WallpaperSourceType.file,
        value: savedPath,
      );
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Plano de fundo da galeria aplicado!')),
      );
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Erro ao aplicar imagem: $e')),
      );
    } finally {
      if (mounted) setState(() => _pickingImage = false);
    }
  }

  Future<void> _openNetworkWallpaperDialog() async {
    final url = await showDialog<String>(
      context: context,
      builder: (_) => const _NetworkWallpaperDialog(),
    );

    if (url != null && mounted) {
      await ref.read(daoThemeConfigProvider.notifier).setWallpaper(
        type: WallpaperSourceType.network,
        value: url,
      );
    }
  }

  Future<void> _openCustomHexDialog({required bool isPrimary}) async {
    final current = ref.read(daoThemeConfigProvider);
    final hexCurrent =
        (isPrimary ? current.primaryColorValue : current.secondaryColorValue)
            .toRadixString(16)
            .padLeft(8, '0')
            .substring(2)
            .toUpperCase();

    final parsedValue = await showDialog<int>(
      context: context,
      builder: (_) => _CustomHexColorDialog(
        isPrimary: isPrimary,
        initialHex: '#$hexCurrent',
      ),
    );

    if (parsedValue != null && mounted) {
      if (isPrimary) {
        await ref
            .read(daoThemeConfigProvider.notifier)
            .setPrimaryColor(parsedValue);
      } else {
        await ref
            .read(daoThemeConfigProvider.notifier)
            .setSecondaryColor(parsedValue);
      }
    }
  }

  Future<void> _openImportThemeDialog() async {
    final imported = await showDialog<DaoThemeConfig>(
      context: context,
      builder: (_) => const _ImportThemeJsonDialog(),
    );

    if (imported != null && mounted) {
      await ref.read(daoThemeConfigProvider.notifier).setConfig(imported);
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Tema importado e aplicado!')),
      );
    }
  }

  Future<void> _showThemePlusDialog(String featureName) async {
    await showDialog<void>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Recurso do DaoStream Plus'),
        content: Text(
          '$featureName faz parte do Theme Factory completo para apoiadores Plus/Pro (além de remover todos os anúncios). '
          'A leitura e os downloads offline continuam sempre ilimitados.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(),
            child: const Text('Agora não'),
          ),
          FilledButton.icon(
            onPressed: () {
              Navigator.of(ctx).pop();
              Navigator.of(context).push(
                MaterialPageRoute<void>(builder: (_) => const PlansScreen()),
              );
            },
            icon: const Icon(Icons.workspace_premium_outlined, size: 16),
            label: const Text('Ver planos'),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final config = ref.watch(daoThemeConfigProvider);
    final notifier = ref.read(daoThemeConfigProvider.notifier);
    final entitlement = ref.watch(
      monetizationControllerProvider.select((s) => s.entitlement),
    );
    final hasFullThemeFactory =
        entitlement.isPaid && entitlement.tier.unlocksFullThemeFactory;
    final theme = Theme.of(context);

    return DefaultTabController(
      length: 2,
      child: Scaffold(
        appBar: AppBar(
          title: const Text('Theme Factory'),
          actions: [
            IconButton(
              tooltip: 'Publicar tema na Loja NOSTR',
              icon: const Icon(Icons.publish_rounded),
              onPressed: () => showPublishThemeSheet(context),
            ),
            IconButton(
              tooltip: 'Exportar tema (JSON)',
              icon: const Icon(Icons.copy_all_outlined),
              onPressed: () {
                Clipboard.setData(ClipboardData(text: config.toEncodedJson()));
                ScaffoldMessenger.of(context).showSnackBar(
                  const SnackBar(
                    content: Text('JSON do tema copiado para compartilhar!'),
                  ),
                );
              },
            ),
            IconButton(
              tooltip: 'Importar tema (JSON)',
              icon: const Icon(Icons.download_outlined),
              onPressed: _openImportThemeDialog,
            ),
          ],
          bottom: const TabBar(
            tabs: [
              Tab(
                icon: Icon(Icons.palette_outlined, size: 18),
                text: 'Estúdio',
              ),
              Tab(
                icon: Icon(Icons.storefront_outlined, size: 18),
                text: 'Loja Comunidade',
              ),
            ],
          ),
        ),
        body: TabBarView(
          children: [
            Center(
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 740),
                child: ListView(
            padding: const EdgeInsets.fromLTRB(16, 12, 16, 32),
            children: [
              // 1. Live Preview Card
              _ThemeLivePreview(config: config),
              const SizedBox(height: 18),

              // 2. Loja de Presets
              Text(
                'Loja de Temas (Presets)',
                style: theme.textTheme.titleMedium?.copyWith(
                  fontWeight: FontWeight.w700,
                ),
              ),
              const SizedBox(height: 8),
              SizedBox(
                height: 146,
                child: ListView.separated(
                  scrollDirection: Axis.horizontal,
                  itemCount: DaoThemePresets.all.length,
                  separatorBuilder: (_, _) => const SizedBox(width: 10),
                  itemBuilder: (context, index) {
                    final preset = DaoThemePresets.all[index];
                    final selected = config.presetId == preset.id;
                    return _ThemePresetCard(
                      preset: preset,
                      selected: selected,
                      onTap: () => notifier.applyPreset(preset),
                    );
                  },
                ),
              ),
              const SizedBox(height: 20),

              // 3. Modo Base
              Card(
                child: Padding(
                  padding: const EdgeInsets.all(14),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        'Modo base',
                        style: theme.textTheme.titleSmall?.copyWith(
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                      const SizedBox(height: 10),
                      Wrap(
                        spacing: 8,
                        runSpacing: 8,
                        children: AppThemeMode.values.map((m) {
                          return ChoiceChip(
                            label: Text(m.label),
                            selected: config.mode == m,
                            onSelected: (_) => notifier.setMode(m),
                          );
                        }).toList(),
                      ),
                    ],
                  ),
                ),
              ),
              const SizedBox(height: 12),

              // 4. Cor Primária & Cor Secundária
              Card(
                child: Padding(
                  padding: const EdgeInsets.all(14),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          Text(
                            'Cor primária',
                            style: theme.textTheme.titleSmall?.copyWith(
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                          const Spacer(),
                          TextButton(
                            onPressed: () =>
                                _openCustomHexDialog(isPrimary: true),
                            child: const Text('#HEX'),
                          ),
                        ],
                      ),
                      const SizedBox(height: 6),
                      _ColorSwatchRow(
                        swatches: DaoThemePresets.primarySwatches,
                        selectedValue: config.primaryColorValue,
                        onSelected: notifier.setPrimaryColor,
                      ),
                      const Divider(height: 24),
                      Row(
                        children: [
                          Text(
                            'Cor secundária',
                            style: theme.textTheme.titleSmall?.copyWith(
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                          const Spacer(),
                          TextButton(
                            onPressed: () =>
                                _openCustomHexDialog(isPrimary: false),
                            child: const Text('#HEX'),
                          ),
                        ],
                      ),
                      const SizedBox(height: 6),
                      _ColorSwatchRow(
                        swatches: DaoThemePresets.secondarySwatches,
                        selectedValue: config.secondaryColorValue,
                        onSelected: notifier.setSecondaryColor,
                      ),
                    ],
                  ),
                ),
              ),
              const SizedBox(height: 12),

              // 5. Pacotes de Ícones
              Card(
                child: Padding(
                  padding: const EdgeInsets.all(14),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        'Pacote de ícones',
                        style: theme.textTheme.titleSmall?.copyWith(
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                      const SizedBox(height: 10),
                      for (final pack in DaoIconPack.values) ...[
                        _IconPackOptionTile(
                          pack: pack,
                          selected: config.iconPack == pack,
                          onTap: () => notifier.setIconPack(pack),
                        ),
                        if (pack != DaoIconPack.values.last)
                          const SizedBox(height: 8),
                      ],
                    ],
                  ),
                ),
              ),
              const SizedBox(height: 12),

              // 6. Plano de Fundo (Wallpaper)
              Card(
                child: Padding(
                  padding: const EdgeInsets.all(14),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        'Plano de fundo (Wallpaper)',
                        style: theme.textTheme.titleSmall?.copyWith(
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                      const SizedBox(height: 6),
                      Text(
                        'Otimizado em camada única RepaintBoundary (sem perda de FPS no scroll).',
                        style: theme.textTheme.bodySmall?.copyWith(
                          color: theme.colorScheme.onSurfaceVariant,
                        ),
                      ),
                      const SizedBox(height: 10),
                      Wrap(
                        spacing: 8,
                        runSpacing: 8,
                        children: [
                          ChoiceChip(
                            label: const Text('Sem fundo'),
                            selected:
                                config.wallpaperType ==
                                WallpaperSourceType.none,
                            onSelected: (_) => notifier.setWallpaper(
                              type: WallpaperSourceType.none,
                            ),
                          ),
                          ChoiceChip(
                            avatar: const Icon(Icons.auto_awesome, size: 15),
                            label: const Text('Phantom Spirit (Arte)'),
                            selected:
                                config.wallpaperType ==
                                    WallpaperSourceType.asset &&
                                config.wallpaperValue ==
                                    DaoThemePresets.phantomGengarAsset,
                            onSelected: (_) => notifier.setWallpaper(
                              type: WallpaperSourceType.asset,
                              value: DaoThemePresets.phantomGengarAsset,
                            ),
                          ),
                          for (final g in DaoWallpaperGradients.all)
                            ChoiceChip(
                              label: Text(g.name),
                              selected:
                                  config.wallpaperType ==
                                      WallpaperSourceType.gradient &&
                                  config.wallpaperValue == g.id,
                              onSelected: (_) => notifier.setWallpaper(
                                type: WallpaperSourceType.gradient,
                                value: g.id,
                              ),
                            ),
                        ],
                      ),
                      const SizedBox(height: 12),
                      Wrap(
                        spacing: 8,
                        runSpacing: 8,
                        children: [
                          FilledButton.tonalIcon(
                            onPressed: _pickingImage
                                ? null
                                : (hasFullThemeFactory
                                      ? _pickWallpaperFromDevice
                                      : () => _showThemePlusDialog(
                                          'Wallpaper customizado da galeria',
                                        )),
                            icon: _pickingImage
                                ? const SizedBox(
                                    width: 14,
                                    height: 14,
                                    child: CircularProgressIndicator(
                                      strokeWidth: 2,
                                    ),
                                  )
                                : Icon(
                                    hasFullThemeFactory
                                        ? Icons.photo_library_outlined
                                        : Icons.lock_outline,
                                    size: 18,
                                  ),
                            label: Text(
                              hasFullThemeFactory
                                  ? 'Escolher da galeria'
                                  : 'Escolher da galeria (Plus)',
                            ),
                          ),
                          OutlinedButton.icon(
                            onPressed: hasFullThemeFactory
                                ? _openNetworkWallpaperDialog
                                : () => _showThemePlusDialog(
                                    'Wallpaper customizado via URL',
                                  ),
                            icon: Icon(
                              hasFullThemeFactory
                                  ? Icons.link
                                  : Icons.lock_outline,
                              size: 18,
                            ),
                            label: Text(
                              hasFullThemeFactory
                                  ? 'URL https://'
                                  : 'URL https:// (Plus)',
                            ),
                          ),
                        ],
                      ),
                      if (config.hasWallpaper) ...[
                        const SizedBox(height: 14),
                        Row(
                          children: [
                            const SizedBox(
                              width: 118,
                              child: Text('Escurecer fundo'),
                            ),
                            Expanded(
                              child: Slider(
                                value: config.wallpaperDim,
                                min: 0.25,
                                max: 0.90,
                                onChanged: (v) => notifier.setWallpaperDim(v),
                              ),
                            ),
                            Text('${(config.wallpaperDim * 100).round()}%'),
                          ],
                        ),
                        Row(
                          children: [
                            const SizedBox(
                              width: 118,
                              child: Text('Opacidade cards'),
                            ),
                            Expanded(
                              child: Slider(
                                value: config.surfaceOpacity,
                                min: 0.55,
                                max: 1.0,
                                onChanged: (v) =>
                                    notifier.setSurfaceOpacity(v),
                              ),
                            ),
                            Text('${(config.surfaceOpacity * 100).round()}%'),
                          ],
                        ),
                      ],
                    ],
                  ),
                ),
              ),
              const SizedBox(height: 14),
              FilledButton.tonalIcon(
                onPressed: () => showPublishThemeSheet(context),
                icon: const Icon(Icons.publish_rounded),
                label: const Text('Publicar este tema na Loja NOSTR'),
              ),
            ],
          ),
        ),
      ),
      const CommunityThemeStoreTab(),
          ],
        ),
      ),
    );
  }
}

class _ThemeLivePreview extends StatelessWidget {
  final DaoThemeConfig config;

  const _ThemeLivePreview({required this.config});

  @override
  Widget build(BuildContext context) {
    final icons = config.icons;
    final theme = Theme.of(context);
    return ClipRRect(
      borderRadius: BorderRadius.circular(16),
      child: SizedBox(
        height: 148,
        child: ThemeWallpaperBackdrop(
          overrideConfig: config,
          child: Container(
            padding: const EdgeInsets.all(14),
            decoration: BoxDecoration(
              color: config.hasWallpaper
                  ? Colors.transparent
                  : theme.colorScheme.surfaceContainer,
              borderRadius: BorderRadius.circular(16),
              border: Border.all(
                color: config.primaryColor.withValues(alpha: 0.5),
              ),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Container(
                      padding: const EdgeInsets.all(2.2),
                      decoration: BoxDecoration(
                        shape: BoxShape.circle,
                        gradient: LinearGradient(
                          colors: [config.primaryColor, config.secondaryColor],
                        ),
                      ),
                      child: CircleAvatar(
                        radius: 15,
                        backgroundColor: theme.colorScheme.surface,
                        child: Icon(
                          icons.profile,
                          size: 16,
                          color: config.primaryColor,
                        ),
                      ),
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            'Prévia ao vivo — DaoStream',
                            style: theme.textTheme.labelLarge?.copyWith(
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                          Text(
                            'Pack: ${config.iconPack.label}',
                            style: theme.textTheme.labelSmall?.copyWith(
                              color: config.secondaryColor,
                            ),
                          ),
                        ],
                      ),
                    ),
                    Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 8,
                        vertical: 4,
                      ),
                      decoration: BoxDecoration(
                        color: config.primaryColor,
                        borderRadius: BorderRadius.circular(8),
                      ),
                      child: Text(
                        'Primária',
                        style: TextStyle(
                          fontSize: 11,
                          fontWeight: FontWeight.w700,
                          color:
                              ThemeData.estimateBrightnessForColor(
                                    config.primaryColor,
                                  ) ==
                                  Brightness.dark
                              ? Colors.white
                              : Colors.black,
                        ),
                      ),
                    ),
                    const SizedBox(width: 6),
                    Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 8,
                        vertical: 4,
                      ),
                      decoration: BoxDecoration(
                        color: config.secondaryColor,
                        borderRadius: BorderRadius.circular(8),
                      ),
                      child: Text(
                        'Secundária',
                        style: TextStyle(
                          fontSize: 11,
                          fontWeight: FontWeight.w700,
                          color:
                              ThemeData.estimateBrightnessForColor(
                                    config.secondaryColor,
                                  ) ==
                                  Brightness.dark
                              ? Colors.white
                              : Colors.black,
                        ),
                      ),
                    ),
                  ],
                ),
                const Spacer(),
                Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 12,
                    vertical: 8,
                  ),
                  decoration: BoxDecoration(
                    color: theme.colorScheme.surfaceContainerLow.withValues(
                      alpha: config.hasWallpaper ? config.surfaceOpacity : 0.95,
                    ),
                    borderRadius: BorderRadius.circular(12),
                  ),
                  child: Row(
                    mainAxisAlignment: MainAxisAlignment.spaceAround,
                    children: [
                      Icon(icons.homeSelected, color: config.primaryColor),
                      Icon(icons.explore, color: theme.colorScheme.onSurfaceVariant),
                      Icon(icons.create, color: config.secondaryColor),
                      Icon(icons.library, color: theme.colorScheme.onSurfaceVariant),
                      Icon(icons.profile, color: theme.colorScheme.onSurfaceVariant),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _ThemePresetCard extends StatelessWidget {
  final DaoThemePreset preset;
  final bool selected;
  final VoidCallback onTap;

  const _ThemePresetCard({
    required this.preset,
    required this.selected,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final cfg = preset.config;
    return SizedBox(
      width: 158,
      child: Material(
        color: Colors.transparent,
        child: InkWell(
          borderRadius: BorderRadius.circular(14),
          onTap: onTap,
          child: ClipRRect(
            borderRadius: BorderRadius.circular(14),
            child: Stack(
              fit: StackFit.expand,
              children: [
                if (cfg.wallpaperType == WallpaperSourceType.asset &&
                    cfg.wallpaperValue != null)
                  Image.asset(
                    cfg.wallpaperValue!,
                    fit: BoxFit.cover,
                    cacheWidth: 320,
                    errorBuilder: (_, _, _) =>
                        ColoredBox(color: cfg.primaryColor.withValues(alpha: 0.25)),
                  )
                else if (cfg.wallpaperType == WallpaperSourceType.gradient)
                  DecoratedBox(
                    decoration: BoxDecoration(
                      gradient: LinearGradient(
                        begin: Alignment.topLeft,
                        end: Alignment.bottomRight,
                        colors:
                            DaoWallpaperGradients.byId(
                              cfg.wallpaperValue,
                            )?.colors ??
                            [const Color(0xFF0F1115), const Color(0xFF1D2330)],
                      ),
                    ),
                  )
                else
                  ColoredBox(
                    color: cfg.mode == AppThemeMode.light
                        ? const Color(0xFFF1F5F9)
                        : (cfg.mode == AppThemeMode.amoled
                              ? Colors.black
                              : const Color(0xFF15181F)),
                  ),
                DecoratedBox(
                  decoration: BoxDecoration(
                    gradient: LinearGradient(
                      begin: Alignment.topCenter,
                      end: Alignment.bottomCenter,
                      colors: [
                        Colors.black.withValues(alpha: 0.15),
                        Colors.black.withValues(alpha: 0.80),
                      ],
                    ),
                    borderRadius: BorderRadius.circular(14),
                    border: Border.all(
                      color: selected
                          ? cfg.primaryColor
                          : Colors.white.withValues(alpha: 0.16),
                      width: selected ? 2.2 : 1,
                    ),
                  ),
                ),
                Padding(
                  padding: const EdgeInsets.all(10),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          Container(
                            width: 14,
                            height: 14,
                            decoration: BoxDecoration(
                              shape: BoxShape.circle,
                              color: cfg.primaryColor,
                            ),
                          ),
                          const SizedBox(width: 4),
                          Container(
                            width: 14,
                            height: 14,
                            decoration: BoxDecoration(
                              shape: BoxShape.circle,
                              color: cfg.secondaryColor,
                            ),
                          ),
                          const Spacer(),
                          if (selected)
                            Icon(
                              Icons.check_circle,
                              size: 18,
                              color: cfg.primaryColor,
                            )
                          else
                            Container(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 6,
                                vertical: 2,
                              ),
                              decoration: BoxDecoration(
                                color: Colors.black.withValues(alpha: 0.55),
                                borderRadius: BorderRadius.circular(6),
                              ),
                              child: Text(
                                preset.badge,
                                style: const TextStyle(
                                  color: Colors.white,
                                  fontSize: 10,
                                  fontWeight: FontWeight.w600,
                                ),
                              ),
                            ),
                        ],
                      ),
                      const Spacer(),
                      Text(
                        preset.name,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                          color: Colors.white,
                          fontWeight: FontWeight.w700,
                          fontSize: 14,
                        ),
                      ),
                      Text(
                        preset.subtitle,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                          color: Color(0xFFCBD5E1),
                          fontSize: 11,
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _ColorSwatchRow extends StatelessWidget {
  final List<Color> swatches;
  final int selectedValue;
  final ValueChanged<int> onSelected;

  const _ColorSwatchRow({
    required this.swatches,
    required this.selectedValue,
    required this.onSelected,
  });

  @override
  Widget build(BuildContext context) {
    return Wrap(
      spacing: 10,
      runSpacing: 10,
      children: swatches.map((color) {
        final value = color.toARGB32();
        final isSelected = value == selectedValue;
        final checkColor =
            ThemeData.estimateBrightnessForColor(color) == Brightness.dark
            ? Colors.white
            : Colors.black;
        return InkWell(
          borderRadius: BorderRadius.circular(20),
          onTap: () => onSelected(value),
          child: AnimatedContainer(
            duration: const Duration(milliseconds: 140),
            width: 34,
            height: 34,
            decoration: BoxDecoration(
              color: color,
              shape: BoxShape.circle,
              border: Border.all(
                color: isSelected
                    ? Theme.of(context).colorScheme.onSurface
                    : Colors.white.withValues(alpha: 0.25),
                width: isSelected ? 2.5 : 1,
              ),
            ),
            child: isSelected
                ? Icon(Icons.check, size: 18, color: checkColor)
                : null,
          ),
        );
      }).toList(growable: false),
    );
  }
}

class _IconPackOptionTile extends StatelessWidget {
  final DaoIconPack pack;
  final bool selected;
  final VoidCallback onTap;

  const _IconPackOptionTile({
    required this.pack,
    required this.selected,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final icons = DaoAppIcons(pack);
    return InkWell(
      borderRadius: BorderRadius.circular(12),
      onTap: onTap,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(12),
          color: selected
              ? theme.colorScheme.primary.withValues(alpha: 0.14)
              : theme.colorScheme.surfaceContainer.withValues(alpha: 0.55),
          border: Border.all(
            color: selected
                ? theme.colorScheme.primary
                : theme.colorScheme.outlineVariant.withValues(alpha: 0.5),
          ),
        ),
        child: Row(
          children: [
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    pack.label,
                    style: theme.textTheme.labelLarge?.copyWith(
                      fontWeight: FontWeight.w700,
                      color: selected ? theme.colorScheme.primary : null,
                    ),
                  ),
                  Text(
                    pack.description,
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: theme.colorScheme.onSurfaceVariant,
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(width: 8),
            Icon(icons.homeSelected, size: 18),
            const SizedBox(width: 8),
            Icon(icons.explore, size: 18),
            const SizedBox(width: 8),
            Icon(icons.likeFilled, size: 18),
            const SizedBox(width: 8),
            Icon(icons.librarySelected, size: 18),
            const SizedBox(width: 8),
            Icon(icons.profileSelected, size: 18),
          ],
        ),
      ),
    );
  }
}

class _NetworkWallpaperDialog extends StatefulWidget {
  const _NetworkWallpaperDialog();

  @override
  State<_NetworkWallpaperDialog> createState() =>
      _NetworkWallpaperDialogState();
}

class _NetworkWallpaperDialogState extends State<_NetworkWallpaperDialog> {
  final _controller = TextEditingController();

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  void _submit() {
    final safe = NostrUrlValidator.sanitizeHttpsUrl(_controller.text);
    if (safe == null) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Informe uma URL https:// pública válida.'),
        ),
      );
      return;
    }
    Navigator.of(context).pop(safe);
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: const Text('Plano de fundo via URL (https://)'),
      content: TextField(
        controller: _controller,
        autofocus: true,
        textInputAction: TextInputAction.done,
        onSubmitted: (_) => _submit(),
        decoration: const InputDecoration(
          labelText: 'URL da imagem',
          hintText: 'https://...',
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('Cancelar'),
        ),
        FilledButton(
          onPressed: _submit,
          child: const Text('Aplicar'),
        ),
      ],
    );
  }
}

class _CustomHexColorDialog extends StatefulWidget {
  final bool isPrimary;
  final String initialHex;

  const _CustomHexColorDialog({
    required this.isPrimary,
    required this.initialHex,
  });

  @override
  State<_CustomHexColorDialog> createState() => _CustomHexColorDialogState();
}

class _CustomHexColorDialogState extends State<_CustomHexColorDialog> {
  late final TextEditingController _controller = TextEditingController(
    text: widget.initialHex,
  );

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  void _submit() {
    final cleaned = _controller.text.trim().replaceFirst('#', '');
    if (!RegExp(r'^[0-9a-fA-F]{6}$').hasMatch(cleaned)) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Use 6 dígitos hexadecimais, ex.: #A855F7'),
        ),
      );
      return;
    }
    Navigator.of(context).pop(int.parse('FF$cleaned', radix: 16));
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: Text(
        widget.isPrimary
            ? 'Cor primária personalizada'
            : 'Cor secundária personalizada',
      ),
      content: TextField(
        controller: _controller,
        autofocus: true,
        textInputAction: TextInputAction.done,
        onSubmitted: (_) => _submit(),
        decoration: const InputDecoration(
          labelText: 'Código HEX (#RRGGBB)',
          hintText: '#A855F7',
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('Cancelar'),
        ),
        FilledButton(
          onPressed: _submit,
          child: const Text('Aplicar'),
        ),
      ],
    );
  }
}

class _ImportThemeJsonDialog extends StatefulWidget {
  const _ImportThemeJsonDialog();

  @override
  State<_ImportThemeJsonDialog> createState() => _ImportThemeJsonDialogState();
}

class _ImportThemeJsonDialogState extends State<_ImportThemeJsonDialog> {
  final _controller = TextEditingController();

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  void _submit() {
    final cfg = DaoThemeConfig.tryFromEncodedJson(_controller.text);
    if (cfg == null) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('JSON de tema inválido.')),
      );
      return;
    }
    Navigator.of(context).pop(cfg);
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: const Text('Importar tema (JSON)'),
      content: TextField(
        controller: _controller,
        maxLines: 5,
        decoration: const InputDecoration(
          hintText: 'Cole o JSON exportado de um tema do DaoStream...',
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('Cancelar'),
        ),
        FilledButton(
          onPressed: _submit,
          child: const Text('Aplicar tema'),
        ),
      ],
    );
  }
}
