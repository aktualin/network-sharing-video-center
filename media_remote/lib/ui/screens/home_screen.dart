import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/protocol/protocol.dart';
import '../../features/signaling/signaling_client.dart';
import '../../features/webrtc/rtc_sender.dart';
import '../../features/stage/stage_status.dart';
import '../theme/app_theme.dart';
import '../widgets/connection_bar.dart';
import '../widgets/local_preview.dart';
import '../widgets/stage_banner.dart';
import 'studio_screen.dart';
import 'upload_screen.dart';
import 'youtube_screen.dart';

/// Halaman utama remote: status stage + tombol berbagi konten.
class HomeScreen extends ConsumerWidget {
  const HomeScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final connection = ref.watch(signalingClientProvider);
    final showRequest = ref.watch(showRequestProvider);
    final sender = ref.watch(rtcSenderProvider);

    return Scaffold(
      body: Column(
        children: [
          ConnectionBar(
            onDisconnect: () => ref.read(signalingClientProvider.notifier).disconnect(),
          ),
          Expanded(
            child: ListView(
              children: [
                const StageBanner(),
                _ShowRequestCard(state: showRequest),
                const SizedBox(height: AppSpacing.lg),
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: AppSpacing.lg),
                  child: Text(
                    'Bagikan konten',
                    style: Theme.of(context)
                        .textTheme
                        .titleMedium
                        ?.copyWith(color: AppColors.text),
                  ),
                ),
                const SizedBox(height: AppSpacing.sm),
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: AppSpacing.lg),
                  child: GridView.count(
                    crossAxisCount: 2,
                    shrinkWrap: true,
                    physics: const NeverScrollableScrollPhysics(),
                    childAspectRatio: 1.7,
                    mainAxisSpacing: AppSpacing.sm,
                    crossAxisSpacing: AppSpacing.sm,
                    children: [
                      _ActionButton(
                        icon: Icons.screen_share_outlined,
                        label: 'Share Screen',
                        onTap: () => _toggleScreen(ref, sender),
                      ),
                      _ActionButton(
                        icon: Icons.videocam_outlined,
                        label: 'Share Kamera',
                        onTap: () => _toggleCamera(ref, sender),
                      ),
                      _ActionButton(
                        icon: Icons.mic_outlined,
                        label: 'Mikrofon',
                        onTap: () => _toggleMic(ref, sender),
                      ),
                      _ActionButton(
                        icon: Icons.file_upload_outlined,
                        label: 'Kirim File',
                        onTap: () => Navigator.of(context).push(
                          MaterialPageRoute<void>(builder: (_) => const UploadScreen()),
                        ),
                      ),
                      _ActionButton(
                        icon: Icons.youtube_searched_for,
                        label: 'YouTube',
                        onTap: () => Navigator.of(context).push(
                          MaterialPageRoute<void>(builder: (_) => const YoutubeScreen()),
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: AppSpacing.md),
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: AppSpacing.lg),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      const LocalPreview(),
                      if (sender.active && sender.transportLabel != null)
                        Padding(
                          padding: const EdgeInsets.only(top: AppSpacing.xs),
                          child: Text(
                            'Transport: ${sender.transportLabel}',
                            style: const TextStyle(
                                color: AppColors.textSecondary, fontSize: 12),
                          ),
                        ),
                      if (sender.active) ...[
                        const SizedBox(height: AppSpacing.sm),
                        Row(
                          children: [
                            Expanded(
                              child: OutlinedButton.icon(
                                icon: const Icon(Icons.flip_camera_android),
                                label: const Text('Ganti Kamera'),
                                onPressed: () =>
                                    ref.read(rtcSenderProvider.notifier).switchCamera(),
                              ),
                            ),
                            const SizedBox(width: AppSpacing.sm),
                            Expanded(
                              child: OutlinedButton.icon(
                                icon: const Icon(Icons.stop_circle_outlined),
                                label: const Text('Stop Kirim'),
                                onPressed: () =>
                                    ref.read(rtcSenderProvider.notifier).stop(),
                              ),
                            ),
                          ],
                        ),
                      ],
                      if (sender.error != null)
                        Padding(
                          padding: const EdgeInsets.only(top: AppSpacing.sm),
                          child: Text(sender.error!,
                              style: const TextStyle(color: AppColors.onAir, fontSize: 12)),
                        ),
                    ],
                  ),
                ),
                if (connection.isOperator) ...[
                  const SizedBox(height: AppSpacing.lg),
                  Padding(
                    padding: const EdgeInsets.symmetric(horizontal: AppSpacing.lg),
                    child: OutlinedButton.icon(
                      icon: const Icon(Icons.dashboard_customize_outlined),
                      label: const Text('Kontrol Studio'),
                      onPressed: () => Navigator.of(context).push(
                        MaterialPageRoute<void>(builder: (_) => const StudioScreen()),
                      ),
                    ),
                  ),
                ],
                const SizedBox(height: AppSpacing.xl),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Future<void> _toggleCamera(WidgetRef ref, RtcSenderState sender) async {
    final notifier = ref.read(rtcSenderProvider.notifier);
    if (sender.active) {
      await notifier.stop();
      return;
    }
    await notifier.startCamera();
  }

  Future<void> _toggleScreen(WidgetRef ref, RtcSenderState sender) async {
    final notifier = ref.read(rtcSenderProvider.notifier);
    if (sender.active && sender.kind == StreamKind.screen) {
      await notifier.stop();
      return;
    }
    await notifier.startScreen();
  }

  Future<void> _toggleMic(WidgetRef ref, RtcSenderState sender) async {
    final notifier = ref.read(rtcSenderProvider.notifier);
    if (sender.active && sender.isMic) {
      await notifier.stop();
      return;
    }
    await notifier.startMic();
  }
}

class _ShowRequestCard extends ConsumerWidget {
  const _ShowRequestCard({required this.state});
  final ShowRequestState state;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final (IconData icon, String label, Color color) = switch (state.status) {
      ShowRequestStatus.pending => (Icons.hourglass_top, 'Menunggu persetujuan operator', AppColors.warning),
      ShowRequestStatus.approved => (Icons.check_circle_outline, 'Disetujui — masuk ke Preview', AppColors.success),
      ShowRequestStatus.rejected => (Icons.cancel_outlined, 'Ditolak${state.reason != null ? ': ${state.reason}' : ''}', AppColors.onAir),
      ShowRequestStatus.none => (Icons.tv_outlined, 'Belum requesting', AppColors.textSecondary),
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
                      style: TextStyle(color: color, fontWeight: FontWeight.w600, fontSize: 13),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: AppSpacing.md),
              FilledButton.icon(
                icon: const Icon(Icons.pan_tool_alt_outlined),
                label: Text(state.isPending ? 'Minta lagi' : 'Minta Tampil'),
                onPressed: state.isPending
                    ? null
                    : () {
                        // Sertakan stream live yang sedang dikirim supaya
                        // server tahu sumber mana yang dimasukkan ke slot.
                        final streamId = ref.read(rtcSenderProvider).streamId;
                        ref.read(showRequestProvider.notifier).send(streamId: streamId);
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
  const _ActionButton({required this.icon, required this.label, required this.onTap});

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
