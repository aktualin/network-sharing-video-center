import 'package:flutter/material.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/protocol/protocol.dart';
import '../../features/signaling/connection_state.dart';
import '../../features/signaling/ping_probe.dart';
import '../../features/signaling/signaling_client.dart';
import '../theme/app_theme.dart';

/// Bar atas: nama server, status koneksi, ping, role, tombol putuskan.
class ConnectionBar extends ConsumerWidget {
  const ConnectionBar({super.key, this.onDisconnect});

  final VoidCallback? onDisconnect;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final connection = ref.watch(signalingClientProvider);
    final ping = ref.watch(serverPingProvider);

    final color = switch (connection.phase) {
      ConnectionPhase.connected => AppColors.success,
      ConnectionPhase.failed => AppColors.onAir,
      ConnectionPhase.kicked => AppColors.onAir,
      ConnectionPhase.reconnecting => AppColors.warning,
      _ => AppColors.textSecondary,
    };

    return Container(
      padding: const EdgeInsets.symmetric(
          horizontal: AppSpacing.lg, vertical: AppSpacing.sm),
      color: AppColors.surface,
      child: Row(
        children: [
          Container(
            width: 10,
            height: 10,
            decoration: BoxDecoration(color: color, shape: BoxShape.circle),
          ),
          const SizedBox(width: AppSpacing.sm),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  connection.serverName ?? 'NSVC Server',
                  style: const TextStyle(
                      color: AppColors.text, fontSize: 14, fontWeight: FontWeight.w600),
                  overflow: TextOverflow.ellipsis,
                ),
                Text(
                  connection.statusText,
                  style: const TextStyle(color: AppColors.textSecondary, fontSize: 11),
                ),
              ],
            ),
          ),
          if (ping != null)
            Container(
              padding: const EdgeInsets.symmetric(
                  horizontal: AppSpacing.sm, vertical: 2),
              decoration: BoxDecoration(
                color: AppColors.surfaceAlt,
                borderRadius: BorderRadius.circular(10),
              ),
              child: Text('$ping ms',
                  style: const TextStyle(color: AppColors.textSecondary, fontSize: 11)),
            ),
          if (connection.role != null) ...[
            const SizedBox(width: AppSpacing.sm),
            _RoleChip(role: connection.role!),
          ],
          const SizedBox(width: AppSpacing.sm),
          IconButton(
            tooltip: 'Putuskan',
            onPressed: onDisconnect,
            icon: const Icon(LucideIcons.link2Off, size: 18, color: AppColors.textSecondary),
          ),
        ],
      ),
    );
  }
}

class _RoleChip extends StatelessWidget {
  const _RoleChip({required this.role});
  final Role role;

  @override
  Widget build(BuildContext context) {
    final isOperator = role == Role.operator;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: AppSpacing.sm, vertical: 2),
      decoration: BoxDecoration(
        color: isOperator ? AppColors.accent : AppColors.surfaceAlt,
        borderRadius: BorderRadius.circular(10),
      ),
      child: Text(
        isOperator ? 'OPERATOR' : 'SOURCE',
        style: TextStyle(
          color: isOperator ? Colors.white : AppColors.textSecondary,
          fontSize: 10,
          fontWeight: FontWeight.w600,
        ),
      ),
    );
  }
}
