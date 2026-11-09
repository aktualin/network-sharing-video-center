import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'features/signaling/connection_state.dart';
import 'features/signaling/signaling_client.dart';
import 'ui/screens/discovery_screen.dart';
import 'ui/screens/home_screen.dart';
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
      title: 'NSVC Remote',
      debugShowCheckedModeBanner: false,
      theme: buildDarkTheme(),
      home: const AppGate(),
    );
  }
}

/// Memilih layar: Home saat terhubung (atau sedang menyambung ulang),
/// Discovery saat belum terhubung.
class AppGate extends ConsumerWidget {
  const AppGate({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final phase = ref.watch(
      signalingClientProvider.select((s) => s.phase),
    );
    final showHome = phase == ConnectionPhase.connected ||
        phase == ConnectionPhase.reconnecting;
    return AnimatedSwitcher(
      duration: const Duration(milliseconds: 200),
      child: showHome ? const HomeScreen() : const DiscoveryScreen(),
    );
  }
}
