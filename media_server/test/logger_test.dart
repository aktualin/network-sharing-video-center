import 'dart:io';

import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:media_server/core/logger/app_logger.dart';
import 'package:media_server/core/logger/log_filter.dart';
import 'package:media_server/core/logger/log_redactor.dart';

import 'helpers.dart';

/// Widget yang menulis log dari dalam `build()`.
///
/// Ini kondisi yang dulu bikin Riverpod melempar "Tried to modify a provider
/// while the widget tree was building" (lihat `RendererPool.acquire()` yang
/// dipanggil dari `initState`).
class _LogDuringBuild extends ConsumerWidget {
  const _LogDuringBuild();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    ref.read(loggerProvider.notifier).info(LogSource.server, 'log dari build');
    return const SizedBox.shrink();
  }
}


LogEntry entry(LogLevel level, String source, String msg, {String? device}) =>
    LogEntry(time: DateTime(2026, 11, 10, 9), level: level, source: source, message: msg, deviceId: device);

void main() {
  group('LogRedactor', () {
    test('PIN, token, bearer, password, URL TURN disamarkan', () {
      expect(LogRedactor.redact('Authorization: Bearer abcDEF123-_.x'), 'Authorization: Bearer ***');
      expect(LogRedactor.redact('{"pin":"1234","name":"a"}'), '{"pin":"***","name":"a"}');
      expect(LogRedactor.redact('pin=4821 salah'), 'pin=*** salah');
      expect(LogRedactor.redact('sessionToken: xYz_123'), 'sessionToken: ***');
      expect(LogRedactor.redact('"credential":"rahasia"'), '"credential":"***"');
      expect(LogRedactor.redact('turn:user:pass@10.0.0.1:3478'), 'turn:***@10.0.0.1:3478');
    });

    test('pesan biasa tidak berubah', () {
      const m = 'server aktif di 0.0.0.0:8080, 3 perangkat, pinned layout';
      expect(LogRedactor.redact(m), m);
    });
  });

  group('LogFilter', () {
    final entries = [
      entry(LogLevel.debug, LogSource.webrtc, 'candidate difilter', device: 'hp-a'),
      entry(LogLevel.info, LogSource.server, 'server aktif'),
      entry(LogLevel.warn, LogSource.upload, 'upload ditolak', device: 'hp-b'),
      entry(LogLevel.error, LogSource.webrtc, 'ICE gagal', device: 'hp-a'),
    ];

    test('level minimum', () {
      expect(const LogFilter(minLevel: LogLevel.warn).apply(entries).length, 2);
    });

    test('sumber, perangkat, teks', () {
      expect(const LogFilter(source: LogSource.webrtc).apply(entries).length, 2);
      expect(const LogFilter(deviceId: 'hp-b').apply(entries).single.message, 'upload ditolak');
      expect(const LogFilter(query: 'ice').apply(entries).single.level, LogLevel.error);
      // Cari juga cocok ke deviceId.
      expect(const LogFilter(query: 'HP-A').apply(entries).length, 2);
    });

    test('daftar perangkat unik terurut', () {
      expect(LogFilter.devicesIn(entries), ['hp-a', 'hp-b']);
    });
  });

  test('AppLogger menyamarkan rahasia dan ekspor ke file', () async {
    final (c, dir) = await testContainer();
    addTearDown(c.dispose);
    final log = c.read(loggerProvider.notifier);
    log.info(LogSource.server, 'login gagal pin=1234');
    expect(c.read(loggerProvider).last.message, 'login gagal pin=***');

    final path = await log.exportToFile(c.read(loggerProvider));
    expect(path, isNotNull);
    expect(path!.startsWith(dir.path), isTrue);
    final text = await File(path).readAsString();
    expect(text, contains('pin=***'));
    expect(text, isNot(contains('1234')));
  });

  testWidgets('AppLogger aman dipanggil dari dalam build widget',
      (tester) async {
    final container = widgetTestContainer();
    addTearDown(container.dispose);

    await tester.pumpWidget(UncontrolledProviderScope(
      container: container,
      child: const Directionality(
        textDirection: TextDirection.ltr,
        child: _LogDuringBuild(),
      ),
    ));
    await tester.pump();

    // Tidak ada exception Riverpod yang lolos ke widget tree.
    expect(tester.takeException(), isNull);
    // Log tetap tercatat (perubahan state ditunda satu tick bila perlu).
    final entries = container.read(loggerProvider);
    expect(entries.any((e) => e.message == 'log dari build'), isTrue);
  });
}
