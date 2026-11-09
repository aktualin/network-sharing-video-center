import '../../core/protocol/protocol.dart';

enum ConnectionPhase {
  /// Belum pernah terhubung.
  idle,

  /// Sedang membuka koneksi WebSocket.
  connecting,

  /// Sudah `hello_ack`.
  connected,

  /// Koneksi putus, sedang mencoba lagi (backoff).
  reconnecting,

  /// Gagal total / ditolak server.
  failed,

  /// Server mengeluarkan perangkat (kick).
  kicked,
}

class SignalingStatus {
  const SignalingStatus({
    this.phase = ConnectionPhase.idle,
    this.host,
    this.port,
    this.serverName,
    this.role,
    this.pingMs,
    this.lastError,
    this.attempt = 0,
    this.nextRetrySeconds,
  });

  final ConnectionPhase phase;
  final String? host;
  final int? port;
  final String? serverName;
  final Role? role;
  final int? pingMs;
  final String? lastError;

  /// Jumlah percobaan reconnect berjalan.
  final int attempt;

  /// Sisa detik sebelum percobaan reconnect berikutnya.
  final int? nextRetrySeconds;

  bool get isConnected => phase == ConnectionPhase.connected;
  bool get isBusy =>
      phase == ConnectionPhase.connecting || phase == ConnectionPhase.reconnecting;
  bool get isOperator => role == Role.operator;

  String get statusText {
    switch (phase) {
      case ConnectionPhase.idle:
        return 'Terputus';
      case ConnectionPhase.connecting:
        return 'Menghubungkan…';
      case ConnectionPhase.connected:
        return 'Terhubung';
      case ConnectionPhase.reconnecting:
        return 'Menyambung ulang…';
      case ConnectionPhase.failed:
        return 'Gagal';
      case ConnectionPhase.kicked:
        return 'Dikeluarkan server';
    }
  }

  SignalingStatus copyWith({
    ConnectionPhase? phase,
    String? host,
    int? port,
    String? serverName,
    Role? role,
    int? pingMs,
    String? lastError,
    int? attempt,
    int? nextRetrySeconds,
    bool clearError = false,
    bool clearPing = false,
  }) =>
      SignalingStatus(
        phase: phase ?? this.phase,
        host: host ?? this.host,
        port: port ?? this.port,
        serverName: serverName ?? this.serverName,
        role: role ?? this.role,
        pingMs: clearPing ? null : (pingMs ?? this.pingMs),
        lastError: clearError ? null : (lastError ?? this.lastError),
        attempt: attempt ?? this.attempt,
        nextRetrySeconds: nextRetrySeconds ?? this.nextRetrySeconds,
      );
}
