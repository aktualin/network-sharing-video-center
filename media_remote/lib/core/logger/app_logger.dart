import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'log_redactor.dart';

enum LogLevel { debug, info, warn, error }

enum LogSource { app, discovery, signaling, webrtc, screen, upload, studio }

/// Log in-memory ring buffer untuk remote. Tidak menulis PIN/token ke log.
class AppLogger extends ChangeNotifier {
  AppLogger();

  static const maxEntries = 500;

  final List<LogEntry> _entries = [];

  List<LogEntry> get entries => List.unmodifiable(_entries);

  void debug(LogSource source, String message) => _add(LogLevel.debug, source, message);
  void info(LogSource source, String message) => _add(LogLevel.info, source, message);
  void warn(LogSource source, String message) => _add(LogLevel.warn, source, message);
  void error(LogSource source, String message) => _add(LogLevel.error, source, message);

  void _add(LogLevel level, LogSource source, String message) {
    // PIN/token/kredensial tidak pernah masuk log (identik dengan server).
    _entries.add(LogEntry(DateTime.now(), level, source, LogRedactor.redact(message)));
    if (_entries.length > maxEntries) {
      _entries.removeRange(0, _entries.length - maxEntries);
    }
    notifyListeners();
  }
}

class LogEntry {
  LogEntry(this.time, this.level, this.source, this.message);
  final DateTime time;
  final LogLevel level;
  final LogSource source;
  final String message;

  String format() =>
      '${time.toIso8601String()} [${level.name.toUpperCase()}] ${source.name}: $message';
}

final appLoggerProvider = Provider<AppLogger>((ref) {
  final logger = AppLogger();
  ref.onDispose(logger.dispose);
  return logger;
});
