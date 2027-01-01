import 'dart:convert';

import '../../presentation/controllers/library_controller.dart';
import '../../presentation/controllers/page_bookmarks_controller.dart';
import '../../presentation/controllers/reading_streak_controller.dart';
import '../datasources/app_preferences_store.dart';
import '../datasources/library_local_store.dart';

/// Estratégia de restauração de um backup completo `.json` estilo Mihon.
enum BackupRestoreMode {
  /// Mescla obras, progresso mais recente, histórico, sequência, marcadores
  /// e palavras silenciadas com os dados locais existentes (padrão seguro).
  merge,

  /// Substitui integralmente os dados locais pelo conteúdo do backup.
  replace,
}

class DaoStreamBackupSummary {
  final int uniqueWorksCount;
  final int progressCount;
  final int historyEntriesCount;
  final int streakDaysCount;
  final int pageBookmarksCount;
  final int mutedWordsCount;
  final bool hasPreferences;
  final String? themeModeName;

  const DaoStreamBackupSummary({
    required this.uniqueWorksCount,
    required this.progressCount,
    required this.historyEntriesCount,
    required this.streakDaysCount,
    required this.pageBookmarksCount,
    required this.mutedWordsCount,
    required this.hasPreferences,
    this.themeModeName,
  });
}

/// Snapshot completo, portátil e legível por humanos do estado do usuário no DaoStream.
///
/// Por segurança, **nunca** inclui chaves privadas (`nsec`) nem tokens de sessão.
class DaoStreamBackupEnvelope {
  final String schema;
  final int version;
  final String appVersion;
  final DateTime exportedAt;
  final String? accountPubKey;
  final LibrarySnapshotData library;
  final Set<String> streakDays;
  final List<ReadingHistoryEntry> historyEntries;
  final List<PageBookmark> pageBookmarks;
  final AppPreferencesData? preferences;

  const DaoStreamBackupEnvelope({
    required this.schema,
    required this.version,
    required this.appVersion,
    required this.exportedAt,
    this.accountPubKey,
    required this.library,
    required this.streakDays,
    required this.historyEntries,
    required this.pageBookmarks,
    this.preferences,
  });

  DaoStreamBackupSummary get summary {
    final uniqueWorks = <String>{
      for (final list in library.worksByCategory.values)
        for (final w in list) w.coordinate.toTagValue(),
    };
    return DaoStreamBackupSummary(
      uniqueWorksCount: uniqueWorks.length,
      progressCount: library.progressByWorkKey.length,
      historyEntriesCount: historyEntries.length,
      streakDaysCount: streakDays.length,
      pageBookmarksCount: pageBookmarks.length,
      mutedWordsCount: preferences?.mutedWords.length ?? 0,
      hasPreferences: preferences != null,
      themeModeName: preferences?.themeModeName,
    );
  }

  String get suggestedFileName {
    final local = exportedAt.toLocal();
    final y = local.year.toString().padLeft(4, '0');
    final mo = local.month.toString().padLeft(2, '0');
    final d = local.day.toString().padLeft(2, '0');
    final h = local.hour.toString().padLeft(2, '0');
    final mi = local.minute.toString().padLeft(2, '0');
    return 'daostream-backup-$y$mo$d-$h$mi.json';
  }

  Map<String, dynamic> toJson() => <String, dynamic>{
    'schema': schema,
    'version': version,
    'appVersion': appVersion,
    'exportedAt': exportedAt.toUtc().toIso8601String(),
    if (accountPubKey != null && accountPubKey!.trim().isNotEmpty)
      'accountPubKey': accountPubKey!.trim().toLowerCase(),
    'library': LibraryLocalStore.snapshotToJson(library),
    'readingHistory': <String, dynamic>{
      'days': streakDays.toList(growable: false)..sort(),
      'entries': historyEntries.map((e) => e.toJson()).toList(growable: false),
    },
    'pageBookmarks': <String, dynamic>{
      'items': pageBookmarks.map((b) => b.toJson()).toList(growable: false),
    },
    if (preferences != null) 'preferences': preferences!.toJson(),
  };

  String toPrettyJson() => const JsonEncoder.withIndent('  ').convert(toJson());
}

class DaoStreamBackupRestoreResult {
  final BackupRestoreMode mode;
  final int uniqueWorksCount;
  final int progressCount;
  final int historyEntriesCount;
  final int streakDaysCount;
  final int pageBookmarksCount;
  final bool preferencesRestored;

  const DaoStreamBackupRestoreResult({
    required this.mode,
    required this.uniqueWorksCount,
    required this.progressCount,
    required this.historyEntriesCount,
    required this.streakDaysCount,
    required this.pageBookmarksCount,
    required this.preferencesRestored,
  });
}

/// Serviço puro-Dart de geração e validação de backups completos estilo Mihon (`.json`).
class DaoStreamBackupService {
  static const String currentSchema = 'daostream.backup.v1';
  static const int currentVersion = 1;
  static const int maxBackupBytes = 10 * 1024 * 1024;

  const DaoStreamBackupService();

