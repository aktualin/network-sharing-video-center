import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/protocol/protocol.dart';
import '../../features/signaling/connection_manager.dart';
import '../../features/signaling/connection_state.dart';
import '../../features/webrtc/peer_session_manager.dart';
import '../theme/app_theme.dart';
import '../screens/discovery_screen.dart';

/// Bottom sheet daftar PC yang terhubung.
///
/// Tampilkan status per server, transport label, dan tombol putus.
/// Tombol "+" membuka DiscoveryScreen untuk menambah PC baru.
class ServerListSheet extends ConsumerWidget {
  const ServerListSheet({super.key});

  static Future<void> show(BuildContext context) {
    return showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      backgroundColor: AppColors.surface,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(16)),
      ),
      builder: (_) => const ServerListSheet(),
    );
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final mgr = ref.watch(connectionManagerProvider);
    final peerState = ref.watch(peerSessionManagerProvider);

    return SafeArea(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(
            AppSpacing.lg, AppSpacing.sm, AppSpacing.lg, AppSpacing.lg),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            // Handle
            Center(
              child: Container(
                width: 40,
                height: 4,
                decoration: BoxDecoration(
                  color: AppColors.textSecondary,
                  borderRadius: BorderRadius.circular(2),
                ),
              ),
            ),
            const SizedBox(height: AppSpacing.lg),
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                Text(
                  'PC Terhubung (${mgr.connectedCount})',
                  style: Theme.of(context)
                      .textTheme
                      .titleMedium
                      ?.copyWith(color: AppColors.text),
                ),
                FilledButton.icon(
                  icon: const Icon(Icons.add, size: 18),
                  label: const Text('Tambah PC'),
                  onPressed: () {
                    Navigator.of(context).pop();
                    Navigator.of(context).push(
                      MaterialPageRoute<void>(
                          builder: (_) => const DiscoveryScreen()),
                    );
                  },
                ),
              ],
            ),
            const SizedBox(height: AppSpacing.sm),
            if (mgr.connections.isEmpty)
              const Padding(
                padding: EdgeInsets.symmetric(vertical: AppSpacing.xl),
                child: Center(
                  child: Text(
                    'Belum ada PC terhubung',
                    style: TextStyle(color: AppColors.textSecondary),
                  ),
                ),
              )
            else
              ...mgr.connections.entries.map((entry) {
                final serverId = entry.key;
                final status = entry.value;
                final transport = peerState.transportLabels[serverId];
                return _ServerRow(
                  serverId: serverId,
                  status: status,
                  transportLabel: transport,
                  onDisconnect: () => ref
                      .read(connectionManagerProvider.notifier)
                      .disconnect(serverId),
                );
              }),
          ],
        ),
      ),
    );
  }
}

class _ServerRow extends ConsumerWidget {
  const _ServerRow({
    required this.serverId,
    required this.status,
    required this.transportLabel,
    required this.onDisconnect,
  });

  final String serverId;
  final SignalingStatus status;
  final String? transportLabel;
  final VoidCallback onDisconnect;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final phaseColor = switch (status.phase) {
      ConnectionPhase.connected => AppColors.success,
      ConnectionPhase.reconnecting => AppColors.warning,
      ConnectionPhase.failed || ConnectionPhase.kicked => AppColors.onAir,
      _ => AppColors.textSecondary,
    };
    final phaseLabel = switch (status.phase) {
      ConnectionPhase.connected => 'Terhubung',
      ConnectionPhase.connecting => 'Menyambung...',
      ConnectionPhase.reconnecting => 'Menyambung ulang...',
      ConnectionPhase.failed => 'Gagal',
      ConnectionPhase.kicked => 'Dikeluarkan',
      _ => 'Tidak terhubung',
    };
    final isOperator = status.role == Role.operator;

    return Padding(
      padding: const EdgeInsets.only(bottom: AppSpacing.sm),
      child: Card(
        child: ListTile(
          leading: Container(
            width: 10,
            height: 10,
            decoration: BoxDecoration(color: phaseColor, shape: BoxShape.circle),
          ),
          title: Text(
            status.serverName ?? serverId,
            style: const TextStyle(color: AppColors.text),
          ),
          subtitle: Text(
            '$serverId  •  $phaseLabel'
            '${isOperator ? '  •  operator' : ''}'
            '${transportLabel != null ? '\n$transportLabel' : ''}',
            style:
                const TextStyle(color: AppColors.textSecondary, fontSize: 12),
          ),
          trailing: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              IconButton(
                icon: const Icon(Icons.minimize, size: 20),
                tooltip: 'Minimize jendela server',
                onPressed: () => ref
                    .read(connectionManagerProvider.notifier)
                    .sendTo(
                        serverId,
                        SignalMessage.windowCommand(
                            command: WindowCommand.minimize)),
              ),
              IconButton(
                icon: const Icon(Icons.open_in_full, size: 20),
                tooltip: 'Restore jendela server',
                onPressed: () => ref
                    .read(connectionManagerProvider.notifier)
                    .sendTo(
                        serverId,
                        SignalMessage.windowCommand(
                            command: WindowCommand.restore)),
              ),
              IconButton(
                icon: const Icon(Icons.link_off, color: AppColors.onAir),
                tooltip: 'Putuskan',
                onPressed: onDisconnect,
              ),
            ],
          ),
          isThreeLine: transportLabel != null,
        ),
      ),
    );
  }
}
