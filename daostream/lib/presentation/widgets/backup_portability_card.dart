import 'dart:convert';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../data/services/app_update_service.dart';
import '../../data/services/daostream_backup_service.dart';
import '../../data/services/device_hardware_service.dart';
import '../../data/services/local_file_reader.dart';
import '../controllers/auth_controller.dart';
import '../controllers/library_controller.dart';
import '../controllers/page_bookmarks_controller.dart';
import '../controllers/preferences_controller.dart';
import '../controllers/reading_streak_controller.dart';

final daoStreamBackupServiceProvider = Provider<DaoStreamBackupService>(
  (ref) => const DaoStreamBackupService(),
);

/// Aplica um [DaoStreamBackupEnvelope] validado nos controladores locais do app
/// (Biblioteca & Progresso, Sequência & Histórico, Marcadores de Página e Preferências/Tema).
Future<DaoStreamBackupRestoreResult> applyDaoStreamBackup(
  WidgetRef ref,
  DaoStreamBackupEnvelope envelope, {
  BackupRestoreMode mode = BackupRestoreMode.merge,
}) async {
  final replace = mode == BackupRestoreMode.replace;

  await ref
      .read(libraryControllerProvider.notifier)
      .restoreFromBackup(envelope.library, replace: replace);

  await ref
      .read(readingStreakProvider.notifier)
      .restoreFromBackup(
        activeDays: envelope.streakDays,
        entries: envelope.historyEntries,
        replace: replace,
      );

  await ref
      .read(pageBookmarksProvider.notifier)
      .restoreFromBackup(items: envelope.pageBookmarks, replace: replace);

  var prefsRestored = false;
  if (envelope.preferences != null) {
    await ref
        .read(appPreferencesProvider.notifier)
        .restoreFromBackup(envelope.preferences!, replace: replace);
    prefsRestored = true;
  }

  final summary = envelope.summary;
  return DaoStreamBackupRestoreResult(
    mode: mode,
    uniqueWorksCount: summary.uniqueWorksCount,
    progressCount: summary.progressCount,
    historyEntriesCount: summary.historyEntriesCount,
    streakDaysCount: summary.streakDaysCount,
    pageBookmarksCount: summary.pageBookmarksCount,
    preferencesRestored: prefsRestored,
  );
}

/// Cartão de **Backup Completo & Portabilidade (`.json`) estilo Mihon** em Configurações.
/// Exporta/importa biblioteca, progresso, sequência/histórico, marcadores de página,
/// Theme Factory, palavras silenciadas e preferências — sem nunca incluir `nsec`.
class BackupPortabilityCard extends ConsumerStatefulWidget {
  const BackupPortabilityCard({super.key});

  @override
  ConsumerState<BackupPortabilityCard> createState() =>
      _BackupPortabilityCardState();
}

class _BackupPortabilityCardState extends ConsumerState<BackupPortabilityCard> {
  bool _busy = false;

  DaoStreamBackupEnvelope _createCurrentBackup() {
    final service = ref.read(daoStreamBackupServiceProvider);
    final library = ref.read(libraryControllerProvider);
    final streak = ref.read(readingStreakProvider);
    final bookmarks = ref.read(pageBookmarksProvider);
    final prefs = ref.read(appPreferencesProvider);
    final pubKey = ref.read(authControllerProvider).value?.pubKeyHex;
    return service.buildBackup(
      library: library,
      streak: streak,
      bookmarks: bookmarks,
      preferences: prefs,
      accountPubKey: pubKey,
      appVersion: AppBuildVersion.fallbackVersion,
    );
  }

