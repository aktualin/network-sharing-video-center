import 'package:fluent_ui/fluent_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';
import 'package:qr_flutter/qr_flutter.dart';

import '../../core/config/config_store.dart';
import '../../core/network/server_service.dart';
import '../../core/protocol/protocol.dart';
import '../../features/activity/activity_feed.dart';
import '../../features/stats/bandwidth_history.dart';
import '../../features/devices/connected_device.dart';
import '../../features/devices/device_registry.dart';
import '../../features/discovery/mdns_broadcaster.dart';
import '../../features/pairing/pairing_qr.dart';
import '../../features/pairing/pin_controller.dart';
import '../shell/app_shell.dart';
import '../theme/app_theme.dart';
import '../widgets/widgets.dart';

/// Widget mini Program dan aksi output; diisi Fase 7. Null = belum tersedia.
final homeProgramPreviewProvider = Provider<Widget Function()?>((ref) => null);
final homeOutputActionProvider = Provider<VoidCallback?>((ref) => null);

class HomePage extends ConsumerWidget {
  const HomePage({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final cfg = ref.watch(configValueProvider);
    final devices = ref.watch(deviceRegistryProvider);
    final onlineCount = ref.watch(onlineCountProvider);
    final avgPing = ref.watch(avgPingProvider);
    final server = ref.watch(serverStatusProvider);
    final mdns = ref.watch(mdnsProvider);
    final pin = ref.watch(pinProvider);
    final ip = ref.watch(lanAddressProvider).value ?? '…';
    final activity = ref.watch(activityFeedProvider);
    final programPreview = ref.watch(homeProgramPreviewProvider);
    final outputAction = ref.watch(homeOutputActionProvider);

    final streams = devices.values.where((d) => d.online).fold<int>(0, (a, d) => a + d.activeStreams.length);
    final onAir = devices.values.where((d) => d.online && d.stageStatus == StageStatus.onAir).length;
    final transports = devices.values.where((d) => d.online && d.transport != null).map((d) => d.transport!).toSet();
    final transportText = transports.isEmpty
        ? cfg.transportMode.wire.replaceAll('_', ' ').toUpperCase()
        : transports.map((t) => t.toUpperCase()).join('/');

    return ScaffoldPage.scrollable(
      header: const PageHeader(title: Text('Beranda')),
      padding: const EdgeInsets.all(AppSpacing.xl),
      children: [
        Row(
          children: [
            Expanded(
              child: StatCard(
                label: 'HP online',
                value: '$onlineCount',
                icon: FluentIcons.cell_phone,
                onTap: () => ref.read(selectedPageProvider.notifier).select(AppPage.devices),
              ),
            ),
            const SizedBox(width: AppSpacing.m),
            Expanded(child: StatCard(label: 'Stream aktif', value: '$streams', icon: FluentIcons.streaming)),
            const SizedBox(width: AppSpacing.m),
            Expanded(
              child: StatCard(
                label: 'Rata-rata ping',
                value: avgPing == null ? '—' : '$avgPing ms',
                icon: FluentIcons.speed_high,
                accent: PingBadge.colorFor(avgPing),
              ),
            ),
            const SizedBox(width: AppSpacing.m),
            Expanded(child: StatCard(label: 'Transport', value: transportText, icon: FluentIcons.network_tower)),
            const SizedBox(width: AppSpacing.m),
            Expanded(
              child: StatCard(
                label: 'Sedang ON AIR',
                value: '$onAir',
                icon: FluentIcons.circle_fill,
                accent: onAir > 0 ? AppColors.onAir : null,
                caption: onAir == 1 ? 'perangkat' : 'perangkat',
              ),
            ),
          ],
        ),
        const SizedBox(height: AppSpacing.l),
        _BandwidthChart(),
        const SizedBox(height: AppSpacing.xl),
        Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            // ── Kolom kiri: QR + alamat + PIN ──────────────────────────────
            SizedBox(
              width: 360,
              child: HoverCard(
                padding: const EdgeInsets.all(AppSpacing.l),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const SectionHeader('Sambungkan HP'),
                    const SizedBox(height: AppSpacing.m),

                    // QR besar ≥300px
                    Center(
                      child: ip == '…'
                          ? const SizedBox(
                              width: 300,
                              height: 300,
                              child: Center(child: ProgressRing()),
                            )
                          : QrImageView(
                              data: PairingQr(
                                host: ip,
                                port: server.port,
                                pin: pin,
                              ).encode(),
                              size: 300,
                              backgroundColor: Colors.white,
                              padding: const EdgeInsets.all(AppSpacing.m),
                            ),
                    ),
                    const SizedBox(height: AppSpacing.m),

                    // IP:port
                    Center(
                      child: Text(
                        '$ip:${server.port}',
                        style: const TextStyle(
                          fontSize: 15,
                          fontWeight: FontWeight.w600,
                          letterSpacing: 0.5,
                        ),
                      ),
                    ),
                    const SizedBox(height: AppSpacing.s),

                    // PIN besar
                    const Center(
                      child: Text(
                        'PIN',
                        style: TextStyle(color: AppColors.textSecondary, fontSize: 12),
                      ),
                    ),
                    Row(
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [
                        Text(
                          pin.split('').join('  '),
                          style: const TextStyle(
                            fontSize: 48,
                            fontWeight: FontWeight.w700,
                            letterSpacing: 4,
                          ),
                        ),
                        const SizedBox(width: AppSpacing.s),
                        Tooltip(
                          message: 'Generate PIN baru (koneksi aktif tetap tersambung)',
                          child: IconButton(
                            icon: const Icon(FluentIcons.refresh, size: 16),
                            onPressed: () => ref.read(pinProvider.notifier).regenerate(),
                          ),
                        ),
                      ],
                    ),

                    // Status server + mDNS
                    const SizedBox(height: AppSpacing.m),
                    _status(
                      server.running ? AppColors.ok : AppColors.err,
                      server.running
                          ? 'HTTP/WS aktif'
                          : 'Server berhenti${server.error == null ? '' : ' — ${server.error}'}',
                    ),
                    const SizedBox(height: AppSpacing.xs),
                    _status(
                      switch (mdns.state) {
                        MdnsState.running => AppColors.ok,
                        MdnsState.error => AppColors.err,
                        MdnsState.stopped => AppColors.standby,
                      },
                      switch (mdns.state) {
                        MdnsState.running => 'mDNS aktif',
                        MdnsState.error => 'mDNS gagal: ${mdns.error}',
                        MdnsState.stopped => 'mDNS tidak aktif',
                      },
                    ),
                  ],
                ),
              ),
            ),
            const SizedBox(width: AppSpacing.l),

            // ── Kolom tengah: daftar HP online ─────────────────────────────
            Expanded(
              child: HoverCard(
                padding: const EdgeInsets.all(AppSpacing.l),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    SectionHeader('HP Terhubung ($onlineCount)'),
                    const SizedBox(height: AppSpacing.s),
                    if (onlineCount == 0)
                      const Padding(
                        padding: EdgeInsets.symmetric(vertical: AppSpacing.xl),
                        child: Center(
                          child: Text(
                            'Belum ada HP terhubung.\nScan QR atau masukkan alamat manual di aplikasi Remote.',
                            textAlign: TextAlign.center,
                            style: TextStyle(color: AppColors.textSecondary),
                          ),
                        ),
                      )
                    else
                      for (final d in devices.values.where((d) => d.online))
                        Padding(
                          padding: const EdgeInsets.only(bottom: AppSpacing.s),
                          child: _DeviceRow(device: d),
                        ),
                  ],
                ),
              ),
            ),
            const SizedBox(width: AppSpacing.l),

