import 'dart:convert';
import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:media_remote/core/config/session_store.dart';
import 'package:media_remote/core/database/app_database.dart';
import 'package:media_remote/core/database/server_dao.dart';
import 'package:media_remote/core/protocol/protocol.dart';
import 'package:media_remote/features/signaling/connection_manager.dart';
import 'package:media_remote/features/signaling/connection_state.dart';
import 'package:sqflite/sqflite.dart';

/// Server NSVC palsu: satu socket per koneksi, jadi tiap percobaan
/// bisa ditolak tanpa ganggu percobaan lain.
class _FakePairingServer {
  _FakePairingServer._(this._http, this.acceptedPin, this.acceptEmptyPin,
      this.closeWithoutReply);

  static Future<_FakePairingServer> start({
    required String acceptedPin,
    bool acceptEmptyPin = false,
    bool closeWithoutReply = false,
  }) async {
    final http = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    final s = _FakePairingServer._(
        http, acceptedPin, acceptEmptyPin, closeWithoutReply);
    http.listen((request) async {
      if (!WebSocketTransformer.isUpgradeRequest(request)) {
        request.response.statusCode = 404;
        await request.response.close();
        return;
      }
      final socket = await WebSocketTransformer.upgrade(request);
      socket.listen((raw) {
        if (raw is! String) return;
        final SignalMessage msg;
        try {
          msg = SignalMessage.decode(raw);
        } catch (_) {
          return;
        }
        if (msg.type != MessageType.hello) return;
        s.hellos.add(msg);
        final pin = msg.str('pin') ?? '';
        if (s.closeWithoutReply) {
          // Server menutup tanpa jawaban (mis. timeout hello).
          socket.close();
          return;
        }
        if (pin.isEmpty && !s.acceptEmptyPin) {
          // Server menolak tanpa PIN dan menutup koneksi (seperti server asli).
          socket.add(jsonEncode(SignalMessage.error(
            code: ErrorCode.authFailed,
            message: 'PIN salah',
            replyTo: msg.id,
          ).toJson()));
          socket.close();
          return;
        }
        if (pin.isEmpty || pin == s.acceptedPin) {
          socket.add(jsonEncode(SignalMessage.helloAck(
            sessionToken: 'token-abcdefgh',
            role: Role.source,
            serverName: 'PC Uji',
            config: const {},
          ).toJson()));
          return;
        }
        socket.add(jsonEncode(SignalMessage.error(
          code: ErrorCode.authFailed,
          message: 'PIN salah',
          replyTo: msg.id,
        ).toJson()));
        socket.close();
      });
    });
    return s;
  }

  final HttpServer _http;
  final String acceptedPin;
  final bool acceptEmptyPin;
  final bool closeWithoutReply;

  /// Semua pesan `hello` yang diterima server, berurutan.
  final List<SignalMessage> hellos = [];

  int get port => _http.port;

  List<String> get pins => hellos.map((m) => m.str('pin') ?? '').toList();

  Future<void> close() async => _http.close(force: true);
}

/// DAO palsu — tidak menyentuh SQLite saat test.
class _FakeDao extends ServerDao {
  _FakeDao() : super(_FakeDb());

  @override
  Future<int> upsert(SavedServer server) async => 1;

  @override
  Future<List<SavedServer>> listAll() async => const [];
}

class _FakeDb implements NsvcDatabase {
  @override
  Future<Database> get db => throw StateError('db tidak dipakai di test');

  @override
  Future<void> close() async {}
}

