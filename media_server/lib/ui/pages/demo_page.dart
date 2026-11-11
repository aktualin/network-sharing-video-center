import 'dart:async';
import 'dart:math';

import 'package:fluent_ui/fluent_ui.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../../core/protocol/protocol.dart';
import '../theme/app_theme.dart';
import '../widgets/widgets.dart';

/// Halaman demo sementara untuk memverifikasi widget reusable (B1.2).
class DemoPage extends StatefulWidget {
  const DemoPage({super.key});
  @override
  State<DemoPage> createState() => _DemoPageState();
}

class _DemoPageState extends State<DemoPage> {
  final _rng = Random();
  final _ping = <double>[];
  double _vu = 0.3;
  Timer? _t;

  @override
  void initState() {
    super.initState();
    _t = Timer.periodic(const Duration(milliseconds: 500), (_) {
      setState(() {
        _ping.add(20 + _rng.nextDouble() * 60 + (_rng.nextInt(10) == 0 ? 120 : 0));
        if (_ping.length > 60) _ping.removeAt(0);
        _vu = (_vu + (_rng.nextDouble() - 0.5) * 0.4).clamp(0.0, 1.0);
      });
    });
  }

  @override
  void dispose() {
    _t?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return ScaffoldPage.scrollable(
      header: const PageHeader(title: Text('Demo widget')),
      padding: const EdgeInsets.all(AppSpacing.xl),
      children: [
        const SectionHeader('StatCard'),
        Row(
          children: [
            Expanded(child: StatCard(label: 'HP online', value: '4', icon: LucideIcons.smartphone, onTap: () {})),
            const SizedBox(width: AppSpacing.m),
            const Expanded(child: StatCard(label: 'Stream aktif', value: '5', icon: LucideIcons.radio)),
            const SizedBox(width: AppSpacing.m),
            const Expanded(child: StatCard(label: 'Rata-rata ping', value: '23 ms', icon: LucideIcons.gauge, caption: 'maks 88 ms')),
            const SizedBox(width: AppSpacing.m),
            const Expanded(child: StatCard(label: 'ON AIR', value: '2', icon: LucideIcons.circleDot, accent: AppColors.onAir)),
          ],
        ),
        const SizedBox(height: AppSpacing.xl),
        const SectionHeader('Badges'),
        const Wrap(
          spacing: AppSpacing.m,
          runSpacing: AppSpacing.s,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            PingBadge(23), PingBadge(96), PingBadge(240), PingBadge(null),
            TransportChip(protocol: 'udp'), TransportChip(protocol: 'tcp'),
            TransportChip(protocol: 'udp', relay: true), TransportChip(),
            OnAirBadge(StageStatus.onAir), OnAirBadge(StageStatus.preview), OnAirBadge(StageStatus.standby),
            LiveBadge(), RoleBadge(Role.operator), RoleBadge(Role.source),
          ],
        ),
        const SizedBox(height: AppSpacing.xl),
        const SectionHeader('DeviceAvatar'),
        const Row(
          children: [
            DeviceAvatar(name: 'Tablet Budi'),
            SizedBox(width: AppSpacing.m),
            DeviceAvatar(name: 'HP Sari', online: false),
            SizedBox(width: AppSpacing.m),
            DeviceAvatar(name: 'HP Andi', size: 48, icon: LucideIcons.tablet),
          ],
        ),
        const SizedBox(height: AppSpacing.xl),
        const SectionHeader('Sparkline & VuMeter'),
        Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Expanded(
              child: HoverCard(
                child: Sparkline(values: _ping, maxValue: 200, threshold: 150, height: 80),
              ),
            ),
            const SizedBox(width: AppSpacing.m),
            HoverCard(
              child: Row(
                children: [
                  VuMeter(level: _vu),
                  const SizedBox(width: AppSpacing.s),
                  VuMeter(level: 1 - _vu),
                ],
              ),
            ),
          ],
        ),
        const SizedBox(height: AppSpacing.xl),
        const SectionHeader('EmptyState'),
        const SizedBox(
          height: 160,
          child: EmptyState(
            icon: LucideIcons.unplug,
            title: 'Belum ada perangkat',
            message: 'Buka aplikasi NSVC Remote di HP dan masukkan PIN.',
          ),
        ),
      ],
    );
  }
}