  Future<void> _exportJsonFile() async {
    if (_busy) return;
    setState(() => _busy = true);
    try {
      final envelope = _createCurrentBackup();
      final jsonText = envelope.toPrettyJson();
      final bytes = Uint8List.fromList(utf8.encode(jsonText));

      String? savedPath;
      try {
        savedPath = await FilePicker.platform.saveFile(
          dialogTitle: 'Salvar backup completo do DaoStream',
          fileName: envelope.suggestedFileName,
          type: FileType.custom,
          allowedExtensions: const <String>['json'],
          bytes: bytes,
        );
      } on UnsupportedError {
        savedPath = null;
      } catch (_) {
        savedPath = null;
      }

      if (!mounted) return;
      if (savedPath != null && savedPath.isNotEmpty) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              'Backup salvo (${envelope.summary.uniqueWorksCount} obras, '
              '${envelope.summary.pageBookmarksCount} marcadores).',
            ),
          ),
        );
        return;
      }

      // Fallback amigável caso o usuário cancele o seletor ou a plataforma não
      // suporte `saveFile` diretamente: oferece cópia/compartilhamento do JSON.
      await _shareOrCopyBackup(envelope);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _shareOrCopyBackup([DaoStreamBackupEnvelope? prebuilt]) async {
    final envelope = prebuilt ?? _createCurrentBackup();
    final jsonText = envelope.toPrettyJson();
    final shared = await ref
        .read(deviceHardwareServiceProvider)
        .shareText(
          text: jsonText,
          subject: 'Backup DaoStream (${envelope.suggestedFileName})',
        );
    if (!mounted) return;
    if (!shared) {
      await Clipboard.setData(ClipboardData(text: jsonText));
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text(
            'JSON de backup copiado para a área de transferência.',
          ),
        ),
      );
    }
  }

  Future<void> _importFromFile() async {
    if (_busy) return;
    setState(() => _busy = true);
    try {
      final result = await FilePicker.platform.pickFiles(
        dialogTitle: 'Selecionar backup do DaoStream (.json)',
        type: FileType.custom,
        allowedExtensions: const <String>['json'],
        withData: true,
      );
      if (result == null || result.files.isEmpty) return;

      final file = result.files.single;
      String rawJson;
      if (file.bytes != null && file.bytes!.isNotEmpty) {
        rawJson = utf8.decode(file.bytes!, allowMalformed: false);
      } else if (file.path != null && file.path!.isNotEmpty) {
        rawJson = await readLocalTextFile(file.path!);
      } else {
        throw const FormatException('Não foi possível ler o arquivo selecionado.');
      }

      if (!mounted) return;
      await _validatePreviewAndRestore(rawJson);
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Falha ao importar backup: $e')),
      );
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _importFromPastedJson() async {
    final pasted = await showDialog<String>(
      context: context,
      builder: (_) => const _PasteBackupJsonDialog(),
    );
    if (pasted == null || pasted.trim().isEmpty || !mounted) return;
    await _validatePreviewAndRestore(pasted);
  }

  Future<void> _validatePreviewAndRestore(String rawJson) async {
    final DaoStreamBackupEnvelope envelope;
    try {
      envelope = ref
          .read(daoStreamBackupServiceProvider)
          .parseAndValidate(rawJson);
    } on FormatException catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(e.message)),
      );
      return;
    }

    if (!mounted) return;
    final selectedMode = await _showRestorePreviewDialog(context, envelope);
    if (selectedMode == null || !mounted) return;

    final applied = await applyDaoStreamBackup(
      ref,
      envelope,
      mode: selectedMode,
    );
    if (!mounted) return;
    final modeLabel = applied.mode == BackupRestoreMode.merge
        ? 'mesclado'
        : 'substituído';
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(
          'Backup $modeLabel com sucesso! '
          '${applied.uniqueWorksCount} obra(s), '
          '${applied.historyEntriesCount} no histórico e '
          '${applied.pageBookmarksCount} marcador(es).',
        ),
      ),
    );
  }

  Future<BackupRestoreMode?> _showRestorePreviewDialog(
    BuildContext context,
    DaoStreamBackupEnvelope envelope,
  ) {
    final summary = envelope.summary;
    final exportedLocal = envelope.exportedAt.toLocal();
    final dateLabel =
        '${exportedLocal.day.toString().padLeft(2, '0')}/'
        '${exportedLocal.month.toString().padLeft(2, '0')}/'
        '${exportedLocal.year} '
        '${exportedLocal.hour.toString().padLeft(2, '0')}:'
        '${exportedLocal.minute.toString().padLeft(2, '0')}';

    var mode = BackupRestoreMode.merge;

    return showDialog<BackupRestoreMode>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setDialogState) => AlertDialog(
          title: const Text('Restaurar Backup do DaoStream'),
          content: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  'Gerado em $dateLabel • v${envelope.appVersion}',
                  style: Theme.of(ctx).textTheme.bodySmall,
                ),
                const SizedBox(height: 12),
                Wrap(
                  spacing: 6,
                  runSpacing: 6,
                  children: [
                    Chip(
                      label: Text('${summary.uniqueWorksCount} obras'),
                      visualDensity: VisualDensity.compact,
                    ),
                    Chip(
                      label: Text('${summary.progressCount} progressos'),
                      visualDensity: VisualDensity.compact,
                    ),
                    Chip(
                      label: Text('${summary.historyEntriesCount} histórico'),
                      visualDensity: VisualDensity.compact,
                    ),
                    Chip(
                      label: Text('${summary.streakDaysCount} dias streak'),
                      visualDensity: VisualDensity.compact,
                    ),
                    Chip(
                      label: Text('${summary.pageBookmarksCount} marcadores'),
                      visualDensity: VisualDensity.compact,
                    ),
                    if (summary.hasPreferences)
                      const Chip(
                        label: Text('Tema + Preferências'),
                        visualDensity: VisualDensity.compact,
                      ),
                  ],
                ),
                const SizedBox(height: 14),
                Text(
                  'Modo de restauração',
                  style: Theme.of(ctx).textTheme.labelLarge?.copyWith(
                    fontWeight: FontWeight.w700,
                  ),
                ),
                const SizedBox(height: 6),
                SegmentedButton<BackupRestoreMode>(
                  showSelectedIcon: false,
                  segments: const [
                    ButtonSegment(
                      value: BackupRestoreMode.merge,
                      label: Text('Mesclar'),
                      icon: Icon(Icons.merge_type_rounded, size: 16),
                    ),
                    ButtonSegment(
                      value: BackupRestoreMode.replace,
                      label: Text('Substituir'),
                      icon: Icon(Icons.restart_alt_rounded, size: 16),
                    ),
                  ],
                  selected: {mode},
                  onSelectionChanged: (sel) =>
                      setDialogState(() => mode = sel.first),
                ),
                const SizedBox(height: 8),
                Text(
                  mode == BackupRestoreMode.merge
                      ? 'Soma obras, histórico, marcadores e palavras silenciadas sem apagar o que você já tem neste aparelho.'
                      : 'Substitui completamente a biblioteca local, histórico, marcadores e preferências pelo conteúdo deste arquivo.',
                  style: Theme.of(ctx).textTheme.bodySmall,
                ),
              ],
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(ctx).pop(),
              child: const Text('Cancelar'),
            ),
            FilledButton.icon(
              key: const Key('backup_confirm_restore_btn'),
              onPressed: () => Navigator.of(ctx).pop(mode),
              icon: const Icon(Icons.restore_rounded, size: 18),
              label: const Text('Restaurar agora'),
            ),
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    final library = ref.watch(libraryControllerProvider);
    final streak = ref.watch(readingStreakProvider);
    final bookmarks = ref.watch(pageBookmarksProvider);
    final prefs = ref.watch(appPreferencesProvider);

    final uniqueWorks = <String>{
      for (final list in library.worksByCategory.values)
        for (final w in list) w.coordinate.toTagValue(),
    }.length;

    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Icon(Icons.backup_outlined, color: cs.primary),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    'Backup Completo & Portabilidade (.json)',
                    style: theme.textTheme.titleMedium?.copyWith(
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ),
                const Chip(
                  label: Text('Sem nsec'),
                  visualDensity: VisualDensity.compact,
                ),
              ],
            ),
            const SizedBox(height: 6),
            Text(
              'Exporte ou restaure sua biblioteca, progresso, sequência de leitura, '
              'marcadores de página, Theme Factory e preferências em um único arquivo JSON portátil.',
              style: theme.textTheme.bodySmall?.copyWith(
                color: cs.onSurfaceVariant,
              ),
            ),
            const SizedBox(height: 10),
            Wrap(
              spacing: 6,
              runSpacing: 6,
              children: [
                Chip(
                  avatar: const Icon(Icons.collections_bookmark_outlined, size: 15),
                  label: Text('$uniqueWorks obras'),
                  visualDensity: VisualDensity.compact,
                ),
                Chip(
                  avatar: const Icon(Icons.history_rounded, size: 15),
                  label: Text('${streak.entries.length} no histórico'),
                  visualDensity: VisualDensity.compact,
                ),
                Chip(
                  avatar: const Icon(Icons.bookmark_outline_rounded, size: 15),
                  label: Text('${bookmarks.items.length} marcadores'),
                  visualDensity: VisualDensity.compact,
                ),
                Chip(
                  avatar: const Icon(Icons.volume_off_outlined, size: 15),
                  label: Text('${prefs.mutedWords.length} silenciadas'),
                  visualDensity: VisualDensity.compact,
                ),
              ],
            ),
            const SizedBox(height: 12),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                FilledButton.icon(
                  onPressed: _busy ? null : _exportJsonFile,
                  icon: _busy
                      ? const SizedBox(
                          width: 15,
                          height: 15,
                          child: CircularProgressIndicator(strokeWidth: 2),
                        )
                      : const Icon(Icons.file_download_outlined, size: 17),
                  label: const Text('Exportar backup (.json)'),
                ),
                FilledButton.tonalIcon(
                  onPressed: _busy ? null : _importFromFile,
                  icon: const Icon(Icons.file_upload_outlined, size: 17),
                  label: const Text('Importar (.json)'),
                ),
                OutlinedButton.icon(
                  onPressed: _busy ? null : () => _shareOrCopyBackup(),
                  icon: const Icon(Icons.share_outlined, size: 16),
                  label: const Text('Compartilhar / Copiar'),
                ),
                TextButton.icon(
                  onPressed: _busy ? null : _importFromPastedJson,
                  icon: const Icon(Icons.content_paste_rounded, size: 16),
                  label: const Text('Colar JSON'),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

class _PasteBackupJsonDialog extends StatefulWidget {
  const _PasteBackupJsonDialog();

  @override
  State<_PasteBackupJsonDialog> createState() => _PasteBackupJsonDialogState();
}

class _PasteBackupJsonDialogState extends State<_PasteBackupJsonDialog> {
  final _controller = TextEditingController();

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: const Text('Colar JSON de Backup'),
      content: SizedBox(
        width: 440,
        child: TextField(
          key: const Key('backup_paste_json_field'),
          controller: _controller,
          maxLines: 8,
          minLines: 4,
          decoration: const InputDecoration(
            hintText: '{"schema": "daostream.backup.v1", ...}',
            border: OutlineInputBorder(),
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('Cancelar'),
        ),
        FilledButton(
          onPressed: () => Navigator.of(context).pop(_controller.text),
          child: const Text('Validar backup'),
        ),
      ],
    );
  }
}
