import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_webrtc/flutter_webrtc.dart' hide MessageType;
import 'package:wakelock_plus/wakelock_plus.dart';

import '../../core/protocol/protocol.dart';
import '../../features/signaling/connection_manager.dart';
import '../../features/signaling/signaling_client.dart';
import '../../features/webrtc/capture_sizing.dart';
import '../../features/webrtc/peer_session_manager.dart';
import '../../features/webrtc/rtc_sender.dart';
import '../../features/webrtc/talkback_receiver.dart';
import '../../features/stage/stage_status.dart';
import '../theme/app_theme.dart';
import '../widgets/connection_bar.dart';
import '../widgets/local_preview.dart';
import '../widgets/server_list_sheet.dart';
import '../widgets/stage_banner.dart';
import 'studio_screen.dart';
import 'upload_screen.dart';
import 'youtube_screen.dart';

/// Layar utama setelah terhubung ke satu atau lebih PC.
///
/// - Idle: logo besar, grid aksi, info koneksi.
/// - Sharing: preview lokal besar, tombol stop, stats transport.
class DashboardScreen extends ConsumerStatefulWidget {
  const DashboardScreen({super.key});

  @override
  ConsumerState<DashboardScreen> createState() => _DashboardScreenState();
}

class _DashboardScreenState extends ConsumerState<DashboardScreen>
    with WidgetsBindingObserver {
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    WakelockPlus.disable();
    super.dispose();
  }

  /// `paused` = layar mati / app ke background → tetap jalan (stream lanjut,
  /// dijaga foreground service).
  /// `detached` = app benar-benar dilepas. Hanya putus koneksi bila TIDAK
  /// sedang share — saat share, foreground service menjaga proses tetap hidup
  /// sehingga share tidak boleh diputus oleh event lifecycle.
  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.detached) {
      final sharing = ref.read(rtcSenderProvider).active;
      if (!sharing) {
        ref.read(connectionManagerProvider.notifier).disconnectAll();
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final sender = ref.watch(rtcSenderProvider);
    final mgr = ref.watch(connectionManagerProvider);

    // Aktifkan / nonaktifkan wakelock saat share.
    // Saat share video/kamera: mute speaker lokal HP supaya tidak ada gema.
    ref.listen<RtcSenderState>(rtcSenderProvider, (prev, next) {
      if (next.active) {
        WakelockPlus.enable();
        // Mute speaker jika share video (bukan mic-only).
        if (next.kind == StreamKind.camera || next.kind == StreamKind.screen) {
          Helper.setSpeakerphoneOn(false);
        }
      } else {
        WakelockPlus.disable();
        Helper.setSpeakerphoneOn(true);
      }
    });

    // 2B — blokir back saat sedang sharing.
    return PopScope(
      canPop: !sender.active,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop && sender.active) {
          ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(content: Text('Tekan Stop dulu sebelum keluar')),
          );
        }
      },
      child: Scaffold(
        body: Column(
          children: [
            ConnectionBar(
              onDisconnect: () =>
                  ref.read(connectionManagerProvider.notifier).disconnectAll(),
            ),
            Expanded(
              child: sender.active
                  ? _SharingView(sender: sender, pcCount: mgr.connectedCount)
                  : _IdleView(pcCount: mgr.connectedCount),
            ),
          ],
        ),
      ),
    );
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
    final connection = ref.watch(signalingClientProvider);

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
                  style: Theme.of(context)
                      .textTheme
                      .titleMedium
                      ?.copyWith(color: AppColors.text),
                ),
                const Spacer(),
                Chip(
                  label: Text('$pcCount PC',
                      style: const TextStyle(fontSize: 12)),
                  avatar: const Icon(Icons.cast, size: 14),
                ),
              ],
            ),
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
        const SizedBox(height: AppSpacing.lg),

        if (connection.isOperator)
          Padding(
            padding:
                const EdgeInsets.symmetric(horizontal: AppSpacing.lg),
            child: OutlinedButton.icon(
              icon: const Icon(Icons.dashboard_customize_outlined),
              label: const Text('Kontrol Studio'),
              onPressed: () => Navigator.of(context).push(
                MaterialPageRoute<void>(builder: (_) => const StudioScreen()),
              ),
            ),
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

  Future<void> _toggleMic(WidgetRef ref, RtcSenderState sender) async {
    final n = ref.read(rtcSenderProvider.notifier);
    if (sender.active && sender.isMic) {
      await n.stop();
    } else {
      await n.startMic();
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
                  color: AppColors.textSecondary, fontSize: 12),
            ),

          const SizedBox(height: AppSpacing.sm),

          // Error
          if (sender.error != null)
            Text(sender.error!,
                style: const TextStyle(
                    color: AppColors.onAir, fontSize: 12)),

          const SizedBox(height: AppSpacing.sm),

          // Talkback indicator
          if (anyTalkback)
            Row(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                Icon(Icons.volume_up, color: AppColors.success, size: 16),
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
                    icon: const Icon(Icons.flip_camera_android),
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
                      backgroundColor: AppColors.onAir),
                  icon: const Icon(Icons.stop_circle_outlined),
                  label: const Text('Stop'),
                  onPressed: () =>
                      ref.read(rtcSenderProvider.notifier).stop(),
                ),
              ),
            ],
          ),

          const SizedBox(height: AppSpacing.sm),

          // Daftar PC
          OutlinedButton.icon(
            icon: const Icon(Icons.cast),
            label: Text('$pcCount PC Terhubung'),
            onPressed: () => ServerListSheet.show(context),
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
          Icons.hourglass_top,
          'Menunggu persetujuan operator',
          AppColors.warning
        ),
      ShowRequestStatus.approved => (
          Icons.check_circle_outline,
          'Disetujui — masuk ke Preview',
          AppColors.success
        ),
      ShowRequestStatus.rejected => (
          Icons.cancel_outlined,
          'Ditolak${state.reason != null ? ': ${state.reason}' : ''}',
          AppColors.onAir
        ),
      ShowRequestStatus.none => (
          Icons.tv_outlined,
          'Belum requesting',
          AppColors.textSecondary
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
                          fontSize: 13),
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
  const _ActionButton(
      {required this.icon, required this.label, required this.onTap});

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
    final preset = ref.watch(peerSessionManagerProvider.select((s) => s.resolutionPreset));

    return Row(
      children: [
        const Text('Resolusi:', style: TextStyle(color: AppColors.textSecondary, fontSize: 12)),
        const SizedBox(width: AppSpacing.sm),
        for (final entry in _labels.entries)
          Padding(
            padding: const EdgeInsets.only(right: AppSpacing.xs),
            child: ChoiceChip(
              label: Text(entry.value, style: const TextStyle(fontSize: 12)),
              selected: preset == entry.key,
              onSelected: (v) {
                if (!v) return;
                // setResolution: constraint lokal + resolution_request ke server.
                ref
                    .read(peerSessionManagerProvider.notifier)
                    .setResolution(entry.key);
              },
            ),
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
    final scale =
        ref.watch(peerSessionManagerProvider.select((s) => s.captureScale));

    return Row(
      children: [
        const Text('Skala:', style: TextStyle(color: AppColors.textSecondary, fontSize: 12)),
        const SizedBox(width: AppSpacing.sm),
        for (final s in CaptureScale.values)
          Padding(
            padding: const EdgeInsets.only(right: AppSpacing.xs),
            child: ChoiceChip(
              label: Text(s.label, style: const TextStyle(fontSize: 12)),
              selected: scale == s,
              onSelected: (v) {
                if (!v) return;
                // setCaptureScale: turunkan ukuran di encoder semua PC tujuan.
                ref
                    .read(peerSessionManagerProvider.notifier)
                    .setCaptureScale(s);
              },
            ),
          ),
      ],
    );
  }
}
