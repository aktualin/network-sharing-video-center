import 'app_logger.dart';

/// Filter halaman Log: level minimum, sumber, perangkat, teks (B11.1).
class LogFilter {
  const LogFilter({
    this.minLevel = LogLevel.debug,
    this.source,
    this.deviceId,
    this.query = '',
  });

  final LogLevel minLevel;

  /// Null = semua sumber.
  final String? source;

  /// Null = semua perangkat.
  final String? deviceId;
  final String query;

  bool matches(LogEntry e) {
    if (e.level.index < minLevel.index) return false;
    if (source != null && e.source != source) return false;
    if (deviceId != null && e.deviceId != deviceId) return false;
    final q = query.trim().toLowerCase();
    if (q.isNotEmpty &&
        !e.message.toLowerCase().contains(q) &&
        !(e.deviceId?.toLowerCase().contains(q) ?? false)) {
      return false;
    }
    return true;
  }

  List<LogEntry> apply(List<LogEntry> entries) => entries.where(matches).toList();

  /// Perangkat yang muncul di log (untuk ComboBox filter).
  static List<String> devicesIn(List<LogEntry> entries) {
    final set = <String>{};
    for (final e in entries) {
      final d = e.deviceId;
      if (d != null) set.add(d);
    }
    return set.toList()..sort();
  }

  LogFilter copyWith({
    LogLevel? minLevel,
    String? source,
    bool clearSource = false,
    String? deviceId,
    bool clearDevice = false,
    String? query,
  }) =>
      LogFilter(
        minLevel: minLevel ?? this.minLevel,
        source: clearSource ? null : (source ?? this.source),
        deviceId: clearDevice ? null : (deviceId ?? this.deviceId),
        query: query ?? this.query,
      );
}
