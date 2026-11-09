import 'dart:convert';
import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shelf/shelf.dart';
import 'package:shelf/shelf_io.dart' as shelf_io;
import 'package:shelf_router/shelf_router.dart';
import 'package:shelf_web_socket/shelf_web_socket.dart';

import '../../features/devices/device_registry.dart';
import '../../features/upload/upload_service.dart';
import '../logger/app_logger.dart';
import 'signaling_hub.dart';

const appVersion = '1.0.0';

/// Status server untuk UI.
class ServerStatus {
  const ServerStatus({this.running = false, this.port = 8080, this.error});
  final bool running;
  final int port;
  final String? error;

  ServerStatus copyWith({bool? running, int? port, String? error}) =>
      ServerStatus(running: running ?? this.running, port: port ?? this.port, error: error);
}

class ServerStatusNotifier extends Notifier<ServerStatus> {
  @override
  ServerStatus build() {
    ref.keepAlive();
    return const ServerStatus();
  }

  void set(ServerStatus s) => state = s;
}

final serverStatusProvider =
    NotifierProvider<ServerStatusNotifier, ServerStatus>(ServerStatusNotifier.new);

/// HTTP + WebSocket server (shelf) di 0.0.0.0:port.
class ServerService {
  ServerService(this.ref);

  final Ref ref;
  HttpServer? _server;

  /// Fitur lain (upload, files) mendaftarkan route sebelum `start`.
  final List<void Function(Router router)> routeInstallers = [];

  bool get running => _server != null;

  /// Port yang benar-benar dipakai (berguna bila `start(0)` di test).
  int? get boundPort => _server?.port;

  AppLogger get _log => ref.read(loggerProvider.notifier);

  Future<void> start(int port) async {
    if (_server != null) await stop();
    final hub = ref.read(signalingHubProvider);

    final router = Router()
      ..get('/health', (Request req) {
        final devices = ref.read(deviceRegistryProvider);
        final online = devices.values.where((d) => d.online).length;
        return Response.ok(
          jsonEncode({
            'ok': true,
            'name': 'NSVC Server',
            'version': appVersion,
            'protocol': 1,
            'devices': online,
          }),
          headers: {'content-type': 'application/json'},
        );
      })
      ..get('/ws', (Request req) {
        final info = req.context['shelf.io.connection_info'] as HttpConnectionInfo?;
        final ip = info?.remoteAddress.address ?? '?';
        return webSocketHandler((channel, _) => hub.handleConnection(channel, ip))(req);
      });

    // Route upload & daftar file (B9.1).
    ref.read(uploadServiceProvider).installRoutes(router);

    for (final install in routeInstallers) {
      install(router);
    }

    final handler = const Pipeline()
        .addMiddleware(_logErrors())
        .addHandler(router.call);

    try {
      _server = await shelf_io.serve(handler, InternetAddress.anyIPv4, port, shared: true);
      _server!.idleTimeout = const Duration(seconds: 30);
      ref.read(serverStatusProvider.notifier).set(ServerStatus(running: true, port: port));
      _log.info(LogSource.server, 'server aktif di 0.0.0.0:$port');
    } catch (e) {
      ref.read(serverStatusProvider.notifier)
          .set(ServerStatus(running: false, port: port, error: e.toString()));
      _log.error(LogSource.server, 'gagal bind port $port: $e');
      rethrow;
    }
  }

  Future<void> stop() async {
    final s = _server;
    if (s == null) return;
    _server = null;
    await ref.read(signalingHubProvider).closeAll();
    await s.close(force: true);
    ref.read(serverStatusProvider.notifier).set(const ServerStatus(running: false));
    _log.info(LogSource.server, 'server berhenti');
  }

  Middleware _logErrors() => (inner) => (req) async {
        try {
          return await inner(req);
        } on HijackException {
          // WebSocket upgrade: shelf mengambil alih socket; bukan error.
          rethrow;
        } catch (e, st) {
          _log.error(LogSource.server, '${req.method} ${req.requestedUri.path}: $e\n$st');
          return Response.internalServerError(
            body: jsonEncode({'ok': false, 'error': 'internal'}),
            headers: {'content-type': 'application/json'},
          );
        }
      };
}

final serverServiceProvider = Provider<ServerService>((ref) {
  ref.keepAlive();
  final s = ServerService(ref);
  ref.onDispose(s.stop);
  return s;
});