            // ── Kolom kanan: Program sekarang ───────────────────────────────
            Expanded(
              child: HoverCard(
                padding: const EdgeInsets.all(AppSpacing.l),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const SectionHeader('Program sekarang'),
                    AspectRatio(
                      aspectRatio: 16 / 9,
                      child: Container(
                        decoration: BoxDecoration(
                          color: AppColors.bg,
                          borderRadius: BorderRadius.circular(6),
                          border: Border.all(color: onAir > 0 ? AppColors.onAir : AppColors.border, width: onAir > 0 ? 2 : 1),
                        ),
                        clipBehavior: Clip.antiAlias,
                        child: programPreview?.call() ??
                            const EmptyState(icon: FluentIcons.t_v_monitor, title: 'Stage belum aktif'),
                      ),
                    ),
                    const SizedBox(height: AppSpacing.m),
                    Row(
                      children: [
                        FilledButton(
                          onPressed: () => ref.read(selectedPageProvider.notifier).select(AppPage.stage),
                          child: const Text('Buka Stage'),
                        ),
                        const SizedBox(width: AppSpacing.s),
                        Button(
                          onPressed: outputAction,
                          child: const Text('Output fullscreen'),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
            ),
          ],
        ),
        const SizedBox(height: AppSpacing.xl),
        HoverCard(
          padding: const EdgeInsets.all(AppSpacing.l),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const SectionHeader('Aktivitas terbaru'),
              if (activity.isEmpty)
                const Text('Belum ada aktivitas', style: TextStyle(color: AppColors.textSecondary))
              else
                for (final a in activity.take(5))
                  Padding(
                    padding: const EdgeInsets.only(bottom: AppSpacing.s),
                    child: Row(
                      children: [
                        Text(DateFormat.Hms().format(a.time),
                            style: const TextStyle(color: AppColors.textSecondary, fontSize: 12,
                                fontFeatures: [FontFeature.tabularFigures()])),
                        const SizedBox(width: AppSpacing.m),
                        Icon(_iconFor(a.kind), size: 12, color: AppColors.textSecondary),
                        const SizedBox(width: AppSpacing.s),
                        Expanded(child: Text(a.text)),
                      ],
                    ),
                  ),
            ],
          ),
        ),
      ],
    );
  }

  Widget _status(Color c, String text) => Row(
        children: [
          Container(width: 8, height: 8, decoration: BoxDecoration(shape: BoxShape.circle, color: c)),
          const SizedBox(width: AppSpacing.s),
          Expanded(child: Text(text, style: const TextStyle(fontSize: 13))),
        ],
      );

  IconData _iconFor(ActivityKind k) => switch (k) {
        ActivityKind.device => FluentIcons.cell_phone,
        ActivityKind.stream => FluentIcons.streaming,
        ActivityKind.stage => FluentIcons.t_v_monitor,
        ActivityKind.file => FluentIcons.document,
        ActivityKind.youtube => FluentIcons.video,
        ActivityKind.system => FluentIcons.server,
      };
}

