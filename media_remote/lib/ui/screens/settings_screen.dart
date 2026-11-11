import 'package:flutter/material.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/protocol/protocol.dart';
import '../../features/signaling/connection_manager.dart';
import '../../features/settings/remote_settings.dart';
import '../../features/webrtc/capture_sizing.dart';
import '../theme/app_theme.dart';
import '../theme/responsive.dart';

/// Tab **Pengaturan**: kualitas kiriman, audio, dan tindakan koneksi.
///
/// Pilihan di sini berlaku untuk pengiriman berikutnya (dan langsung
/// diterapkan ke stream yang sedang berjalan bila memungkinkan), serta
/// **disimpan** — pilihan tetap berlaku setelah aplikasi ditutup.
class SettingsScreen extends ConsumerWidget {
  const SettingsScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final settings = ref.watch(settingsControllerProvider);
    final mgr = ref.watch(connectionManagerProvider);
    final controller = ref.read(settingsControllerProvider.notifier);

    return Scaffold(
      appBar: AppBar(title: const Text('Pengaturan')),
      body: ResponsiveBody(
        maxWidth: 640,
        child: ListView(
          children: [
            const _SectionTitle('Kualitas kiriman'),
            const SizedBox(height: AppSpacing.sm),
            const Text(
              'Resolusi',
              style: TextStyle(fontWeight: FontWeight.w600, fontSize: 13),
            ),
            const SizedBox(height: AppSpacing.xs),
            Wrap(
              spacing: AppSpacing.sm,
              children: [
                for (final preset in ResolutionPreset.values)
                  ChoiceChip(
                    label: Text(_presetLabel(preset)),
                    selected: settings.resolutionPreset == preset,
                    onSelected: (_) => controller.setResolutionPreset(preset),
                  ),
              ],
            ),
            const SizedBox(height: AppSpacing.md),
            const Text(
              'Skala output',
              style: TextStyle(fontWeight: FontWeight.w600, fontSize: 13),
            ),
            const SizedBox(height: AppSpacing.xs),
            Wrap(
              spacing: AppSpacing.sm,
              children: [
                for (final scale in CaptureScale.values)
                  ChoiceChip(
                    label: Text(scale.label),
                    selected: settings.captureScale == scale,
                    onSelected: (_) => controller.setCaptureScale(scale),
                  ),
              ],
            ),
            const SizedBox(height: AppSpacing.xs),
            const Text(
              'Resolusi Auto menyesuaikan jumlah PC tujuan: makin banyak PC, '
              'makin kecil ukuran kiriman supaya semua PC lancar.',
              style: TextStyle(color: AppColors.textSecondary, fontSize: 12),
            ),
            const Divider(height: AppSpacing.xl),
            const _SectionTitle('Audio'),
            SwitchListTile(
              contentPadding: EdgeInsets.zero,
              title: const Text('Mikrofon saat berbagi'),
              subtitle: const Text(
                'Sertakan audio mikrofon pada share layar/kamera.',
                style: TextStyle(fontSize: 12),
              ),
              value: settings.micEnabled,
              onChanged: (v) => controller.setMicEnabled(v),
            ),
            const Text(
              'Talkback (suara dari PC ke HP) diatur dari sisi server dan tetap '
              'aktif selama server mengirimkannya.',
              style: TextStyle(color: AppColors.textSecondary, fontSize: 12),
            ),
            const Divider(height: AppSpacing.xl),
            const _SectionTitle('Koneksi'),
            const SizedBox(height: AppSpacing.sm),
            ListTile(
              contentPadding: EdgeInsets.zero,
              leading: const Icon(LucideIcons.cast),
              title: const Text('PC terhubung'),
              trailing: Text('${mgr.connectedCount}'),
            ),
            const SizedBox(height: AppSpacing.sm),
            OutlinedButton.icon(
              style: OutlinedButton.styleFrom(foregroundColor: AppColors.onAir),
              icon: const Icon(LucideIcons.link2Off),
              label: const Text('Putuskan semua PC'),
              onPressed: mgr.connectedCount == 0
                  ? null
                  : () => ref
                        .read(connectionManagerProvider.notifier)
                        .disconnectAll(),
            ),
            const Divider(height: AppSpacing.xl),
            const _SectionTitle('Tentang'),
            const SizedBox(height: AppSpacing.sm),
            const ListTile(
              contentPadding: EdgeInsets.zero,
              leading: Icon(LucideIcons.info),
              title: Text('NSVC Remote Server'),
              subtitle: Text('Versi 1.0.0'),
            ),
            const Text(
              'Aplikasi ini hanya mengirim konten ke PC server di jaringan lokal. '
              'Tidak ada data yang dikirim ke internet.',
              style: TextStyle(color: AppColors.textSecondary, fontSize: 12),
            ),
            const SizedBox(height: AppSpacing.xl),
          ],
        ),
      ),
    );
  }

  static String _presetLabel(ResolutionPreset preset) => switch (preset) {
    ResolutionPreset.auto => 'Auto',
    ResolutionPreset.p480 => '480p',
    ResolutionPreset.p720 => '720p',
    ResolutionPreset.p1080 => '1080p',
  };
}

class _SectionTitle extends StatelessWidget {
  const _SectionTitle(this.text);

  final String text;

  @override
  Widget build(BuildContext context) {
    return Text(
      text,
      style: Theme.of(context).textTheme.titleSmall
          ?.copyWith(color: AppColors.textSecondary),
    );
  }
}
