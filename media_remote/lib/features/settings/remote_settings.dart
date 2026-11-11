import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/config/session_store.dart';
import '../../core/logger/app_logger.dart';
import '../../core/protocol/protocol.dart';
import '../webrtc/capture_sizing.dart';
import '../webrtc/peer_session_manager.dart';
import 'settings_model.dart';

export 'settings_model.dart' show RemoteSettings;

/// Menyimpan & memuat pengaturan remote.
class SettingsStore {
  SettingsStore(this._store);

  final SessionStore _store;

  static const _kPreset = 'settings_resolution_preset';
  static const _kScale = 'settings_capture_scale';
  static const _kMic = 'settings_mic_enabled';

  Future<RemoteSettings> load() async {
    final presetName = await _store.getString(_kPreset);
    final scaleName = await _store.getString(_kScale);
    final mic = await _store.getBool(_kMic);
    return RemoteSettings(
      resolutionPreset: ResolutionPreset.values.firstWhere(
        (p) => p.name == presetName,
        orElse: () => ResolutionPreset.auto,
      ),
      captureScale: CaptureScale.values.firstWhere(
        (s) => s.name == scaleName,
        orElse: () => CaptureScale.full,
      ),
      micEnabled: mic ?? true,
    );
  }

  Future<void> save(RemoteSettings settings) async {
    await _store.setString(_kPreset, settings.resolutionPreset.name);
    await _store.setString(_kScale, settings.captureScale.name);
    await _store.setBool(_kMic, settings.micEnabled);
  }
}

final settingsStoreProvider = Provider<SettingsStore>(
  (ref) => SettingsStore(ref.read(sessionStoreProvider)),
);

/// Pengaturan aktif. Diisi sekali saat aplikasi start, lalu disimpan
/// setiap kali user mengubahnya.
class SettingsController extends Notifier<RemoteSettings> {
  @override
  RemoteSettings build() {
    ref.keepAlive();
    // Muat di background; state default dipakai sampai selesai.
    _load();
    return const RemoteSettings();
  }

  SettingsStore get _store => ref.read(settingsStoreProvider);

  Future<void> _load() async {
    try {
      final loaded = await _store.load();
      if (!ref.mounted) return;
      state = loaded;
      // Terapkan ke manajer sesi (dipakai saat capture berikutnya).
      ref.read(peerSessionManagerProvider.notifier).applySettings(loaded);
    } catch (e) {
      // Penyimpanan rusak / platform belum siap: pakai default, jangan crash.
      ref
          .read(appLoggerProvider)
          .warn(LogSource.app, 'gagal memuat pengaturan tersimpan: $e');
    }
  }

  Future<void> setResolutionPreset(ResolutionPreset preset) async {
    state = state.copyWith(resolutionPreset: preset);
    await _persist();
    // `setResolution` mengirim resolution_request ke server juga.
    await ref.read(peerSessionManagerProvider.notifier).setResolution(preset);
  }

  Future<void> setCaptureScale(CaptureScale scale) async {
    state = state.copyWith(captureScale: scale);
    await _persist();
    await ref
        .read(peerSessionManagerProvider.notifier)
        .applyCaptureScale(scale);
  }

  Future<void> setMicEnabled(bool enabled) async {
    state = state.copyWith(micEnabled: enabled);
    await _persist();
    await ref.read(peerSessionManagerProvider.notifier).setMicEnabled(enabled);
  }

  Future<void> _persist() async {
    try {
      await _store.save(state);
    } catch (e) {
      ref
          .read(appLoggerProvider)
          .warn(LogSource.app, 'gagal menyimpan pengaturan: $e');
    }
  }
}

final settingsControllerProvider =
    NotifierProvider<SettingsController, RemoteSettings>(
      SettingsController.new,
    );
