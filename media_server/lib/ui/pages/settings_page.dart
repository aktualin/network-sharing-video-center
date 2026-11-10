import 'package:fluent_ui/fluent_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/config/app_config.dart';
import '../../core/config/config_store.dart';
import '../theme/app_theme.dart';
import '../widgets/widgets.dart';

class SettingsPage extends ConsumerWidget {
  const SettingsPage({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final cfg = ref.watch(configValueProvider);
    final ctl = ref.read(configProvider.notifier);

    return ScaffoldPage.scrollable(
      header: const PageHeader(title: Text('Pengaturan')),
      padding: const EdgeInsets.all(AppSpacing.xl),
      children: [
        const SectionHeader('Tampilan'),
        HoverCard(
          padding: const EdgeInsets.all(AppSpacing.l),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Text('Warna aksen'),
              const SizedBox(height: AppSpacing.s),
              Wrap(
                spacing: AppSpacing.s,
                children: [
                  for (final c in accentSwatches)
                    GestureDetector(
                      onTap: () => ctl.mutate((x) => x.copyWith(accentColor: c)),
                      child: Container(
                        width: 28,
                        height: 28,
                        decoration: BoxDecoration(
                          color: Color(c),
                          borderRadius: BorderRadius.circular(6),
                          border: Border.all(
                            color: cfg.accentColor == c ? Colors.white : Colors.transparent,
                            width: 2,
                          ),
                        ),
                      ),
                    ),
                ],
              ),
            ],
          ),
        ),
        const SizedBox(height: AppSpacing.xl),
        const SectionHeader('Server'),
        HoverCard(
          padding: const EdgeInsets.all(AppSpacing.l),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              InfoLabel(
                label: 'Nama server (ditampilkan di HP)',
                child: TextBox(
                  controller: TextEditingController(text: cfg.serverName),
                  onSubmitted: (v) => ctl.mutate((x) => x.copyWith(serverName: v.trim())),
                ),
              ),
              const SizedBox(height: AppSpacing.m),
              InfoLabel(
                label: 'Port (server akan dimulai ulang)',
                child: TextBox(
                  controller: TextEditingController(text: '${cfg.port}'),
                  placeholder: '$kDefaultPort',
                  onSubmitted: (v) {
                    final p = int.tryParse(v.trim());
                    // 1024–65535: di bawah 1024 butuh hak admin di banyak OS.
                    if (p == null || p < 1024 || p > 65535) return;
                    ctl.mutate((x) => x.copyWith(port: p));
                  },
                ),
              ),
              const SizedBox(height: AppSpacing.xs),
              Text(
                'Default $kDefaultPort. Hindari port umum (8080, 8000, 3000) agar '
                'tidak bentrok dengan aplikasi lain. Bila port terpakai, server '
                'otomatis memakai port bebas berikutnya dan HP tetap menemukannya '
                'lewat mDNS atau QR.',
                style: const TextStyle(color: AppColors.textSecondary, fontSize: 11),
              ),
            ],
          ),
        ),
        const SizedBox(height: AppSpacing.xl),
        const SectionHeader('Stage'),
        HoverCard(
          padding: const EdgeInsets.all(AppSpacing.l),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              ToggleSwitch(
                checked: cfg.autoApproveShowRequest,
                onChanged: (v) => ctl.mutate((x) => x.copyWith(autoApproveShowRequest: v)),
                content: const Text('Setujui otomatis permintaan tampil (isi slot kosong Program)'),
              ),
              const SizedBox(height: AppSpacing.s),
              ToggleSwitch(
                checked: cfg.autoFill,
                onChanged: (v) => ctl.mutate((x) => x.copyWith(autoFill: v)),
                content: const Text('Isi slot kosong otomatis saat HP mulai share'),
              ),
              const SizedBox(height: AppSpacing.s),
              ToggleSwitch(
                checked: cfg.labelsOnOutput,
                onChanged: (v) => ctl.mutate((x) => x.copyWith(labelsOnOutput: v)),
                content: const Text('Tampilkan label nama HP di output TV'),
              ),
              const SizedBox(height: AppSpacing.m),
              InfoLabel(
                label: 'Kosongkan slot setelah sinyal hilang (detik): ${cfg.lostGraceSec}',
                child: Slider(
                  min: 0,
                  max: 60,
                  value: cfg.lostGraceSec.toDouble(),
                  onChanged: (v) => ctl.mutate((x) => x.copyWith(lostGraceSec: v.round())),
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }
}
