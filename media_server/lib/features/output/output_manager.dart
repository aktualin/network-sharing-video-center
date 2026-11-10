import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter/widgets.dart';
import 'package:screen_retriever/screen_retriever.dart' as sr;
// ignore_for_file: deprecated_member_use
import 'package:window_manager/legacy.dart';

import '../../core/logger/app_logger.dart';
import '../stage/stage_controller.dart';

/// Keadaan mode output.
class OutputState {
  const OutputState({
    this.active = false,
    this.displayId,
    this.displayName,
    this.availableDisplays = const [],
  });

  final bool active;
  final int? displayId;
  final String? displayName;

  /// Monitor yang terdeteksi (untuk pemilih di UI).
  final List<OutputDisplay> availableDisplays;

  OutputState copyWith({
    bool? active,
    int? displayId,
    String? displayName,
    List<OutputDisplay>? availableDisplays,
  }) => OutputState(
    active: active ?? this.active,
    displayId: displayId ?? this.displayId,
    displayName: displayName ?? this.displayName,
    availableDisplays: availableDisplays ?? this.availableDisplays,
  );
}

/// Monitor yang bisa dipakai untuk output.
class OutputDisplay {
  const OutputDisplay({
    required this.id,
    required this.name,
    required this.bounds,
  });

  final int id;
  final String name;
  final Rect bounds;
}

/// Mengatur output program ke monitor lain (B7.4).
///
/// Catatan arsitektur: `MediaStream` dan renderer WebRTC tidak bisa dipindah
/// antar-isolate/engine Flutter. Karena itu output memakai jendela yang sama
/// yang dipindahkan ke monitor tujuan dan dipakai fullscreen, bukan jendela
/// kedua (paket `desktop_multi_window` sudah dihapus). Lihat docs/08.
class OutputManager extends Notifier<OutputState> {
  Rect? _savedBounds;

  /// Logger diambil sekali saat build. Setelah provider dibuang, `ref.read`
  /// melempar `UnmountedRefException` — itu yang membuat pemanggilan
  /// `enable()`/`disable()` dari HP ikut gagal.
  late final AppLogger _logger;

  @override
  OutputState build() {
    ref.keepAlive();
    _logger = ref.read(loggerProvider.notifier);
    return const OutputState();
  }

  AppLogger get _log => _logger;

  /// Daftar monitor yang terdeteksi.
  List<OutputDisplay> detectDisplays() {
    try {
      final displays = sr.DisplayManager.instance.getAll();
      return displays
          .map(
            (d) => OutputDisplay(
              id: d.id,
              name: d.name ?? 'Monitor ${d.id}',
              bounds: d.workArea.toRect(),
            ),
          )
          .toList();
    } catch (e) {
      _log.warn(LogSource.stage, 'Gagal membaca daftar monitor: $e');
      return const [];
    }
  }

  /// Apakah ada monitor kedua yang bisa dipakai untuk output terpisah.
  ///
  /// Auto-fullscreen hanya aman bila ada ≥2 monitor: dengan satu monitor,
  /// jendela dipindah ke layar itu sendiri sehingga dashboard operator
  /// (dan semua tombolnya) ikut hilang.
  bool get hasSecondaryDisplay => detectDisplays().length > 1;

  /// Program sedang punya sumber yang bisa dirender?
  bool get programHasContent =>
      ref.read(stageControllerProvider).program.filledCount > 0;

  /// Aktifkan output fullscreen di monitor `displayId` (atau monitor kedua).
  Future<void> enable({int? displayId}) async {
    if (!(Platform.isWindows || Platform.isMacOS || Platform.isLinux)) return;

    // Jangan buka output kalau tidak ada apa-apa yang bisa ditampilkan —
    // hasilnya layar hitam penuh tanpa satu pun kontrol.
    if (!programHasContent) {
      _log.warn(LogSource.stage, 'Output ditolak: Program masih kosong');
      return;
    }

    final displays = detectDisplays();
    if (displays.isEmpty) {
      _log.warn(LogSource.stage, 'Tidak ada monitor terdeteksi');
      return;
    }

    OutputDisplay? target;
    if (displayId != null) {
      target = displays.where((d) => d.id == displayId).firstOrNull;
    } else {
      // Monitor kedua: ambil yang paling kanan dari monitor utama.
      final sorted = [...displays]
        ..sort((a, b) => a.bounds.left.compareTo(b.bounds.left));
      target = sorted.length > 1 ? sorted.last : sorted.first;
    }
    if (target == null) return;

    try {
      final bounds = await windowManager.getBounds();
      if (!ref.mounted) return;
      _savedBounds = Rect.fromLTWH(
        bounds.left,
        bounds.top,
        bounds.width,
        bounds.height,
      );
      await windowManager.setFullScreen(false);
      await windowManager.setBounds(target.bounds);
      await windowManager.setFullScreen(true);
      if (!ref.mounted) return;
      state = state.copyWith(
        active: true,
        displayId: target.id,
        displayName: target.name,
        availableDisplays: displays,
      );
      _log.info(LogSource.stage, 'Output fullscreen aktif di ${target.name}');
    } catch (e) {
      _log.error(LogSource.stage, 'Gagal mengaktifkan output: $e');
    }
  }

  /// Kembali ke mode normal dan pulihkan posisi jendela.
  Future<void> disable() async {
    if (!state.active) return;
    try {
      await windowManager.setFullScreen(false);
      final saved = _savedBounds;
      if (saved != null) await windowManager.setBounds(saved);
    } catch (e) {
      _log.error(LogSource.stage, 'Gagal menutup output: $e');
    }
    _savedBounds = null;
    if (!ref.mounted) return;
    state = state.copyWith(active: false, displayId: null, displayName: null);
  }

  Future<void> toggle() => state.active ? disable() : enable();

  /// Auto-fullscreen saat sumber baru masuk.
  ///
  /// Hanya dijalankan bila ada monitor kedua. Dengan satu monitor saja,
  /// memaksa jendela jadi fullscreen akan menutupi dashboard operator dan
  /// membuat aplikasi terlihat "hitam" — sumbernya tampil tapi tidak ada
  /// tombol untuk kembali.
  Future<void> autoEnable() async {
    if (state.active) return;
    if (!hasSecondaryDisplay) {
      _log.info(
        LogSource.stage,
        'Auto output dilewati: hanya satu monitor (dashboard tetap tampil)',
      );
      return;
    }
    await enable();
  }
}

final outputManagerProvider = NotifierProvider<OutputManager, OutputState>(
  OutputManager.new,
);
