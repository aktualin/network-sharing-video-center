import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_webrtc/flutter_webrtc.dart' hide MessageType;
import 'package:wakelock_plus/wakelock_plus.dart';

import '../../core/protocol/protocol.dart';
import '../../features/signaling/connection_manager.dart';
import '../../features/webrtc/rtc_sender.dart';
import '../widgets/connection_bar.dart';
import 'dashboard_screen.dart';
import 'media_screen.dart';
import 'servers_screen.dart';
import 'settings_screen.dart';
import 'studio_screen.dart';

/// Kerangka utama aplikasi remote setelah tersambung ke PC.
///
/// Lima tab:
/// 0. **Daftar PC** — status tiap PC, tambah/putuskan.
/// 1. **Bagikan** — share layar/kamera, kontrol kualitas, tombol Stop.
/// 2. **Kontrol Studio** — operator stage (layout, TAKE, dsb).
/// 3. **Media** — kirim berkas dan link YouTube/Web.
/// 4. **Pengaturan** — kualitas, audio, koneksi, info aplikasi.
///
/// Bottom navigation **tetap tampil saat berbagi** supaya operator bisa
/// berpindah ke Kontrol Studio atau Media tanpa menghentikan siaran; tombol
/// Stop ada di tab Bagikan.
class MainNavScreen extends ConsumerStatefulWidget {
  const MainNavScreen({super.key});

  /// Indeks tab Bagikan — tujuan tombol Back saat berada di tab lain.
  static const shareTab = 1;

  @override
  ConsumerState<MainNavScreen> createState() => _MainNavScreenState();
}

class _MainNavScreenState extends ConsumerState<MainNavScreen>
    with WidgetsBindingObserver {
  int _tabIndex = MainNavScreen.shareTab;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    WakelockPlus.disable();
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    // Foreground service menjaga koneksi selama berbagi; kalau tidak sedang
    // berbagi, proses yang mati tidak boleh meninggalkan koneksi menggantung.
    if (state == AppLifecycleState.detached) {
      final sharing = ref.read(rtcSenderProvider).active;
      if (!sharing) {
        ref.read(connectionManagerProvider.notifier).disconnectAll();
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final sender = ref.watch(rtcSenderProvider);

    ref.listen<RtcSenderState>(rtcSenderProvider, (prev, next) {
      if (next.active) {
        WakelockPlus.enable();
        if (next.kind == StreamKind.camera || next.kind == StreamKind.screen) {
          Helper.setSpeakerphoneOn(false);
        }
      } else {
        WakelockPlus.disable();
        Helper.setSpeakerphoneOn(true);
      }
    });

    return PopScope(
      canPop: !sender.active && _tabIndex == MainNavScreen.shareTab,
      onPopInvokedWithResult: (didPop, _) {
        if (didPop) return;
        if (sender.active) {
          ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(
              content: Text('Tekan Stop di tab Bagikan sebelum keluar'),
            ),
          );
          return;
        }
        // Tidak sedang berbagi: Back dari tab lain kembali ke tab Bagikan.
        setState(() => _tabIndex = MainNavScreen.shareTab);
      },
      child: Scaffold(
        body: Column(
          children: [
            ConnectionBar(
              onDisconnect: () =>
                  ref.read(connectionManagerProvider.notifier).disconnectAll(),
            ),
            Expanded(
              child: IndexedStack(
                index: _tabIndex,
                children: const [
                  ServersScreen(),
                  ShareScreen(),
                  StudioScreen(),
                  MediaScreen(),
                  SettingsScreen(),
                ],
              ),
            ),
          ],
        ),
        bottomNavigationBar: NavigationBar(
          selectedIndex: _tabIndex,
          onDestinationSelected: (i) => setState(() => _tabIndex = i),
          destinations: const [
            NavigationDestination(
              icon: Icon(Icons.cast_connected),
              label: 'Daftar PC',
            ),
            NavigationDestination(
              icon: Icon(Icons.screen_share_outlined),
              label: 'Bagikan',
            ),
            NavigationDestination(
              icon: Icon(Icons.dashboard_customize_outlined),
              label: 'Kontrol Studio',
            ),
            NavigationDestination(
              icon: Icon(Icons.perm_media_outlined),
              label: 'Media',
            ),
            NavigationDestination(
              icon: Icon(Icons.settings_outlined),
              label: 'Pengaturan',
            ),
          ],
        ),
      ),
    );
  }
}
