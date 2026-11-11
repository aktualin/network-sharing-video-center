import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:media_kit/media_kit.dart';
import 'package:media_kit_video/media_kit_video.dart';

import '../../core/logger/app_logger.dart';

/// Satu entri player berkas: player media_kit + controller video.
class _PlayerEntry {
  _PlayerEntry(this.player, this.controller, this.sourceId, this.path);

  final Player player;
  final VideoController controller;
  final String sourceId;
  final String path;
  bool released = false;
}

/// Pool pemutar berkas lokal (media_kit).
///
/// Setiap lokasi tampilan (viewKey) punya sendiri satu player agar widget
/// `Video` tidak berbagi texture. Jumlah player dibatasi supaya file besar
/// tidak menguras sumber daya.
class SlotPlayerPool extends Notifier<int> {
  static const maxPlayers = 4;

  final Map<String, _PlayerEntry> _entries = {};

  @override
  int build() {
    ref.keepAlive();
    ref.onDispose(() {
      for (final e in _entries.values) {
        e.player.dispose();
      }
      _entries.clear();
    });
    return 0;
  }

  AppLogger get _log => ref.read(loggerProvider.notifier);

  int get activeCount => _entries.length;

  /// sourceId yang sedang diputar (dari player yang aktif).
  Set<String> get activeSourceIds =>
      _entries.values.map((e) => e.sourceId).toSet();

  /// Ambil (atau buat) player untuk [viewKey] yang memutar [path].
  Future<VideoController?> acquire({
    required String viewKey,
    required String sourceId,
    required String path,
  }) async {
    final existing = _entries[viewKey];
    if (existing != null && !existing.released) {
      if (existing.path != path) {
        await _open(existing, path);
      }
      return existing.controller;
    }

    if (_entries.length >= maxPlayers) {
      _log.warn(
        LogSource.player,
        'pool player penuh ($maxPlayers), slot "$viewKey" ditolak',
      );
      return null;
    }

    if (!File(path).existsSync()) {
      _log.warn(LogSource.player, 'berkas tidak ditemukan: $path');
      return null;
    }

    final player = Player();
    final controller = VideoController(player);
    final entry = _PlayerEntry(player, controller, sourceId, path);
    _entries[viewKey] = entry;
    state = _entries.length;
    await _open(entry, path);
    return controller;
  }

  Future<void> _open(_PlayerEntry entry, String path) async {
    try {
      await entry.player.open(Media(path), play: true);
    } catch (e) {
      _log.error(LogSource.player, 'gagal membuka $path: $e');
    }
  }

  /// Lepas player milik [viewKey].
  Future<void> release(String viewKey) async {
    final entry = _entries.remove(viewKey);
    if (entry == null) return;
    entry.released = true;
    try {
      await entry.player.dispose();
    } catch (e) {
      _log.warn(LogSource.player, 'gagal dispose player $viewKey: $e');
    }
    state = _entries.length;
  }

  /// Putar/jeda, atau set volume, untuk semua player milik satu sumber.
  Future<void> setSourceVolume(String sourceId, double volume) async {
    for (final entry in _entries.values) {
      if (entry.sourceId != sourceId) continue;
      try {
        entry.player.setVolume(volume);
      } catch (e) {
        _log.warn(LogSource.player, 'gagal set volume $sourceId: $e');
      }
    }
  }

  Future<void> togglePlayPause(String sourceId) async {
    for (final entry in _entries.values) {
      if (entry.sourceId != sourceId) continue;
      try {
        await entry.player.playOrPause();
      } catch (e) {
        _log.warn(LogSource.player, 'gagal play/pause $sourceId: $e');
      }
    }
  }

  /// Lanjutkan playback semua player milik [sourceId].
  Future<void> play(String sourceId) async {
    for (final entry in _entries.values) {
      if (entry.sourceId != sourceId) continue;
      try {
        await entry.player.play();
      } catch (e) {
        _log.warn(LogSource.player, 'gagal play $sourceId: $e');
      }
    }
  }

  /// Jeda playback semua player milik [sourceId].
  Future<void> pause(String sourceId) async {
    for (final entry in _entries.values) {
      if (entry.sourceId != sourceId) continue;
      try {
        await entry.player.pause();
      } catch (e) {
        _log.warn(LogSource.player, 'gagal pause $sourceId: $e');
      }
    }
  }

  /// Hentikan playback dan kembali ke awal.
  Future<void> stop(String sourceId) async {
    for (final entry in _entries.values) {
      if (entry.sourceId != sourceId) continue;
      try {
        await entry.player.stop();
      } catch (e) {
        _log.warn(LogSource.player, 'gagal stop $sourceId: $e');
      }
    }
  }

  /// Lompat ke posisi [seconds] pada semua player milik [sourceId].
  Future<void> seek(String sourceId, Duration position) async {
    for (final entry in _entries.values) {
      if (entry.sourceId != sourceId) continue;
      try {
        await entry.player.seek(position);
      } catch (e) {
        _log.warn(LogSource.player, 'gagal seek $sourceId: $e');
      }
    }
  }

  /// Bisukan / aktifkan suara [sourceId] (volume 0 atau kembalikan).
  Future<void> setSourceMuted(String sourceId, bool muted) async {
    for (final entry in _entries.values) {
      if (entry.sourceId != sourceId) continue;
      try {
        entry.player.setVolume(muted ? 0 : 1);
      } catch (e) {
        _log.warn(LogSource.player, 'gagal mute $sourceId: $e');
      }
    }
  }

  /// Aktifkan / matikan pengulangan untuk [sourceId].
  Future<void> setSourceLoop(String sourceId, bool loop) async {
    for (final entry in _entries.values) {
      if (entry.sourceId != sourceId) continue;
      try {
        await entry.player.setPlaylistMode(
          loop ? PlaylistMode.single : PlaylistMode.none,
        );
      } catch (e) {
        _log.warn(LogSource.player, 'gagal set loop $sourceId: $e');
      }
    }
  }
}

final slotPlayerPoolProvider = NotifierProvider<SlotPlayerPool, int>(
  SlotPlayerPool.new,
);
