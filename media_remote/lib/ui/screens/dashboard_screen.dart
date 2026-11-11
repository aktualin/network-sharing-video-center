import 'package:flutter/material.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/protocol/protocol.dart';
import '../../features/settings/remote_settings.dart';
import '../../features/signaling/connection_manager.dart';
import '../../features/webrtc/capture_sizing.dart';
import '../../features/webrtc/rtc_sender.dart';
import '../../features/webrtc/talkback_receiver.dart';
import '../../features/stage/stage_status.dart';
import '../theme/app_theme.dart';
import '../theme/responsive.dart';
import '../widgets/local_preview.dart';
import '../widgets/server_list_sheet.dart';
import '../widgets/stage_banner.dart';

/// Isi tab **Bagikan** (dulu seluruh isi `DashboardScreen`).
///
/// - Idle: grid aksi share, pilihan resolusi/skala, status koneksi.
/// - Sharing: preview lokal besar, tombol stop, stats transport.
///
/// Kerangka layar (ConnectionBar, bottom navigation, PopScope, wakelock)
/// dipindah ke [MainNavScreen] supaya navigasi tetap terlihat saat berbagi.
class ShareScreen extends ConsumerWidget {
  const ShareScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final sender = ref.watch(rtcSenderProvider);
    final mgr = ref.watch(connectionManagerProvider);

    return sender.active
        ? _SharingView(sender: sender, pcCount: mgr.connectedCount)
        : _IdleView(pcCount: mgr.connectedCount);
  }
}

// ── Tampilan idle ───────────────────────────────────────────────────────────

class _IdleView extends ConsumerWidget {
  const _IdleView({required this.pcCount});

  final int pcCount;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final sender = ref.watch(rtcSenderProvider);
    final showRequest = ref.watch(showRequestProvider);

    return ListView(
      children: [
        const StageBanner(),
        _ShowRequestCard(state: showRequest),
        const SizedBox(height: AppSpacing.lg),

        // Status jumlah PC
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: AppSpacing.lg),
          child: InkWell(
            onTap: () => ServerListSheet.show(context),
            borderRadius: BorderRadius.circular(8),
            child: Row(
              children: [
                Text(
                  'Bagikan konten',
                  style: Theme.of(context).textTheme.titleMedium
                      ?.copyWith(color: AppColors.text),
                ),
                const Spacer(),
                Chip(
                  label: Text(
                    '$pcCount PC',
                    style: const TextStyle(fontSize: 12),
                  ),
                  avatar: const Icon(LucideIcons.cast, size: 14),
                ),
              ],
            ),
          ),
        ),
        const SizedBox(height: AppSpacing.sm),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: AppSpacing.lg),
          child: GridView.count(
            // Jumlah kolom ikut lebar layar: 1 (HP kecil) – 4 (tablet).
            crossAxisCount: Responsive.actionColumns(context.screenWidth),
            shrinkWrap: true,
            physics: const NeverScrollableScrollPhysics(),
            childAspectRatio: 1.7,
            mainAxisSpacing: AppSpacing.sm,
            crossAxisSpacing: AppSpacing.sm,
            children: [
              _ActionButton(
                icon: LucideIcons.screenShare,
                label: 'Share Screen',
                onTap: () => _toggleScreen(ref, sender),
              ),
              _ActionButton(
                icon: LucideIcons.video,
                label: 'Share Kamera',
                onTap: () => _toggleCamera(ref, sender),
              ),
            ],
          ),
        ),
        const SizedBox(height: AppSpacing.sm),

        // Pilihan resolusi
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: AppSpacing.lg),
          child: _ResolutionSelector(),
        ),
        const SizedBox(height: AppSpacing.sm),

        // Pilihan skala (zoom) output
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: AppSpacing.lg),
          child: _ScaleSelector(),
        ),
        const SizedBox(height: AppSpacing.xl),
      ],
    );
  }

  Future<void> _toggleCamera(WidgetRef ref, RtcSenderState sender) async {
    final n = ref.read(rtcSenderProvider.notifier);
    sender.active ? await n.stop() : await n.startCamera();
  }

  Future<void> _toggleScreen(WidgetRef ref, RtcSenderState sender) async {
    final n = ref.read(rtcSenderProvider.notifier);
    if (sender.active && sender.kind == StreamKind.screen) {
      await n.stop();
    } else {
      await n.startScreen();
    }
  }
}

// ── Tampilan sharing ────────────────────────────────────────────────────────

class _SharingView extends ConsumerWidget {
  const _SharingView({required this.sender, required this.pcCount});

  final RtcSenderState sender;
  final int pcCount;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final talkback = ref.watch(talkbackReceiverProvider);
    final anyTalkback = talkback.anyActive;

