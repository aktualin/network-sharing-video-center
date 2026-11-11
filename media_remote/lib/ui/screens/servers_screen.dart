import 'package:flutter/material.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../features/signaling/connection_manager.dart';
import '../theme/app_theme.dart';
import '../theme/responsive.dart';
import '../widgets/connected_servers_list.dart';
import 'discovery_screen.dart';

/// Tab **Daftar PC**: semua PC yang sedang tersambung beserta status,
/// transport, role, dan tombol putus per PC.
///
/// Isi daftar hidup di [ConnectedServersList] — widget yang sama dipakai
/// bottom sheet daftar PC, jadi keduanya tidak bisa berbeda tingkah laku.
class ServersScreen extends ConsumerWidget {
  const ServersScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final mgr = ref.watch(connectionManagerProvider);

    return Responsive.constrain(
      ListView(
        padding: Responsive.pagePadding(context),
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
                icon: const Icon(LucideIcons.plus, size: 18),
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
          const ConnectedServersList(),
          const SizedBox(height: AppSpacing.lg),
          const Text(
            'Satu HP bisa mengirim ke beberapa PC sekaligus. Berkas yang dikirim '
            'akan disimpan di setiap PC dan diputar di masing-masing PC.',
            style: TextStyle(color: AppColors.textSecondary, fontSize: 12),
          ),
        ],
      ),
    );
  }
}
