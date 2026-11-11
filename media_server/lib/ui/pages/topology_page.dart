import 'package:fluent_ui/fluent_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:nsvc_shared/nsvc_shared.dart';

import '../../core/network/signaling_hub.dart';
import '../../features/devices/connected_device.dart';
import '../../features/devices/device_registry.dart';
import '../../features/relay/relay_link_stats.dart';
import '../../features/relay/relay_manager.dart';
import '../../features/relay/relay_topology.dart';
import '../../features/relay/topology_builder.dart';
import '../theme/app_theme.dart';

/// Halaman Topologi (Stage 6 — observability).
///
/// Menampilkan tree relay yang dihitung hub, peran tiap node, dan statistik
/// per edge (bitrate, loss, RTT) supaya operator bisa melihat node mana yang
/// bermasalah tanpa membuka log.
class TopologyPage extends ConsumerWidget {
  const TopologyPage({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final manager = ref.watch(relayManagerProvider);
    final assignment = ref.watch(relayTopologyProvider);
    final linkStats = ref.watch(relayLinkStatsProvider);
    final devices = ref.watch(sortedDevicesProvider);

    final tree = manager.topology;
    final hub = ref.watch(signalingHubProvider);

    return ScaffoldPage.scrollable(
      header: const PageHeader(title: Text('Topologi')),
      children: [
        _SummaryCard(manager: manager, tree: tree),
        const SizedBox(height: AppSpacing.m),
        _BroadcastCard(
          report: hub.lastBroadcastReport,
          pending: hub.pendingBroadcasts,
          deviceCount: hub.connectedCount,
        ),
        const SizedBox(height: AppSpacing.m),
        if (tree == null)
          _NoTopology(manager: manager, assignment: assignment)
        else
          _TreeView(tree: tree, linkStats: linkStats),
        const SizedBox(height: AppSpacing.m),
        _DeviceTable(devices: devices),
      ],
    );
  }
}

class _SummaryCard extends StatelessWidget {
  const _SummaryCard({required this.manager, required this.tree});

  final RelayManager manager;
  final RelayTopology? tree;

  @override
  Widget build(BuildContext context) {
    final tree = this.tree;
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(AppSpacing.l),
        child: Wrap(
          spacing: AppSpacing.xl,
          runSpacing: AppSpacing.s,
          children: [
            _Stat(label: 'Peran', value: _roleLabel(manager)),
            _Stat(label: 'PC di tree', value: '${tree?.pcCount ?? 0}'),
            _Stat(label: 'Kedalaman', value: '${tree?.depth ?? 0}'),
            _Stat(label: 'Fan-out maks', value: '${manager.fanOutMax}'),
            _Stat(label: 'Link aktif', value: '${manager.linkCount}'),
            _Stat(
              label: 'Menunggu',
              value: '${manager.pendingCandidates.length}',
            ),
          ],
        ),
      ),
    );
  }

  static String _roleLabel(RelayManager manager) {
    if (manager.isSuppressedHub) return 'Menyerah (konflik)';
    if (manager.isHub) {
      return manager.isPromotedHub ? 'Hub (failover)' : 'Hub';
    }
    if (manager.selfNode != null) return 'Sub-relay / Leaf';
    return 'Mesh';
  }
}

/// Ringkasan antrean broadcast terakhir (Stage 6).
///
/// Kalau operator menyimpan pengaturan jaringan atau mengunggah berkas di
/// tengah 100 PC, pengiriman dilakukan bertahap. Angka di sini menunjukkan
/// apakah ada PC yang terlewat.
class _BroadcastCard extends StatelessWidget {
  const _BroadcastCard({
    required this.report,
    required this.pending,
    required this.deviceCount,
  });

  final BroadcastReport report;
  final int pending;
  final int deviceCount;

  @override
  Widget build(BuildContext context) {
    final text = report.targets == 0
        ? 'Belum ada broadcast berantrean.'
        : 'Broadcast terakhir: ${report.summary}';
    final color = report.targets == 0
        ? AppColors.textSecondary
        : (report.allOk ? AppColors.ok : AppColors.warn);
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(AppSpacing.l),
        child: Wrap(
          spacing: AppSpacing.xl,
          runSpacing: AppSpacing.s,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            Text(text, style: TextStyle(fontSize: 12, color: color)),
            _Stat(label: 'PC terhubung', value: '$deviceCount'),
            _Stat(label: 'Antrean kirim', value: '$pending'),
          ],
        ),
      ),
    );
  }
}

class _Stat extends StatelessWidget {
  const _Stat({required this.label, required this.value});

  final String label;
  final String value;

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        Text(
          label,
          style: const TextStyle(fontSize: 11, color: AppColors.textSecondary),
        ),
        Text(
          value,
          style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w600),
        ),
      ],
    );
  }
}

class _NoTopology extends StatelessWidget {
  const _NoTopology({required this.manager, required this.assignment});

  final RelayManager manager;
  final RelayTopologyState assignment;

