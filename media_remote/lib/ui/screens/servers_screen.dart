import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/protocol/protocol.dart';
import '../../features/signaling/connection_manager.dart';
import '../../features/signaling/connection_state.dart';
import '../../features/webrtc/peer_session_manager.dart';
import '../theme/app_theme.dart';
import 'discovery_screen.dart';

/// Tab **Daftar PC**: semua PC yang sedang tersambung beserta status,
/// transport, role, dan tombol putus per PC.
///
/// Padanan penuh dari [ServerListSheet], tetapi sebagai tab agar tidak
/// tersembunyi di balik bottom sheet.
class ServersScreen extends ConsumerWidget {
  const ServersScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final mgr = ref.watch(connectionManagerProvider);
    final peerState = ref.watch(peerSessionManagerProvider);
    final entries = mgr.connections.entries.toList();

    return ListView(
      padding: const EdgeInsets.all(AppSpacing.lg),
      children: [
        Row(
          children: [
            Text(
              'PC Terhubung (${mgr.connectedCount})',
              style: Theme.of(context).textTheme.titleMedium
                  ?.copyWith(color: AppColors.text),
            ),
            const Spacer(),
            FilledButton.icon(
              icon: const Icon(Icons.add, size: 18),
              label: const Text('Tambah'),
              onPressed: () => Navigator.of(context).push(
                MaterialPageRoute<void>(
                  builder: (_) => const DiscoveryScreen(),
                ),
              ),
            ),
          ],
        ),
        const SizedBox(height: AppSpacing.sm),
        if (entries.isEmpty)
          Card(
            child: Padding(
              padding: const EdgeInsets.all(AppSpacing.lg),
              child: Column(
                children: [
                  const Icon(
                    Icons.cast_connected,
                    size: 36,
                    color: AppColors.textSecondary,
                  ),
                  const SizedBox(height: AppSpacing.sm),
                  const Text(
                    'Belum ada PC terhubung',
                    style: TextStyle(color: AppColors.textSecondary),
                  ),
                  const SizedBox(height: AppSpacing.xs),
                  const Text(
                    'Tambahkan PC server lewat tombol Tambah, atau pindai QR.',
                    textAlign: TextAlign.center,
                    style: TextStyle(
                      color: AppColors.textSecondary,
                      fontSize: 12,
                    ),
                  ),
                ],
              ),
            ),
          )
        else
          for (final entry in entries)
            _ServerTile(
              serverId: entry.key,
              status: entry.value,
              transportLabel: peerState.transportLabels[entry.key],
              onDisconnect: () => ref
                  .read(connectionManagerProvider.notifier)
                  .disconnect(entry.key),
            ),
        const SizedBox(height: AppSpacing.lg),
        const Text(
          'Satu HP bisa mengirim ke beberapa PC sekaligus. Berkas yang dikirim '
          'akan disimpan di setiap PC dan diputar di masing-masing PC.',
          style: TextStyle(color: AppColors.textSecondary, fontSize: 12),
        ),
      ],
    );
  }
}

class _ServerTile extends StatelessWidget {
  const _ServerTile({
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
  Widget build(BuildContext context) {
    final color = switch (status.phase) {
      ConnectionPhase.connected => AppColors.success,
      ConnectionPhase.reconnecting => AppColors.warning,
      ConnectionPhase.failed || ConnectionPhase.kicked => AppColors.onAir,
      _ => AppColors.textSecondary,
    };
    final name = status.serverName ?? status.host ?? serverId;
    final isOperator = status.role == Role.operator;

    return Padding(
      padding: const EdgeInsets.only(bottom: AppSpacing.sm),
      child: Card(
        child: ListTile(
          leading: Container(
            width: 10,
            height: 10,
            decoration: BoxDecoration(color: color, shape: BoxShape.circle),
          ),
          title: Text(name, style: const TextStyle(fontSize: 14)),
          subtitle: Text(
            [
              status.statusText,
              ?transportLabel,
              if (status.pingMs != null) '${status.pingMs} ms',
            ].join(' · '),
            style: const TextStyle(fontSize: 11),
          ),
          trailing: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              if (isOperator)
                Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: AppSpacing.sm,
                    vertical: 2,
                  ),
                  decoration: BoxDecoration(
                    color: AppColors.accent,
                    borderRadius: BorderRadius.circular(10),
                  ),
                  child: const Text(
                    'OPERATOR',
                    style: TextStyle(
                      color: Colors.white,
                      fontSize: 10,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ),
              IconButton(
                tooltip: 'Putuskan',
                onPressed: onDisconnect,
                icon: const Icon(
                  Icons.link_off,
                  size: 18,
                  color: AppColors.textSecondary,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
