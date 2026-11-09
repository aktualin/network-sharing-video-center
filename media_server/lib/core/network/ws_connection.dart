import 'package:web_socket_channel/web_socket_channel.dart';

import '../protocol/protocol.dart';

/// Satu koneksi WebSocket dari satu perangkat.
class WsConnection {
  WsConnection(this.channel, this.remoteAddress) : connectedAt = DateTime.now();

  final WebSocketChannel channel;
  final String remoteAddress;
  final DateTime connectedAt;

  String? deviceId;
  String? sessionToken;
  Role role = Role.source;
  bool closed = false;

  /// Pesan berturut-turut dengan token kosong/salah (lihat SignalingHub).
  int invalidTokenCount = 0;

  bool get authenticated => deviceId != null && sessionToken != null;

  void send(SignalMessage m) {
    if (closed) return;
    try {
      channel.sink.add(m.encode());
    } catch (_) {
      closed = true;
    }
  }

  Future<void> close([int code = 1000, String? reason]) async {
    if (closed) return;
    closed = true;
    try {
      await channel.sink.close(code, reason);
    } catch (_) {}
  }

  @override
  String toString() => 'WsConnection(${deviceId ?? 'anon'}@$remoteAddress)';
}
