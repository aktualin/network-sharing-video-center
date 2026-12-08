import 'dart:async';
import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../config/config_store.dart';
import 'log_redactor.dart';

enum LogLevel { debug, info, warn, error }

/// Sumber log — dipakai untuk filter di halaman Log.
abstract final class LogSource {
  static const server = 'server';
  static const mdns = 'mdns';
  static const signaling = 'signaling';
  static const webrtc = 'webrtc';
  static const stage = 'stage';
  static const upload = 'upload';
  static const device = 'device';
  static const youtube = 'youtube';
  static const web = 'web';
  static const player = 'player';
  static const all = [server, mdns, signaling, webrtc, stage, upload, device, youtube, web, player];
}

class LogEntry {
  LogEntry({
    required this.time,
    required this.level,
    required this.source,
    required this.message,
    this.deviceId,
  });

  final DateTime time;
  final LogLevel level;
  final String source;
  final String message;
  final String? deviceId;

  String format() {
    final t = time.toIso8601String().substring(11, 23);
    final lvl = level.name.toUpperCase().padRight(5);
    final dev = deviceId == null ? '' : ' [$deviceId]';
    return '$t $lvl $source$dev: $message';
  }
}

/// Ring buffer 2000 baris di memori + file harian `logs/YYYY-MM-DD.log`.
class AppLogger extends Notifier<List<LogEntry>> {
  static const maxEntries = 2000;

  IOSink? _sink;
  String? _sinkDay;

  @override
  List<LogEntry> build() {
    ref.keepAlive();
    ref.onDispose(close);
    return const [];
  }

  Future<void> close() async {
    final sink = _sink;
    _sink = null;
    _sinkDay = null;
    if (sink == null) return;
    await sink.flush();
    await sink.close();
  }

  void log(LogLevel level, String source, String message, {String? deviceId}) {
    final e = LogEntry(
      time: DateTime.now(),
      level: level,
      source: source,
      // Lapisan pengaman: PIN/token/kredensial tidak pernah masuk log.
      message: LogRedactor.redact(message),
      deviceId: deviceId,
    );
    final next = [...state, e];
    if (next.length > maxEntries) next.removeRange(0, next.length - maxEntries);
    _setStateSafe(next);
    _writeFile(e);
  }

  /// Ubah state logger.
  ///
  /// Riverpod menolak mengubah state provider saat widget tree sedang
  /// dibangun (build/layout/paint). Logger sering dipanggil dari dalam
  /// lifecycle widget — misalnya `RendererPool.acquire()` di `initState` —
  /// sehingga di sini perubahan ditunda satu tick kalau sedang di fase build.
  void _setStateSafe(List<LogEntry> next) {
    try {
      state = next;
    } catch (_) {
      // Assertion Riverpod: "Tried to modify a provider while the widget tree
      // was building". Tunda perubahannya sampai frame selesai.
      scheduleMicrotask(() {
        try {
          state = next;
        } catch (_) {
          // Provider sudah dibuang — abaikan.
        }
      });
    }
  }

  void debug(String source, String message, {String? deviceId}) =>
      log(LogLevel.debug, source, message, deviceId: deviceId);
  void info(String source, String message, {String? deviceId}) =>
      log(LogLevel.info, source, message, deviceId: deviceId);
  void warn(String source, String message, {String? deviceId}) =>
      log(LogLevel.warn, source, message, deviceId: deviceId);
  void error(String source, String message, {String? deviceId}) =>
      log(LogLevel.error, source, message, deviceId: deviceId);

  void clear() => state = const [];

  void _writeFile(LogEntry e) {
    final dir = ref.read(appDirProvider).value;
    if (dir == null) return;
    final day = e.time.toIso8601String().substring(0, 10);
    if (_sink == null || _sinkDay != day) {
      _sink?.close();
      final logs = Directory('${dir.path}${Platform.pathSeparator}logs');
      if (!logs.existsSync()) logs.createSync(recursive: true);
      _sink = File('${logs.path}${Platform.pathSeparator}$day.log').openWrite(mode: FileMode.append);
      _sinkDay = day;
    }
    try {
      _sink!.writeln(e.format());
    } catch (_) {
      // Log ke file bersifat best-effort.
    }
  }

  String export([List<LogEntry>? entries]) =>
      (entries ?? state).map((e) => e.format()).join('\n');

  /// Simpan [entries] ke `logs/export-<waktu>.txt`; mengembalikan path.
  Future<String?> exportToFile(List<LogEntry> entries) async {
    final dir = ref.read(appDirProvider).value;
    if (dir == null) return null;
    final logs = Directory('${dir.path}${Platform.pathSeparator}logs');
    if (!logs.existsSync()) logs.createSync(recursive: true);
    final stamp = DateTime.now().toIso8601String().replaceAll(':', '-').substring(0, 19);
    final file = File('${logs.path}${Platform.pathSeparator}export-$stamp.txt');
    await file.writeAsString(export(entries));
    return file.path;
  }
}

final loggerProvider = NotifierProvider<AppLogger, List<LogEntry>>(AppLogger.new);