  @override
  Widget build(BuildContext context) {
    final String text;
    if (manager.isHub) {
      text =
          'Hub aktif — menunggu laporan topologi dari HP. '
          'HP harus terhubung ke server ini dan melaporkan PC lain yang dijangkaunya.';
    } else if (assignment.hasAssignment) {
      text =
          'PC ini adalah ${assignment.role.wire} tier ${assignment.tier} '
          'dari hub ${assignment.hubId}.';
    } else {
      text =
          'Mesh biasa — belum ada penugasan tree dari hub. '
          'Nyalakan "Jadikan PC ini hub relay" di halaman Jaringan, '
          'atau tunggu hub menugaskan PC ini.';
    }
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(AppSpacing.l),
        child: Text(text, style: const TextStyle(fontSize: 12)),
      ),
    );
  }
}

/// Tree relay digambar sebagai daftar berindentasi (tier → nama node).
class _TreeView extends StatelessWidget {
  const _TreeView({required this.tree, required this.linkStats});

  final RelayTopology tree;
  final Map<String, RelayLinkStat> linkStats;

  @override
  Widget build(BuildContext context) {
    final rows = <Widget>[];
    for (final node in tree.ordered) {
      rows.add(
        _NodeRow(
          node: node,
          depth: node.tier,
          stat: node.isHub ? null : linkStats[node.id],
        ),
      );
    }
    if (tree.unassigned.isNotEmpty) {
      rows.add(
        const Padding(
          padding: EdgeInsets.only(top: AppSpacing.s),
          child: Text(
            'Tidak terjangkau (fan-out habis):',
            style: TextStyle(fontSize: 11, color: AppColors.warn),
          ),
        ),
      );
      for (final id in tree.unassigned) {
        rows.add(
          Padding(
            padding: const EdgeInsets.only(left: AppSpacing.xl, top: 2),
            child: Text(
              id,
              style: const TextStyle(fontSize: 12, color: AppColors.warn),
            ),
          ),
        );
      }
    }
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(AppSpacing.l),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: rows,
        ),
      ),
    );
  }
}

class _NodeRow extends StatelessWidget {
  const _NodeRow({required this.node, required this.depth, this.stat});

  final TopologyNode node;
  final int depth;
  final RelayLinkStat? stat;

  @override
  Widget build(BuildContext context) {
    final roleColor = switch (node.role) {
      _ when node.isHub => AppColors.ok,
      _ when node.isSubRelay => AppColors.ok,
      _ => AppColors.textSecondary,
    };
    final stat = this.stat;
    return Padding(
      padding: EdgeInsets.only(left: depth * AppSpacing.l, top: 4),
      child: Row(
        children: [
          Container(
            width: 8,
            height: 8,
            decoration: BoxDecoration(color: roleColor, shape: BoxShape.circle),
          ),
          const SizedBox(width: AppSpacing.s),
          Expanded(
            child: Text(
              node.id,
              style: const TextStyle(fontSize: 12),
              overflow: TextOverflow.ellipsis,
            ),
          ),
          Text(
            node.role.wire,
            style: TextStyle(fontSize: 11, color: roleColor),
          ),
          const SizedBox(width: AppSpacing.s),
          Text(
            '${node.childIds.length} anak',
            style: const TextStyle(
              fontSize: 11,
              color: AppColors.textSecondary,
            ),
          ),
          const SizedBox(width: AppSpacing.s),
          SizedBox(
            width: 150,
            child: Text(
              stat == null
                  ? (node.isHub ? '—' : 'menunggu sampel')
                  : '${stat.bitrateKbps} kbps · loss ${stat.lossPct}%'
                        '${stat.rttMs == null ? '' : ' · ${stat.rttMs} ms'}',
              style: const TextStyle(
                fontSize: 11,
                color: AppColors.textSecondary,
              ),
              overflow: TextOverflow.ellipsis,
            ),
          ),
        ],
      ),
    );
  }
}

/// Tabel perangkat HP yang terhubung (ringkas — untuk korelasi topologi).
class _DeviceTable extends StatelessWidget {
  const _DeviceTable({required this.devices});

  final List<ConnectedDevice> devices;

  @override
  Widget build(BuildContext context) {
    if (devices.isEmpty) {
      return const Card(
        child: Padding(
          padding: EdgeInsets.all(AppSpacing.l),
          child: Text(
            'Belum ada perangkat terhubung.',
            style: TextStyle(fontSize: 12, color: AppColors.textSecondary),
          ),
        ),
      );
    }
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(AppSpacing.l),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text(
              'Perangkat',
              style: TextStyle(fontSize: 13, fontWeight: FontWeight.w600),
            ),
            const SizedBox(height: AppSpacing.s),
            for (final d in devices)
              Padding(
                padding: const EdgeInsets.only(top: 2),
                child: Text(
                  '${d.name} · ${d.role.name}'
                  '${d.online ? '' : ' (offline)'}'
                  '${d.rtcRttMs == null ? '' : ' · rtt ${d.rtcRttMs} ms'}'
                  '${d.bitrateKbps == null ? '' : ' · ${d.bitrateKbps} kbps'}'
                  '${d.packetLoss == null ? '' : ' · loss ${d.packetLoss}%'}',
                  style: const TextStyle(fontSize: 12),
                ),
              ),
          ],
        ),
      ),
    );
  }
}
