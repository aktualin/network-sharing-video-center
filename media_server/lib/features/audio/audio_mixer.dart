import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../webrtc/media_source.dart';
import '../webrtc/renderer_pool.dart';

/// Cara audio menentukan sumber yang terdengar.
enum AudioMode {
  /// Hanya slot utama (index 0) di Program yang terdengar.
  mainSlot('main_slot'),

  /// Semua sumber di Program terdengar, dicampur.
  mix('mix');

  const AudioMode([this.wire = '']);

  final String wire;

  static AudioMode fromWire(String? s) =>
      values.firstWhere((e) => e.wire == s, orElse: () => AudioMode.mainSlot);
}

/// State mixer audio.
class AudioMixState {
  const AudioMixState({
    this.master = 1.0,
    this.mode = AudioMode.mainSlot,
    this.volumes = const {},
    this.muted = const {},
  });

  /// Volume master 0..1.
  final double master;
  final AudioMode mode;

  /// sourceId → volume 0..1.
  final Map<String, double> volumes;

  /// sourceId yang dibisukan.
  final Set<String> muted;

  double volumeOf(String sourceId) => volumes[sourceId] ?? 1.0;

  bool isMuted(String sourceId) => muted.contains(sourceId);

  AudioMixState copyWith({
    double? master,
    AudioMode? mode,
    Map<String, double>? volumes,
    Set<String>? muted,
  }) =>
      AudioMixState(
        master: master ?? this.master,
        mode: mode ?? this.mode,
        volumes: volumes ?? this.volumes,
        muted: muted ?? this.muted,
      );
}

/// Mixer audio (B8.2).
///
/// Volume diterapkan ke `RTCVideoRenderer` tiap sumber lewat
/// [RendererPool.setSourceVolume]. Tidak ada encoding/mixing WebRTC tambahan:
/// bunyiHp datang sebagai track audio yang sudah ada.
class AudioMixer extends Notifier<AudioMixState> {
  @override
  AudioMixState build() {
    ref.keepAlive();
    return const AudioMixState();
  }

  void setMaster(double value) {
    state = state.copyWith(master: value.clamp(0.0, 1.0));
    applyAll();
  }

  void setMode(AudioMode mode) {
    state = state.copyWith(mode: mode);
    applyAll();
  }

  void setSourceVolume(String sourceId, double value) {
    final volumes = {...state.volumes, sourceId: value.clamp(0.0, 1.0)};
    state = state.copyWith(volumes: volumes);
    apply(sourceId);
  }

  void setSourceMuted(String sourceId, bool muted) {
    final next = {...state.muted};
    if (muted) {
      next.add(sourceId);
    } else {
      next.remove(sourceId);
    }
    state = state.copyWith(muted: next);
    apply(sourceId);
  }

  /// Effective volume sebuah sumber (0..1).
  double effectiveVolume(String sourceId) {
    if (state.isMuted(sourceId)) return 0;
    return (state.volumeOf(sourceId) * state.master).clamp(0.0, 1.0);
  }

  /// Terapkan volume satu sumber ke semua renderer-nya.
  void apply(String sourceId) {
    ref
        .read(rendererPoolProvider.notifier)
        .setSourceVolume(sourceId, effectiveVolume(sourceId));
  }

  /// Terapkan ke semua sumber live.
  void applyAll() {
    final pool = ref.read(rendererPoolProvider.notifier);
    for (final sourceId in ref.read(liveSourcesProvider).keys) {
      pool.setSourceVolume(sourceId, effectiveVolume(sourceId));
    }
  }
}

final audioMixerProvider =
    NotifierProvider<AudioMixer, AudioMixState>(AudioMixer.new);
