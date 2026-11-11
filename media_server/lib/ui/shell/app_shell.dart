import 'package:fluent_ui/fluent_ui.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:qr_flutter/qr_flutter.dart';

import '../../core/config/config_store.dart';
import '../../core/network/server_service.dart';
import '../../features/pairing/pairing_qr.dart';
import '../../features/pairing/pin_controller.dart';
import '../../features/output/output_manager.dart';
import '../../features/server_runtime.dart';
import '../../features/webrtc/talkback_sender.dart';
import '../pages/devices_page.dart';
import '../pages/home_page.dart';
import '../pages/log_page.dart';
import '../pages/network_page.dart';
import '../pages/settings_page.dart';
import '../pages/stage_page.dart';
import '../pages/topology_page.dart';
import '../theme/app_theme.dart';
import '../widgets/stage/output_view.dart';
import 'title_bar.dart';

enum AppPage { home, devices, stage, network, topology, log, settings }

final selectedPageProvider = NotifierProvider<SelectedPage, AppPage>(
  SelectedPage.new,
);

class SelectedPage extends Notifier<AppPage> {
  @override
  AppPage build() => AppPage.home;
  void select(AppPage p) => state = p;
}

/// Lebar sidebar dalam mode ringkas (hanya ikon).
const double kCompactPaneWidth = 48;

/// Lebar jendela minimum sebelum sidebar tampil melebar dengan label.
const double kExpandedPaneWidth = 1008;

class AppShell extends ConsumerStatefulWidget {
  const AppShell({super.key});

  @override
  ConsumerState<AppShell> createState() => _AppShellState();
}

class _AppShellState extends ConsumerState<AppShell> {
  static const _pages = [
    AppPage.home,
    AppPage.devices,
    AppPage.stage,
    AppPage.network,
    AppPage.topology,
    AppPage.log,
    AppPage.settings,
  ];

  /// Dipakai untuk memanggil `togglePane()` dari title bar.
  final GlobalKey<NavigationViewState> _navKey =
      GlobalKey<NavigationViewState>();

  @override
  void initState() {
    super.initState();
    // Nyalakan server, mDNS, ping loop setelah frame pertama.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      ref.read(serverRuntimeProvider).start();
    });
  }

  @override
  Widget build(BuildContext context) {
    final page = ref.watch(selectedPageProvider);
    final cfg = ref.watch(configValueProvider);
    final online = ref.watch(serverStatusProvider.select((s) => s.running));
    final name = cfg.serverName.isEmpty ? 'NSVC Server' : cfg.serverName;

    // Mode output: hanya program, tanpa navigasi.
    final output = ref.watch(outputManagerProvider);
    if (output.active) {
      return CallbackShortcuts(
        bindings: {
          const SingleActivator(LogicalKeyboardKey.escape): () =>
              ref.read(outputManagerProvider.notifier).disable(),
        },
        child: const Focus(autofocus: true, child: OutputView()),
      );
    }

    // Lebar jendela menentukan perilaku sidebar:
    // - ≥ 1008 px  → sidebar melebar (label + kartu PIN).
    // - 641–1007   → sidebar ringkas (ikon saja), ☰ membuka overlay.
    // - ≤ 640      → sidebar jadi overlay, konten penuh layar.
    final width = MediaQuery.sizeOf(context).width;
    final narrow = width < kExpandedPaneWidth;
    final minimal = width <= 640;

    return NavigationView(
      key: _navKey,
      titleBar: AppTitleBar(
        title: name,
        onMenu: narrow ? () => _navKey.currentState?.togglePane() : null,
        // Di mode ringkas sidebar occupies kolom kiri, jadi title bar
        // digeser agar tombol menu tidak menutupi ikon sidebar.
        leadingInset: minimal ? 0 : kCompactPaneWidth,
      ),
      pane: NavigationPane(
        selected: _pages.indexOf(page),
        onChanged: (i) =>
            ref.read(selectedPageProvider.notifier).select(_pages[i]),
        // `auto`: Fluent yang menentukan expanded/compact/minimal sesuai
        // lebar jendela, sehingga tidak ada lagi lebar sidebar hard-coded.
        displayMode: PaneDisplayMode.auto,
        size: const NavigationPaneSize(
          openWidth: 240,
          compactWidth: kCompactPaneWidth,
        ),
        header: _PaneHeader(name: name, online: online),
        items: [
          _item(AppPage.home, LucideIcons.house, 'Beranda'),
          _item(AppPage.devices, LucideIcons.smartphone, 'Perangkat'),
          _item(AppPage.stage, LucideIcons.monitor, 'Stage'),
          _item(AppPage.network, LucideIcons.network, 'Jaringan'),
          _item(AppPage.topology, LucideIcons.link, 'Topologi'),
          _item(AppPage.log, LucideIcons.fileText, 'Log'),
        ],
        footerItems: [
          PaneItemSeparator(),
          PaneItemHeader(header: const _PinCard()),
          PaneItemHeader(header: const _TalkbackButton()),
          _item(AppPage.settings, LucideIcons.settings, 'Pengaturan'),
        ],
      ),
      transitionBuilder: (child, animation) =>
          EntrancePageTransition(animation: animation, child: child),
      paneBodyBuilder: (item, child) {
        final body = switch (page) {
          AppPage.home => const HomePage(),
          AppPage.devices => const DevicesPage(),
          AppPage.stage => const StagePage(),
          AppPage.network => const NetworkPage(),
          AppPage.topology => const TopologyPage(),
          AppPage.log => const LogPage(),
          AppPage.settings => const SettingsPage(),
        };
        return KeyedSubtree(key: ValueKey(page), child: body);
      },
    );
  }

  PaneItem _item(AppPage p, IconData icon, String title) => PaneItem(
    key: ValueKey(p),
    icon: Icon(icon, size: 16),
    title: Text(title),
    body: const SizedBox.shrink(),
  );
}