ProviderContainer _container() => ProviderContainer(
      overrides: [
        sessionStoreProvider.overrideWithValue(SessionStore(MemorySessionBackend())),
        deviceIdProvider.overrideWith((ref) async => 'hp-uji-1234'),
        serverDaoProvider.overrideWithValue(_FakeDao()),
      ],
    );

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('server menolak tanpa PIN → fase failed dan tidak ada retry PIN kosong',
      () async {
    final server = await _FakePairingServer.start(acceptedPin: '1234');
    final container = _container();
    addTearDown(() async {
      container.dispose();
      await server.close();
    });

    final mgr = container.read(connectionManagerProvider.notifier);
    final phase = await mgr.connectAndAwait(
      host: '127.0.0.1',
      port: server.port,
      pin: '',
      timeout: const Duration(seconds: 5),
    );

    expect(phase, ConnectionPhase.failed);
    final conn = mgr.connection('127.0.0.1:${server.port}');
    expect(conn, isNotNull);
    expect(conn!.authRejected, isTrue);
    expect(server.pins, ['']);

    // Tidak boleh ada percobaan ulang otomatis dengan PIN kosong: retry
    // hanya menambah kegagalan di server (risiko IP terkunci).
    await Future<void>.delayed(const Duration(milliseconds: 1500));
    expect(server.pins, ['']);
  });

  test('fallback: setelah auth gagal, remote bisa sambung dengan PIN benar',
      () async {
    final server = await _FakePairingServer.start(acceptedPin: '1234');
    final container = _container();
    addTearDown(() async {
      container.dispose();
      await server.close();
    });

    final mgr = container.read(connectionManagerProvider.notifier);
    final serverId = '127.0.0.1:${server.port}';

    final phase = await mgr.connectAndAwait(
      host: '127.0.0.1',
      port: server.port,
      pin: '',
      timeout: const Duration(seconds: 5),
    );
    expect(phase, ConnectionPhase.failed);

    // Fallback: user mengetik PIN → sambung ulang dengan PIN benar.
    final opened = await mgr.connect(
      host: '127.0.0.1',
      port: server.port,
      pin: '1234',
    );
    expect(opened, isTrue);

    final deadline = DateTime.now().add(const Duration(seconds: 5));
    while (DateTime.now().isBefore(deadline)) {
      if (mgr.statusOf(serverId)?.phase == ConnectionPhase.connected) break;
      await Future<void>.delayed(const Duration(milliseconds: 20));
    }
    expect(mgr.statusOf(serverId)?.phase, ConnectionPhase.connected);
    expect(server.pins, ['', '1234']);
  });

  test('server menerima tanpa PIN (pairing memory) → langsung connected', () async {
    final server = await _FakePairingServer.start(
      acceptedPin: '1234',
      acceptEmptyPin: true,
    );
    final container = _container();
    addTearDown(() async {
      container.dispose();
      await server.close();
    });

    final mgr = container.read(connectionManagerProvider.notifier);
    final phase = await mgr.connectAndAwait(
      host: '127.0.0.1',
      port: server.port,
      pin: '',
      timeout: const Duration(seconds: 5),
    );

    expect(phase, ConnectionPhase.connected);
    expect(server.pins, ['']);
  });

  test('server menutup tanpa jawaban → tidak ada retry PIN kosong berulang',
      () async {
    final server = await _FakePairingServer.start(
      acceptedPin: '1234',
      closeWithoutReply: true,
    );
    final container = _container();
    addTearDown(() async {
      container.dispose();
      await server.close();
    });

    final mgr = container.read(connectionManagerProvider.notifier);
    final serverId = '127.0.0.1:${server.port}';
    final phase = await mgr.connectAndAwait(
      host: '127.0.0.1',
      port: server.port,
      pin: '',
      timeout: const Duration(seconds: 5),
    );

    expect(phase, ConnectionPhase.failed);
    expect(mgr.statusOf(serverId)?.phase, ConnectionPhase.failed);

    // Backoff reconnect akan mencoba lagi tiap 1–10 detik: pastikan tidak
    // ada hello PIN kosong tambahan yang dikirim ke server.
    await Future<void>.delayed(const Duration(milliseconds: 2500));
    expect(server.pins, ['']);
  });

  test('server belum hidup → koneksi tetap mencoba ulang (reconnecting)',
      () async {
    // Ambil port bebas lalu tutup lagi → tidak ada yang listening.
    final probe = await _FakePairingServer.start(acceptedPin: '1234');
    final port = probe.port;
    await probe.close();

    final container = _container();
    addTearDown(container.dispose);

    final mgr = container.read(connectionManagerProvider.notifier);
    final opened = await mgr.connect(
      host: '127.0.0.1',
      port: port,
      pin: '1234',
    );
    expect(opened, isFalse);
    expect(mgr.statusOf('127.0.0.1:$port')?.phase, ConnectionPhase.reconnecting);
  });
}
