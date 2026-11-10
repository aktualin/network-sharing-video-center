// window_manager 0.6 menandai API 0.5 (windowManager/WindowOptions) deprecated,
// tetapi API nativeapi penggantinya belum stabil; tetap pakai legacy dulu
// (sama seperti lib/main.dart).
// ignore_for_file: deprecated_member_use
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:window_manager/legacy.dart';

import '../../core/logger/app_logger.dart';
import '../../core/network/signaling_hub.dart';
import '../../core/network/ws_connection.dart';
import '../../core/protocol/protocol.dart';
import '../output/output_manager.dart';

/// Menangani `window_command` dari HP (operator):
/// - `minimize` → minimisasi jendela server
/// - `restore`  → restore & fokus jendela server
/// - `query`    → kirim balik `window_state` ke HP
///
/// Hanya operator yang boleh mengirim perintah ini (dicek di SignalingHub).
class WindowCommandHandler {
  WindowCommandHandler(this.ref);

  final Ref ref;

  AppLogger get _log => ref.read(loggerProvider.notifier);

  void register() {
    final hub = ref.read(signalingHubProvider);
    hub.registerHandler(MessageType.windowCommand, _handle);
  }

  Future<void> _handle(WsConnection conn, SignalMessage msg) async {
    final cmd = WindowCommand.fromWire(msg.str('command'));
    if (cmd == null) return;

    switch (cmd) {
      case WindowCommand.minimize:
        await windowManager.minimize();
        _log.info(LogSource.signaling, 'window minimize dari ${conn.deviceId}');
      case WindowCommand.restore:
        // Kalau sedang dalam mode output fullscreen, restore dulu supaya
        // operator melihat dashboard, bukan kanvas program yang kosong.
        if (ref.read(outputManagerProvider).active) {
          await ref.read(outputManagerProvider.notifier).disable();
        }
        await windowManager.restore();
        await windowManager.focus();
        _log.info(LogSource.signaling, 'window restore dari ${conn.deviceId}');
      case WindowCommand.query:
        final minimized = await windowManager.isMinimized();
        final maximized = await windowManager.isMaximized();
        final state = minimized
            ? WindowState.minimized
            : (maximized ? WindowState.maximized : WindowState.normal);
        conn.send(SignalMessage.windowState(state: state));
    }
  }
}

final windowCommandHandlerProvider = Provider<WindowCommandHandler>((ref) {
  final handler = WindowCommandHandler(ref);
  handler.register();
  return handler;
});