    return Padding(
      padding: const EdgeInsets.all(AppSpacing.lg),
      child: Column(
        children: [
          // Preview kamera/layar
          Expanded(child: LocalPreview()),
          const SizedBox(height: AppSpacing.sm),

          // Info transport
          if (sender.transportLabel != null)
            Text(
              'Transport: ${sender.transportLabel}  •  $pcCount PC',
              style: const TextStyle(
                color: AppColors.textSecondary,
                fontSize: 12,
              ),
            ),

          const SizedBox(height: AppSpacing.sm),

          // Error
          if (sender.error != null)
            Text(
              sender.error!,
              style: const TextStyle(color: AppColors.onAir, fontSize: 12),
            ),

          const SizedBox(height: AppSpacing.sm),

          // Talkback indicator
          if (anyTalkback)
            Row(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                Icon(LucideIcons.volume2, color: AppColors.success, size: 16),
                const SizedBox(width: AppSpacing.xs),
                const Text(
                  'Talkback aktif dari server',
                  style: TextStyle(color: AppColors.success, fontSize: 12),
                ),
              ],
            ),

          if (anyTalkback) const SizedBox(height: AppSpacing.sm),

          // Kontrol
          Row(
            children: [
              if (sender.isCamera) ...[
                Expanded(
                  child: OutlinedButton.icon(
                    icon: const Icon(LucideIcons.rotateCcw),
                    label: const Text('Ganti Kamera'),
                    onPressed: () =>
                        ref.read(rtcSenderProvider.notifier).switchCamera(),
                  ),
                ),
                const SizedBox(width: AppSpacing.sm),
              ],
              Expanded(
                child: FilledButton.icon(
                  style: FilledButton.styleFrom(
                    backgroundColor: AppColors.onAir,
                  ),
                  icon: const Icon(LucideIcons.circleStop),
                  label: const Text('Stop'),
                  onPressed: () => ref.read(rtcSenderProvider.notifier).stop(),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

// ── Shared widgets ──────────────────────────────────────────────────────────

class _ShowRequestCard extends ConsumerWidget {
  const _ShowRequestCard({required this.state});
  final ShowRequestState state;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final (IconData icon, String label, Color color) = switch (state.status) {
      ShowRequestStatus.pending => (
        LucideIcons.hourglass,
        'Menunggu persetujuan operator',
        AppColors.warning,
      ),
      ShowRequestStatus.approved => (
        LucideIcons.circleCheck,
        'Disetujui — masuk ke Preview',
        AppColors.success,
      ),
      ShowRequestStatus.rejected => (
        LucideIcons.circleX,
        'Ditolak${state.reason != null ? ': ${state.reason}' : ''}',
        AppColors.onAir,
      ),
      ShowRequestStatus.none => (
        LucideIcons.tv,
        'Belum requesting',
        AppColors.textSecondary,
      ),
    };

    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: AppSpacing.lg),
      child: Card(
        child: Padding(
          padding: const EdgeInsets.all(AppSpacing.lg),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                children: [
                  Icon(icon, color: color, size: 20),
                  const SizedBox(width: AppSpacing.sm),
                  Expanded(
                    child: Text(
                      label,
                      style: TextStyle(
                        color: color,
                        fontWeight: FontWeight.w600,
                        fontSize: 13,
                      ),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: AppSpacing.md),
              FilledButton.icon(
                icon: const Icon(LucideIcons.hand),
                label: Text(state.isPending ? 'Minta lagi' : 'Minta Tampil'),
                onPressed: state.isPending
                    ? null
                    : () {
                        final streamId = ref.read(rtcSenderProvider).streamId;
                        ref
                            .read(showRequestProvider.notifier)
                            .send(streamId: streamId);
                      },
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _ActionButton extends StatelessWidget {
  const _ActionButton({
    required this.icon,
    required this.label,
    required this.onTap,
  });

  final IconData icon;
  final String label;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return Card(
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(8),
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Icon(icon, color: AppColors.accent, size: 30),
            const SizedBox(height: AppSpacing.sm),
            Text(
              label,
              style: const TextStyle(color: AppColors.text, fontSize: 13),
              textAlign: TextAlign.center,
            ),
          ],
        ),
      ),
    );
  }
}

// ── Selector resolusi ────────────────────────────────────────────────────────

class _ResolutionSelector extends ConsumerWidget {
  const _ResolutionSelector();

  static const _labels = {
    ResolutionPreset.auto: 'Auto',
    ResolutionPreset.p480: '480p',
    ResolutionPreset.p720: '720p',
    ResolutionPreset.p1080: '1080p',
  };

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final preset = ref.watch(
      settingsControllerProvider.select((s) => s.resolutionPreset),
    );

    return Wrap(
      spacing: AppSpacing.sm,
      runSpacing: AppSpacing.xs,
      crossAxisAlignment: WrapCrossAlignment.center,
      children: [
        const Text(
          'Resolusi:',
          style: TextStyle(color: AppColors.textSecondary, fontSize: 12),
        ),
        for (final entry in _labels.entries)
          ChoiceChip(
            label: Text(entry.value, style: const TextStyle(fontSize: 12)),
            selected: preset == entry.key,
            onSelected: (v) {
              if (!v) return;
              // setResolution: constraint lokal + resolution_request ke server.
              ref
                  .read(settingsControllerProvider.notifier)
                  .setResolutionPreset(entry.key);
            },
          ),
      ],
    );
  }
}

// ── Selector skala output ───────────────────────────────────────────────────

class _ScaleSelector extends ConsumerWidget {
  const _ScaleSelector();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final scale = ref.watch(
      settingsControllerProvider.select((s) => s.captureScale),
    );

    return Wrap(
      spacing: AppSpacing.sm,
      runSpacing: AppSpacing.xs,
      crossAxisAlignment: WrapCrossAlignment.center,
      children: [
        const Text(
          'Skala:',
          style: TextStyle(color: AppColors.textSecondary, fontSize: 12),
        ),
        for (final s in CaptureScale.values)
          ChoiceChip(
            label: Text(s.label, style: const TextStyle(fontSize: 12)),
            selected: scale == s,
            onSelected: (v) {
              if (!v) return;
              // setCaptureScale: turunkan ukuran di encoder semua PC tujuan.
              ref.read(settingsControllerProvider.notifier).setCaptureScale(s);
            },
          ),
      ],
    );
  }
}
