import 'dart:collection';
import 'dart:developer' as developer;

enum LogLevel { debug, info, warning, error }

class LogEntry {
  final DateTime timestamp;
  final LogLevel level;
  final String tag;
  final String message;
  final Object? error;

  const LogEntry({
    required this.timestamp,
    required this.level,
    required this.tag,
    required this.message,
    this.error,
  });
}

/// Logger estruturado com buffer circular em memória para diagnóstico sem vazamento.
class AppLogger {
  final int maxEntries;
  final bool verbose;
  final ListQueue<LogEntry> _buffer = ListQueue<LogEntry>();

  AppLogger({
    this.maxEntries = 200,
    this.verbose = true,
  });

  List<LogEntry> get recentEntries => List.unmodifiable(_buffer);

  void debug(String tag, String message) {
    if (!verbose) return;
    _log(LogLevel.debug, tag, message);
  }

  void info(String tag, String message) => _log(LogLevel.info, tag, message);

  void warning(String tag, String message, {Object? error}) =>
      _log(LogLevel.warning, tag, message, error: error);

  void error(
    String tag,
    String message, {
    Object? error,
    StackTrace? stackTrace,
  }) => _log(
    LogLevel.error,
    tag,
    message,
    error: error,
    stackTrace: stackTrace,
  );

  void clear() => _buffer.clear();

  void _log(
    LogLevel level,
    String tag,
    String message, {
    Object? error,
    StackTrace? stackTrace,
  }) {
    final entry = LogEntry(
      timestamp: DateTime.now().toUtc(),
      level: level,
      tag: tag,
      message: message,
      error: error,
    );
    _buffer.addLast(entry);
    while (_buffer.length > maxEntries) {
      _buffer.removeFirst();
    }

    developer.log(
      '[${level.name.toUpperCase()}] $message',
      name: 'DaoStream.$tag',
      error: error,
      stackTrace: stackTrace,
      level: switch (level) {
        LogLevel.debug => 500,
        LogLevel.info => 800,
        LogLevel.warning => 900,
        LogLevel.error => 1000,
      },
    );
  }
}