/// Header sidebar: hanya tampil saat sidebar melebar (mode expanded).
/// Tombol buka/tutup sidebar ada di title bar (☰) supaya selalu terlihat.
class _PaneHeader extends StatelessWidget {
  const _PaneHeader({required this.name, required this.online});

  final String name;
  final bool online;

  @override
  Widget build(BuildContext context) {
    final dot = Tooltip(
      message: online ? 'Server aktif' : 'Server berhenti',
      child: Container(
        width: 8,
        height: 8,
        decoration: BoxDecoration(
          shape: BoxShape.circle,
          color: online ? AppColors.ok : AppColors.standby,
        ),
      ),
    );

    return LayoutBuilder(
      builder: (context, c) {
        // Mode ringkas: kolom sidebar hanya 48 px, nama tidak muat.
        if (c.maxWidth < 140) {
          return Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [dot],
          );
        }
        return Row(
          children: [
            Expanded(
              child: Text(
                name,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(fontWeight: FontWeight.w600),
              ),
            ),
            dot,
          ],
        );
      },
    );
  }
}

class _PinCard extends ConsumerWidget {
  const _PinCard();

  /// QR berisi IP, port, PIN: cadangan saat mDNS gagal (AP isolation,
  /// UDP 5353 diblokir). HP memindainya dari layar Discovery.
  void _showQr(BuildContext context, PairingQr qr) {
    showDialog<void>(
      context: context,
      barrierDismissible: true,
      builder: (context) => ContentDialog(
        title: const Text('Pindai dari HP'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Container(
              color: Colors.white,
              padding: const EdgeInsets.all(12),
              child: QrImageView(data: qr.encode(), size: 240),
            ),
            const SizedBox(height: AppSpacing.s),
            Text(
              '${qr.host}:${qr.port} · PIN ${qr.pin}',
              style: const TextStyle(
                fontSize: 12,
                color: AppColors.textSecondary,
              ),
            ),
          ],
        ),
        actions: [
          Button(
            onPressed: () => Navigator.of(context).pop(),
            child: const Text('Tutup'),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final pin = ref.watch(pinProvider);
    final ip = ref.watch(lanAddressProvider).value ?? '…';
    final cfg = ref.watch(configValueProvider);
    // Port aktif bisa berbeda dari cfg.port bila port pilihan sedang dipakai.
    final port = ref.watch(serverStatusProvider.select((s) => s.port));

    void openQr() => _showQr(
      context,
      PairingQr(host: ip, port: port, pin: pin, name: cfg.serverName),
    );

    return LayoutBuilder(
      builder: (context, c) {
        // Mode ringkas (sidebar ikon saja): cukup tombol QR + PIN ringkas.
        if (c.maxWidth < 140) {
          return Padding(
            padding: const EdgeInsets.symmetric(horizontal: 4),
            child: Tooltip(
              message: 'PIN ${pin.split('').join(' ')} · $ip:$port',
              child: IconButton(
                icon: const Icon(LucideIcons.qrCode, size: 16),
                onPressed: ip == '…' ? null : openQr,
              ),
            ),
          );
        }

        return Padding(
          padding: const EdgeInsets.fromLTRB(8, 4, 8, 8),
          child: Container(
            padding: const EdgeInsets.all(AppSpacing.m),
            decoration: BoxDecoration(
              color: AppColors.card,
              borderRadius: BorderRadius.circular(AppRadius.card),
              border: Border.all(color: AppColors.border),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Text(
                  'PIN pairing',
                  style: TextStyle(
                    color: AppColors.textSecondary,
                    fontSize: 11,
                  ),
                ),
                FittedBox(
                  fit: BoxFit.scaleDown,
                  alignment: Alignment.centerLeft,
                  child: Text(
                    pin.split('').join(' '),
                    style: const TextStyle(
                      fontSize: 22,
                      fontWeight: FontWeight.w700,
                      letterSpacing: 2,
                    ),
                  ),
                ),
                const SizedBox(height: 2),
                Text(
                  '$ip:$port',
                  style: const TextStyle(
                    color: AppColors.textSecondary,
                    fontSize: 11,
                  ),
                ),
                const SizedBox(height: 4),
                HyperlinkButton(
                  // Alamat LAN belum terbaca → QR belum bisa dibuat.
                  onPressed: ip == '…' ? null : openQr,
                  child: const Text(
                    'Tampilkan QR',
                    style: TextStyle(fontSize: 11),
                  ),
                ),
              ],
            ),
          ),
        );
      },
    );
  }
}

class _TalkbackButton extends ConsumerWidget {
  const _TalkbackButton();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final tb = ref.watch(talkbackSenderProvider);

    void toggle() {
      final notifier = ref.read(talkbackSenderProvider.notifier);
      if (tb.active) {
        notifier.stop();
      } else {
        notifier.start();
      }
    }

    return LayoutBuilder(
      builder: (context, c) {
        // Mode ringkas: hanya ikon mikrofon.
        if (c.maxWidth < 140) {
          return Padding(
            padding: const EdgeInsets.symmetric(horizontal: 4),
            child: Tooltip(
              message: tb.active
                  ? 'Talkback ON (${tb.deviceCount})'
                  : 'Talkback OFF',
              child: IconButton(
                icon: Icon(
                  LucideIcons.mic,
                  size: 16,
                  color: tb.active ? AppColors.ok : AppColors.textSecondary,
                ),
                onPressed: toggle,
              ),
            ),
          );
        }

        return Padding(
          padding: const EdgeInsets.fromLTRB(8, 0, 8, 4),
          child: Button(
            onPressed: toggle,
            child: Row(
              children: [
                Icon(
                  LucideIcons.mic,
                  size: 14,
                  color: tb.active ? AppColors.ok : AppColors.textSecondary,
                ),
                const SizedBox(width: AppSpacing.s),
                Flexible(
                  child: Text(
                    tb.active
                        ? 'Talkback ON (${tb.deviceCount})'
                        : 'Talkback OFF',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 11,
                      color: tb.active ? AppColors.ok : null,
                    ),
                  ),
                ),
              ],
            ),
          ),
        );
      },
    );
  }
}
