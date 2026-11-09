import 'package:fluent_ui/fluent_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../features/audio/audio_mixer.dart';
import '../../../features/webrtc/media_source.dart';
import '../../theme/app_theme.dart';

/// Panel mixer audio (B8.2): master + volume/bisukan per sumber.
class AudioMixerPanel extends ConsumerWidget {
  const AudioMixerPanel({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final mix = ref.watch(audioMixerProvider);
    final sources = ref.watch(liveSourcesProvider).values.toList();
    final mixer = ref.read(audioMixerProvider.notifier);

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          children: [
            const Text(
              'Mixer',
              style: TextStyle(fontSize: 13, fontWeight: FontWeight.w600),
            ),
            const Spacer(),
            ToggleButton(
              checked: mix.mode == AudioMode.mainSlot,
              onChanged: (_) => mixer.setMode(
                mix.mode == AudioMode.mainSlot ? AudioMode.mix : AudioMode.mainSlot,
              ),
              child: Text(
                mix.mode == AudioMode.mainSlot ? 'Slot utama' : 'Semua slot',
                style: const TextStyle(fontSize: 10),
              ),
            ),
          ],
        ),
        const SizedBox(height: AppSpacing.xs),
        Row(
          children: [
            const SizedBox(
              width: 52,
              child: Text('Master',
                  style: TextStyle(fontSize: 11, color: AppColors.textSecondary)),
            ),
            Expanded(
              child: Slider(
                value: mix.master * 100,
                onChanged: (v) => mixer.setMaster(v / 100),
              ),
            ),
            SizedBox(
              width: 34,
              child: Text('${(mix.master * 100).round()}%',
                  style: const TextStyle(fontSize: 10, color: AppColors.textSecondary)),
            ),
          ],
        ),
        const Divider(size: AppSpacing.m),
        if (sources.isEmpty)
          const Padding(
            padding: EdgeInsets.symmetric(vertical: AppSpacing.s),
            child: Text(
              'Belum ada sumber audio.',
              style: TextStyle(fontSize: 11, color: AppColors.textSecondary),
            ),
          ),
        Expanded(
          child: ListView.builder(
            itemCount: sources.length,
            itemBuilder: (context, index) {
              final source = sources[index];
              final muted = mix.isMuted(source.sourceId);
              return Padding(
                padding: const EdgeInsets.only(bottom: AppSpacing.xs),
                child: Row(
                  children: [
                    SizedBox(
                      width: 74,
                      child: Text(
                        source.deviceId,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(fontSize: 11),
                      ),
                    ),
                    Tooltip(
                      message: muted ? 'Aktifkan suara' : 'Bisukan',
                      child: IconButton(
                        icon: Icon(
                          muted ? FluentIcons.volume_disabled : FluentIcons.volume3,
                          size: 13,
                        ),
                        onPressed: () => mixer.setSourceMuted(
                          source.sourceId,
                          !muted,
                        ),
                      ),
                    ),
                    Expanded(
                      child: Slider(
                        value: mix.volumeOf(source.sourceId) * 100,
                        onChanged: (v) =>
                            mixer.setSourceVolume(source.sourceId, v / 100),
                      ),
                    ),
                  ],
                ),
              );
            },
          ),
        ),
      ],
    );
  }
}
