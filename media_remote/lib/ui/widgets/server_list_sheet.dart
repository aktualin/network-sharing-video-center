import 'package:flutter/material.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../features/signaling/connection_manager.dart';
import '../theme/app_theme.dart';
import '../widgets/connected_servers_list.dart';
import '../screens/discovery_screen.dart';

/// Bottom sheet daftar PC yang terhubung.
///
/// Isi daftar hidup di [ConnectedServersList] — widget yang sama dipakai tab
/// Daftar PC, jadi keduanya tidak bisa berbeda tingkah laku.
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

    return SafeArea(
      child: SingleChildScrollView(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(
            AppSpacing.lg,
            AppSpacing.sm,
            AppSpacing.lg,
            AppSpacing.lg,
          ),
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
                    style: Theme.of(context).textTheme.titleMedium
                        ?.copyWith(color: AppColors.text),
                  ),
                  FilledButton.icon(
                    icon: const Icon(LucideIcons.plus, size: 18),
                    label: const Text('Tambah PC'),
                    onPressed: () {
                      Navigator.of(context).pop();
                      Navigator.of(context).push(
                        MaterialPageRoute<void>(
                          builder: (_) => const DiscoveryScreen(),
                        ),
                      );
                    },
                  ),
                ],
              ),
              const SizedBox(height: AppSpacing.sm),
              const ConnectedServersList(),
            ],
          ),
        ),
      ),
    );
  }
}