  DaoStreamBackupEnvelope buildBackup({
    required LibraryState library,
    required ReadingStreakState streak,
    required PageBookmarksState bookmarks,
    required AppPreferencesData preferences,
    String? accountPubKey,
    String appVersion = '0.6.0',
    DateTime? exportedAt,
  }) {
    return DaoStreamBackupEnvelope(
      schema: currentSchema,
      version: currentVersion,
      appVersion: appVersion,
      exportedAt: (exportedAt ?? DateTime.now()).toUtc(),
      accountPubKey: accountPubKey,
      library: LibrarySnapshotData(
        worksByCategory: library.worksByCategory,
        progressByWorkKey: library.progressByWorkKey,
      ),
      streakDays: Set<String>.unmodifiable(streak.activeDays),
      historyEntries: List<ReadingHistoryEntry>.unmodifiable(streak.entries),
      pageBookmarks: List<PageBookmark>.unmodifiable(bookmarks.items),
      preferences: preferences,
    );
  }

  /// Faz parse e valida estritamente o JSON de backup antes da prévia/restauração.
  /// Lança [FormatException] com mensagem amigável em português caso o arquivo seja inválido.
  DaoStreamBackupEnvelope parseAndValidate(String rawJson) {
    final trimmed = rawJson.trim();
    if (trimmed.isEmpty) {
      throw const FormatException('O arquivo de backup está vazio.');
    }
    if (utf8.encode(trimmed).length > maxBackupBytes) {
      throw const FormatException(
        'Backup muito grande (limite máximo de 10 MB).',
      );
    }

    final Object? decoded;
    try {
      decoded = jsonDecode(trimmed);
    } catch (_) {
      throw const FormatException(
        'Arquivo inválido: não foi possível ler o JSON.',
      );
    }

    if (decoded is! Map<String, dynamic>) {
      throw const FormatException(
        'Formato inválido: o backup deve ser um objeto JSON.',
      );
    }

    final schema = decoded['schema'];
    if (schema != currentSchema) {
      throw FormatException(
        'Schema de backup não reconhecido ("${schema ?? 'ausente'}"). '
        'Esperado: $currentSchema.',
      );
    }

    final version = decoded['version'] is num
        ? (decoded['version'] as num).toInt()
        : 1;
    if (version > currentVersion) {
      throw FormatException(
        'Este backup foi criado por uma versão mais nova do DaoStream (v$version). '
        'Atualize o app antes de importar.',
      );
    }

    final appVersion = (decoded['appVersion'] as String?)?.trim();
    final exportedAt =
        DateTime.tryParse(decoded['exportedAt'] as String? ?? '')?.toUtc() ??
        DateTime.now().toUtc();
    final accountPubKey = (decoded['accountPubKey'] as String?)?.trim();

    // 1. Biblioteca & Progresso
    final rawLibrary = decoded['library'];
    final library = rawLibrary is Map<String, dynamic>
        ? LibraryLocalStore.snapshotFromJson(rawLibrary)
        : const LibrarySnapshotData();

    // 2. Histórico & Sequência de leitura
    final streakDays = <String>{};
    final historyEntries = <ReadingHistoryEntry>[];
    final seenHistory = <String>{};
    final rawHistory = decoded['readingHistory'];
    if (rawHistory is Map) {
      if (rawHistory['days'] is List) {
        for (final item in rawHistory['days'] as List) {
          if (item is String &&
              RegExp(r'^\d{4}-\d{2}-\d{2}$').hasMatch(item.trim())) {
            streakDays.add(item.trim());
          }
        }
      }
      if (rawHistory['entries'] is List) {
        for (final item in rawHistory['entries'] as List) {
          if (item is Map<String, dynamic>) {
            final parsed = ReadingHistoryEntry.tryFromJson(item);
            if (parsed != null && seenHistory.add(parsed.dedupeKey)) {
              historyEntries.add(parsed);
            }
          }
        }
      }
    }
    historyEntries.sort((a, b) => b.timestamp.compareTo(a.timestamp));

    // 3. Marcadores de páginas favoritas
    final pageBookmarks = <PageBookmark>[];
    final seenBookmarks = <String>{};
    final rawBookmarks = decoded['pageBookmarks'];
    if (rawBookmarks is Map && rawBookmarks['items'] is List) {
      for (final item in rawBookmarks['items'] as List) {
        if (item is Map<String, dynamic>) {
          final parsed = PageBookmark.tryFromJson(item);
          if (parsed != null && seenBookmarks.add(parsed.id)) {
            pageBookmarks.add(parsed);
          }
        }
      }
    }
    pageBookmarks.sort((a, b) => b.createdAt.compareTo(a.createdAt));

    // 4. Preferências, Tema (Theme Factory) e Palavras silenciadas
    AppPreferencesData? preferences;
    final rawPrefs = decoded['preferences'];
    if (rawPrefs is Map<String, dynamic>) {
      preferences = AppPreferencesData.fromJson(rawPrefs);
    }

    return DaoStreamBackupEnvelope(
      schema: currentSchema,
      version: version,
      appVersion: (appVersion != null && appVersion.isNotEmpty)
          ? appVersion
          : 'desconhecida',
      exportedAt: exportedAt,
      accountPubKey: (accountPubKey != null && accountPubKey.isNotEmpty)
          ? accountPubKey
          : null,
      library: library,
      streakDays: Set<String>.unmodifiable(streakDays),
      historyEntries: List<ReadingHistoryEntry>.unmodifiable(historyEntries),
      pageBookmarks: List<PageBookmark>.unmodifiable(pageBookmarks),
      preferences: preferences,
    );
  }
}
