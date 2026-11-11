import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:media_remote/core/protocol/protocol.dart';

/// Server NSVC palsu berbasis dart:io (tanpa dependensi tambahan).
///
/// Dipakai test yang butuh server sungguhan: remote benar-benar membuka
/// WebSocket, mengirim `hello`, dan server membalas `hello_ack`.
class FakeServer {
  FakeServer._(this._server, this.socketPort);

  static Future<FakeServer> start() async {
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    final fake = FakeServer._(server, server.port);
    server.listen((request) async {
      if (!WebSocketTransformer.isUpgradeRequest(request)) {
        request.response.statusCode = 404;
        await request.response.close();
        return;
      }
      final socket = await WebSocketTransformer.upgrade(request);
      fake._sockets.add(socket);
      socket.listen((raw) {
        if (raw is! String) return;
        final msg = SignalMessage.decode(raw);
        fake.received.add(msg);
        fake._onMessage?.call(msg, fake);
      });
    });
    return fake;
  }

  final HttpServer _server;
  final int socketPort;
  final List<WebSocket> _sockets = [];
  final List<SignalMessage> received = [];

  void Function(SignalMessage msg, FakeServer server)? _onMessage;

  void onMessage(void Function(SignalMessage msg, FakeServer server) handler) {
    _onMessage = handler;
  }

  void send(SignalMessage msg) {
    for (final s in _sockets) {
      s.add(jsonEncode(msg.toJson()));
    }
  }

  /// Kirim teks mentah — dipakai untuk menguji amplop yang tidak bisa
  /// dihasilkan `SignalMessage` (mis. `v` versi lain).
  void sendRaw(String text) {
    for (final s in _sockets) {
      s.add(text);
    }
  }

  /// Semua pesan dari tipe tertentu yang sudah diterima.
  List<SignalMessage> receivedOfType(MessageType type) =>
      received.where((m) => m.type == type).toList();

  Future<void> close() async {
    for (final s in _sockets) {
      await s.close();
    }
    await _server.close(force: true);
  }
}

/// Tunggu sampai kondisi terpenuhi, atau gagal setelah [timeout].
Future<void> waitFor(
  bool Function() condition, {
  Duration timeout = const Duration(seconds: 5),
}) async {
  final deadline = DateTime.now().add(timeout);
  while (!condition()) {
    if (DateTime.now().isAfter(deadline)) {
      fail('timeout menunggu kondisi');
    }
    await Future<void>.delayed(const Duration(milliseconds: 20));
  }
}
