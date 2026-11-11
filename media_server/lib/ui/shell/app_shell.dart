import 'package:fluent_ui/fluent_ui.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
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

  bool _paneOpen = false;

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

    return NavigationView(
      titleBar: AppTitleBar(
        title: name,
        onMenu: () => setState(() => _paneOpen = !_paneOpen),
        menuOpen: _paneOpen,
      ),
      pane: NavigationPane(
        selected: _pages.indexOf(page),
        onChanged: (i) =>
            ref.read(selectedPageProvider.notifier).select(_pages[i]),
        displayMode: _paneOpen
            ? PaneDisplayMode.expanded
            : PaneDisplayMode.compact,
        size: const NavigationPaneSize(openWidth: 240, compactWidth: 48),
        header: _PaneHeader(name: name, online: online),
        items: [
          _item(AppPage.home, FluentIcons.home, 'Beranda'),
          _item(AppPage.devices, FluentIcons.cell_phone, 'Perangkat'),
          _item(AppPage.stage, FluentIcons.t_v_monitor, 'Stage'),
          _item(AppPage.network, FluentIcons.network_tower, 'Jaringan'),
          _item(AppPage.topology, FluentIcons.link, 'Topologi'),
          _item(AppPage.log, FluentIcons.text_document, 'Log'),
        ],
        footerItems: [
          PaneItemSeparator(),
          PaneItemHeader(header: const _PinCard()),
          PaneItemHeader(header: const _TalkbackButton()),
          _item(AppPage.settings, FluentIcons.settings, 'Pengaturan'),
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
        Tooltip(
          message: online ? 'Server aktif' : 'Server berhenti',
          child: Container(
            width: 8,
            height: 8,
            decoration: BoxDecoration(
              shape: BoxShape.circle,
              color: online ? AppColors.ok : AppColors.standby,
            ),
          ),
        ),
      ],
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
              style: TextStyle(color: AppColors.textSecondary, fontSize: 11),
            ),
            Text(
              pin.split('').join(' '),
              style: const TextStyle(
                fontSize: 22,
                fontWeight: FontWeight.w700,
                letterSpacing: 2,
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
              onPressed: ip == '…'
                  ? null
                  : () => _showQr(
                      context,
                      PairingQr(
                        host: ip,
                        port: port,
                        pin: pin,
                        name: cfg.serverName,
                      ),
                    ),
              child: const Text('Tampilkan QR', style: TextStyle(fontSize: 11)),
            ),
          ],
        ),
      ),
    );
  }
}

class _TalkbackButton extends ConsumerWidget {
  const _TalkbackButton();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final tb = ref.watch(talkbackSenderProvider);

    return Padding(
      padding: const EdgeInsets.fromLTRB(8, 0, 8, 4),
      child: Button(
        onPressed: () {
          final notifier = ref.read(talkbackSenderProvider.notifier);
          if (tb.active) {
            notifier.stop();
          } else {
            notifier.start();
          }
        },
        child: Row(
          children: [
            Icon(
              FluentIcons.microphone,
              size: 14,
              color: tb.active ? AppColors.ok : AppColors.textSecondary,
            ),
            const SizedBox(width: AppSpacing.s),
            Text(
              tb.active ? 'Talkback ON (${tb.deviceCount})' : 'Talkback OFF',
              style: TextStyle(
                fontSize: 11,
                color: tb.active ? AppColors.ok : null,
              ),
            ),
          ],
        ),
      ),
    );
  }
}
