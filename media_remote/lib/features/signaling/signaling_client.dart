import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/protocol/protocol.dart';
import 'connection_manager.dart';
import 'connection_state.dart';
import 'server_connection.dart';

export 'remote_config.dart';

/// Backoff reconnect dalam detik: 1, 2, 5, lalu 10 terus.
const _backoffSeconds = [1, 2, 5, 10];

/// Jeda (detik) sebelum percobaan ke-[attempt] (mulai 1): 1, 2, 5, lalu 10.
int _backoffFor(int attempt) =>
    _backoffSeconds[(attempt - 1).clamp(0, _backoffSeconds.length - 1)];

/// Klien WebSocket ke server — backward-compat wrapper di atas [ConnectionManager].
///
/// Meneruskan semua panggilan ke koneksi "primary" (server pertama yang
/// terhubung). UI lama yang masih memakai `signalingClientProvider` tidak
/// perlu diubah; hanya kode baru yang perlu memakai `connectionManagerProvider`.
class SignalingClient extends Notifier<SignalingStatus> {
  /// Handler per tipe pesan, dipakai fitur WebRTC/studio lama.
  final Map<MessageType, void Function(SignalMessage msg)> _handlers = {};

  /// Backoff — dipertahankan agar test lama masih bisa pakai `backoffFor`.
  static const backoffSeconds = [1, 2, 5, 10];
  static int backoffFor(int attempt) => _backoffFor(attempt);

  @override
  SignalingStatus build() {
    ref.keepAlive();
    // Pantau perubahan state dari ConnectionManager dan sync ke sini.
    ref.listen<ConnectionManagerState>(connectionManagerProvider, (_, next) {
      final primary = next.primary;
      if (primary != null) {
        state = primary;
      } else {
        state = const SignalingStatus();
      }
    });
    return const SignalingStatus();
  }

  ConnectionManager get _mgr => ref.read(connectionManagerProvider.notifier);

  // -------------------------------------------------------------------------
  // Koneksi (meneruskan ke ConnectionManager)
  // -------------------------------------------------------------------------

  /// Hubungkan ke server. Mendelegasikan ke [ConnectionManager.connect].
  Future<bool> connect({
    required String host,
    required int port,
    required String pin,
  }) =>
      _mgr.connect(host: host, port: port, pin: pin);

  /// Putuskan semua koneksi.
  Future<void> disconnect() => _mgr.disconnectAll();

  // -------------------------------------------------------------------------
  // API
  // -------------------------------------------------------------------------

  /// Kirim pesan ke server primary.
  bool send(SignalMessage msg) => _primaryConn?.send(msg) ?? false;

  /// Daftarkan handler untuk tipe pesan (dipakai fitur WebRTC/studio).
  void on(MessageType type, void Function(SignalMessage msg) handler) {
    _handlers[type] = handler;
    _primaryConn?.on(type, handler);
  }

  void removeHandler(MessageType type) {
    _handlers.remove(type);
    _primaryConn?.removeHandler(type);
  }

  String? get sessionToken => _primaryConn?.sessionToken;
  Role? get role => _primaryConn?.role;

  /// Koneksi primary — server pertama yang connected, atau yang pertama di map.
  ServerConnection? get _primaryConn {
    final mgr = ref.read(connectionManagerProvider.notifier);
    for (final conn in mgr.activeConnections) {
      if (conn.isConnected) return conn;
    }
    return mgr.activeConnections.isNotEmpty ? mgr.activeConnections.first : null;
  }
}

final signalingClientProvider =
    NotifierProvider<SignalingClient, SignalingStatus>(SignalingClient.new);
