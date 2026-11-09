import 'dart:async';

import 'package:dio/dio.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/logger/app_logger.dart';
import 'signaling_client.dart';

/// Mengukur RTT ke server lewat HTTP `/health` (server tidak balas ping ke
/// client, jadi ping ini lewat HTTP).
class PingProbe extends Notifier<int?> {
  static const interval = Duration(seconds: 5);

  Timer? _timer;
  final _dio = Dio(BaseOptions(connectTimeout: const Duration(seconds: 3)));

  @override
  int? build() {
    ref.keepAlive();
    ref.onDispose(() {
      _timer?.cancel();
      _dio.close(force: true);
    });
    _timer = Timer.periodic(interval, (_) => probe());
    return null;
  }

  Future<void> probe() async {
    final connection = ref.read(signalingClientProvider);
    final host = connection.host;
    final port = connection.port;
    if (!connection.isConnected || host == null || port == null) {
      if (state != null) state = null;
      return;
    }
    final stopwatch = Stopwatch()..start();
    try {
      await _dio.get<Map<String, dynamic>>('http://$host:$port/health');
      stopwatch.stop();
      state = stopwatch.elapsedMilliseconds;
    } on DioException catch (e) {
      ref.read(appLoggerProvider).debug(LogSource.signaling, 'ping gagal: ${e.message}');
      if (state != null) state = null;
    }
  }
}

final serverPingProvider = NotifierProvider<PingProbe, int?>(PingProbe.new);
