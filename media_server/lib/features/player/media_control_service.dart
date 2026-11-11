import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/logger/app_logger.dart';
import '../../core/network/signaling_hub.dart';
import '../../core/network/ws_connection.dart';
import '../../core/protocol/protocol.dart';
import '../audio/audio_mixer.dart';
import '../content/content_registry.dart';
import '../player/slot_player.dart';

/// Menangani pesan `control` (R→S, operator).
///
/// `control` mengatur pemutar berkas (file lokal) yang sedang tampil:
/// `play`, `pause`, `stop`, `seek` (detik), `volume` (0–1.5), `mute` (bool),
/// dan `loop` (bool).
///
/// Hanya berlaku untuk sumber berkas (`file:<id>`) — pemutar streaming
/// (YouTube/Web) dikendalikan lewat pesan khusus masing-masing layanan.
class MediaControlService {
  MediaControlService(this.ref);

  final Ref ref;

  bool _attached = false;

  AppLogger get _log => ref.read(loggerProvider.notifier);
  SignalingHub get _hub => ref.read(signalingHubProvider);
  SlotPlayerPool get _pool => ref.read(slotPlayerPoolProvider.notifier);

  void attach() {
    if (_attached) return;
    _attached = true;
    _hub.registerHandler(MessageType.control, _onControl);
  }

  Future<void> _onControl(WsConnection conn, SignalMessage msg) async {
    final sourceId = msg.str('sourceId');
    if (sourceId == null) return;
    final action = msg.str('action');
    if (action == null) return;

    // Hanya berkas lokal yang punya pemutar media_kit.
    if (StoredFileId.isFile(sourceId) == false) {
      _log.warn(
        LogSource.player,
        'control diabaikan: $sourceId bukan berkas lokal',
        deviceId: conn.deviceId,
      );
      return;
    }

    // Sumber harus benar-benar sedang diputar di PC ini.
    if (!_pool.activeSourceIds.contains(sourceId)) {
      // `playAt` boleh untuk sumber yang baru saja auto-show (slot mungkin
      // belum sempat membuat player) — asalkan sumbernya dikenal.
      final known = ref.read(contentRegistryProvider).containsKey(sourceId);
      if (action != 'playAt' || !known) {
        _log.warn(
          LogSource.player,
          'control diabaikan: $sourceId tidak sedang diputar',
          deviceId: conn.deviceId,
        );
        return;
      }
    }

    switch (action) {
      case 'play':
        await _pool.play(sourceId);
      case 'pause':
        await _pool.pause(sourceId);
      case 'stop':
        await _pool.stop(sourceId);
      case 'playAt':
        // Sinkronisasi antar PC: `value` = waktu absolut (detik Unix) saat
        // playback harus mulai. PC menghitung selisih terhadap jam lokal
        // lalu melompat ke posisi yang sesuai.
        final epoch = _asDouble(msg.payload['value']);
        if (epoch == null) break;
        await _playAt(sourceId, epoch);
      case 'seek':
        final seconds = _asDouble(msg.payload['value']);
        if (seconds == null) break;
        await _pool.seek(
          sourceId,
          Duration(milliseconds: (seconds * 1000).round()),
        );
      case 'volume':
        final v = _asDouble(msg.payload['value']);
        if (v == null) break;
        final clamped = v.clamp(0.0, 1.5);
        ref
            .read(audioMixerProvider.notifier)
            .setSourceVolume(sourceId, clamped);
      case 'mute':
        final muted = msg.payload['value'];
        if (muted is! bool) break;
        ref.read(audioMixerProvider.notifier).setSourceMuted(sourceId, muted);
      case 'loop':
        final loop = msg.payload['value'];
        if (loop is! bool) break;
        await _pool.setSourceLoop(sourceId, loop);
      default:
        _log.warn(
          LogSource.player,
          'control aksi tidak dikenal: $action',
          deviceId: conn.deviceId,
        );
        return;
    }

    _log.info(
      LogSource.player,
      'control $action → $sourceId',
      deviceId: conn.deviceId,
    );
  }

  /// Mulai playback pada posisi yang dihitung dari waktu absolut.
  ///
  /// `epochSeconds` = waktu (Unix, detik) saat posisi 0 harus tampil.
  /// Kalau waktu itu sudah lewat, PC melompat ke posisi yang sudah SHOULD
  /// berjalan — sehingga beberapa PC tetap sinkron meski pesan datang
  /// sedikit berbeda waktunya.
  Future<void> _playAt(String sourceId, double epochSeconds) async {
    final nowSeconds = DateTime.now().millisecondsSinceEpoch / 1000.0;
    final offset = nowSeconds - epochSeconds;
    if (offset < 0) {
      // Belum waktunya: tunggu, lalu mulai dari 0.
      await _pool.pause(sourceId);
      await _pool.seek(sourceId, Duration.zero);
      final delay = Duration(milliseconds: (-offset * 1000).round());
      _log.info(
        LogSource.player,
        'playAt dijadwalkan +${delay.inMilliseconds} ms → $sourceId',
      );
      await Future<void>.delayed(delay);
      await _pool.seek(sourceId, Duration.zero);
      await _pool.play(sourceId);
      return;
    }
    await _pool.seek(sourceId, Duration(milliseconds: (offset * 1000).round()));
    await _pool.play(sourceId);
    _log.info(
      LogSource.player,
      'playAt langsung (posisi ${offset.toStringAsFixed(2)} s) → $sourceId',
    );
  }

  static double? _asDouble(Object? v) {
    if (v is num) return v.toDouble();
    if (v is String) return double.tryParse(v);
    return null;
  }
}

/// Helper kecil untuk mengenali sourceId berkas tanpa mengimpor FileStore
/// (dipakai juga oleh lapisan UI).
abstract final class StoredFileId {
  static bool isFile(String sourceId) =>
      sourceId.startsWith('file:') && sourceId.length > 5;
}

final mediaControlServiceProvider = Provider<MediaControlService>(
  MediaControlService.new,
);
