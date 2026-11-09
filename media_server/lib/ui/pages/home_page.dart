import 'package:fluent_ui/fluent_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';

import '../../core/config/config_store.dart';
import '../../core/network/server_service.dart';
import '../../core/protocol/protocol.dart';
import '../../features/activity/activity_feed.dart';
import '../../features/devices/device_registry.dart';
import '../../features/discovery/mdns_broadcaster.dart';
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
        const SizedBox(height: AppSpacing.xl),
        Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Expanded(
              child: HoverCard(
                padding: const EdgeInsets.all(AppSpacing.l),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const SectionHeader('Server'),
                    _status(
                      server.running ? AppColors.ok : AppColors.err,
                      server.running
                          ? 'HTTP/WS aktif di $ip:${server.port}'
                          : 'Server berhenti${server.error == null ? '' : ' — ${server.error}'}',
                    ),
                    const SizedBox(height: AppSpacing.s),
                    _status(
                      switch (mdns.state) {
                        MdnsState.running => AppColors.ok,
                        MdnsState.error => AppColors.err,
                        MdnsState.stopped => AppColors.standby,
                      },
                      switch (mdns.state) {
                        MdnsState.running => 'mDNS: ${mdns.serviceName} ($mdnsServiceType)',
                        MdnsState.error => 'mDNS gagal: ${mdns.error}',
                        MdnsState.stopped => 'mDNS tidak aktif',
                      },
                    ),
                    const SizedBox(height: AppSpacing.l),
                    const Text('PIN pairing', style: TextStyle(color: AppColors.textSecondary, fontSize: 12)),
                    Row(
                      children: [
                        Text(
                          pin.split('').join('  '),
                          style: const TextStyle(fontSize: 44, fontWeight: FontWeight.w700, letterSpacing: 2),
                        ),
                        const SizedBox(width: AppSpacing.m),
                        Tooltip(
                          message: 'Generate PIN baru (koneksi aktif tetap tersambung)',
                          child: IconButton(
                            icon: const Icon(FluentIcons.refresh),
                            onPressed: () => ref.read(pinProvider.notifier).regenerate(),
                          ),
                        ),
                      ],
                    ),
                    Text(
                      'Masukkan PIN ini di aplikasi NSVC Remote. Alamat manual: $ip:${cfg.port}',
                      style: const TextStyle(color: AppColors.textSecondary, fontSize: 12),
                    ),
                  ],
                ),
              ),
            ),
            const SizedBox(width: AppSpacing.l),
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
