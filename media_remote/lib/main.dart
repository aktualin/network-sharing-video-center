import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'core/database/session_migration.dart';
import 'features/signaling/connection_manager.dart';
import 'features/signaling/connection_state.dart';
import 'features/webrtc/talkback_receiver.dart';
import 'ui/screens/discovery_screen.dart';
import 'ui/screens/main_nav_screen.dart';
import 'ui/theme/app_theme.dart';

void main() {
  WidgetsFlutterBinding.ensureInitialized();
  runApp(const ProviderScope(child: NsvcRemoteApp()));
}

class NsvcRemoteApp extends StatelessWidget {
  const NsvcRemoteApp({super.key});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'NSVC Remote Server',
      debugShowCheckedModeBanner: false,
      theme: buildDarkTheme(),
      home: const AppGate(),
    );
  }
}

/// Memilih layar: Home saat ada koneksi aktif, Discovery saat belum.
class AppGate extends ConsumerWidget {
  const AppGate({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    // Jalankan migrasi v1→v2 (tidak menunggu — UI tetap tampil)
    ref.watch(sessionMigrationProvider);
    // Aktifkan talkback receiver setelah session siap.
    ref.watch(talkbackReceiverProvider);

    final mgr = ref.watch(connectionManagerProvider);
    final showHome = mgr.connections.values.any(
      (s) =>
          s.phase == ConnectionPhase.connected ||
          s.phase == ConnectionPhase.reconnecting,
    );

    return AnimatedSwitcher(
      duration: const Duration(milliseconds: 200),
      child: showHome ? const MainNavScreen() : const DiscoveryScreen(),
    );
  }
}
