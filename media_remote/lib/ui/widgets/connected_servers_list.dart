import 'package:flutter/material.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/protocol/protocol.dart';
import '../../features/signaling/connection_manager.dart';
import '../../features/signaling/connection_state.dart';
import '../../features/webrtc/peer_session_manager.dart';
import '../theme/app_theme.dart';
import 'rename_server_dialog.dart';

/// Daftar PC terhubung yang dipakai **bersama** oleh tab Daftar PC
/// ([ServersScreen-style halaman]) dan bottom sheet daftar PC.
///
/// Satu tile per server: status, transport, ping, badge operator, kontrol
/// jendela (minimize/restore), dan tombol putus. Logika dedupe: seluruh
/// tampilan daftar hidup di sini — halaman dan sheet hanya menyediakan
/// kerangka (judul, tombol tambah, teks penjelasan).
class ConnectedServersList extends ConsumerWidget {
  const ConnectedServersList({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final mgr = ref.watch(connectionManagerProvider);
    final peerState = ref.watch(peerSessionManagerProvider);
    final entries = mgr.connections.entries.toList();

    if (entries.isEmpty) {
      return Card(
        child: Padding(
          padding: const EdgeInsets.all(AppSpacing.lg),
          child: Column(
            children: [
              const Icon(
                LucideIcons.cast,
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
                style: TextStyle(color: AppColors.textSecondary, fontSize: 12),
              ),
            ],
          ),
        ),
      );
    }

    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        for (final entry in entries)
          _ServerTile(
            serverId: entry.key,
            status: entry.value,
            transportLabel: peerState.transportLabels[entry.key],
          ),
      ],
    );
  }
}

class _ServerTile extends ConsumerWidget {
  const _ServerTile({
    required this.serverId,
    required this.status,
    required this.transportLabel,
  });

  final String serverId;
  final SignalingStatus status;
  final String? transportLabel;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final color = switch (status.phase) {
      ConnectionPhase.connected => AppColors.success,
      ConnectionPhase.reconnecting => AppColors.warning,
      ConnectionPhase.failed || ConnectionPhase.kicked => AppColors.onAir,
      _ => AppColors.textSecondary,
    };
    final name = status.serverName ?? status.host ?? serverId;
    final isOperator = status.role == Role.operator;
    final connected = status.phase == ConnectionPhase.connected;
    final mgr = ref.read(connectionManagerProvider.notifier);
    final sep = serverId.lastIndexOf(':');
    final host = status.host ?? serverId.substring(0, sep < 0 ? 0 : sep);
    final port = status.port ?? int.tryParse(serverId.substring(sep + 1)) ?? 0;

    final actions = Row(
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
          tooltip: 'Minimize jendela server',
          onPressed: () => mgr.sendTo(
            serverId,
            SignalMessage.windowCommand(command: WindowCommand.minimize),
          ),
          icon: const Icon(LucideIcons.minimize, size: 18),
        ),
        IconButton(
          tooltip: 'Restore jendela server',
          onPressed: () => mgr.sendTo(
            serverId,
            SignalMessage.windowCommand(command: WindowCommand.restore),
          ),
          icon: const Icon(LucideIcons.maximize, size: 18),
        ),
        IconButton(
          tooltip: 'Putuskan',
          onPressed: () => mgr.disconnect(serverId),
          icon: const Icon(
            LucideIcons.link2Off,
            size: 18,
            color: AppColors.textSecondary,
          ),
        ),
      ],
    );

    return Padding(
      padding: const EdgeInsets.only(bottom: AppSpacing.sm),
      child: Card(
        // Di layar HP sempit, tombol aksi di samping menyisakan hanya
        // beberapa piksel untuk nama server — pindahkan ke baris bawah.
        child: LayoutBuilder(
          builder: (context, c) {
            final stacked = c.maxWidth < 520;
            final tile = _tile(
              context,
              ref,
              color: color,
              name: name,
              connected: connected,
              host: host,
              port: port,
              trailing: stacked ? null : actions,
            );
            if (!stacked) return tile;
            return Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                tile,
                Align(alignment: Alignment.centerRight, child: actions),
              ],
            );
          },
        ),
      ),
    );
  }

  Widget _tile(
    BuildContext context,
    WidgetRef ref, {
    required Color color,
    required String name,
    required bool connected,
    required String host,
    required int port,
    Widget? trailing,
  }) {
    return ListTile(
      leading: Container(
        width: 10,
        height: 10,
        decoration: BoxDecoration(color: color, shape: BoxShape.circle),
      ),
      title: InkWell(
        key: Key('rename-server-$serverId'),
        onTap: connected
            ? () => renameServerWithDialog(
                context,
                ref,
                serverId: serverId,
                host: host,
                port: port,
                currentName: status.serverName,
              )
            : null,
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Flexible(
              child: Text(
                name,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(fontSize: 14),
              ),
            ),
            if (connected) ...[
              const SizedBox(width: AppSpacing.xs),
              const Icon(
                LucideIcons.pencil,
                size: 14,
                color: AppColors.textSecondary,
                semanticLabel: 'Ganti nama server',
              ),
            ],
          ],
        ),
      ),
      subtitle: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          // Alamat tetap terlihat di bawah nama alias.
          Text(
            serverId,
            style: const TextStyle(
              fontSize: 11,
              color: AppColors.textSecondary,
            ),
          ),
          Text(
            [
              status.statusText,
              ?transportLabel,
              if (status.pingMs != null) '${status.pingMs} ms',
            ].join(' · '),
            style: const TextStyle(fontSize: 11),
          ),
        ],
      ),
      trailing: trailing,
    );
  }
}