// ── Chart bandwidth ─────────────────────────────────────────────────────────

class _BandwidthChart extends ConsumerWidget {
  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final samples = ref.watch(bandwidthHistoryProvider);
    final values = samples.map((s) => s.inKbps.toDouble()).toList();
    final last = samples.isEmpty ? 0 : samples.last.inKbps;
    final label = last >= 1000
        ? '${(last / 1000).toStringAsFixed(1)} Mbps'
        : '$last kbps';

    return HoverCard(
      padding: const EdgeInsets.all(AppSpacing.l),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              const SectionHeader('Bandwidth masuk'),
              const Spacer(),
              Text(label,
                  style: const TextStyle(
                      fontSize: 13,
                      fontWeight: FontWeight.w600,
                      color: AppColors.textSecondary)),
            ],
          ),
          const SizedBox(height: AppSpacing.s),
          Sparkline(values: values, height: 60, color: AppColors.ok),
        ],
      ),
    );
  }
}

// ── Widget baris HP ─────────────────────────────────────────────────────────

class _DeviceRow extends StatelessWidget {
  const _DeviceRow({required this.device});

  final ConnectedDevice device;

  @override
  Widget build(BuildContext context) {
    final streamLabel = device.activeStreams.isEmpty
        ? 'Idle'
        : device.activeStreams.map((s) => s.label).join(', ');
    final pingText = device.wsPingMs != null ? '${device.wsPingMs} ms' : '—';
    final onAirColor = device.stageStatus == StageStatus.onAir ? AppColors.onAir : AppColors.textSecondary;

    return HoverCard(
      padding: const EdgeInsets.symmetric(horizontal: AppSpacing.m, vertical: AppSpacing.s),
      child: Row(
        children: [
          DeviceAvatar(name: device.name, size: 32),
          const SizedBox(width: AppSpacing.m),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(device.name, style: const TextStyle(fontWeight: FontWeight.w600, fontSize: 13)),
                Text(
                  '$streamLabel  •  $pingText',
                  style: const TextStyle(color: AppColors.textSecondary, fontSize: 11),
                ),
              ],
            ),
          ),
          if (device.stageStatus == StageStatus.onAir)
            Padding(
              padding: const EdgeInsets.only(left: AppSpacing.s),
              child: Text('ON AIR', style: TextStyle(color: onAirColor, fontSize: 10, fontWeight: FontWeight.w700)),
            ),
        ],
      ),
    );
  }
}
