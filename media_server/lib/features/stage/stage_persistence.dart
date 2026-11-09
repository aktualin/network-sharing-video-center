import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:path_provider/path_provider.dart';

import '../../core/logger/app_logger.dart';
import 'stage_state.dart';

/// Menyimpan state stage ke `stage.json` dengan debounce 500 ms (docs/08).
class StagePersistence {
  StagePersistence(this.ref);

  final Ref ref;
  Timer? _debounce;

  static const fileName = 'stage.json';
  static const debounce = Duration(milliseconds: 500);

  /// Jadwalkan penulisan file.
  void schedule(StageState state) {
    _debounce?.cancel();
    _debounce = Timer(debounce, () => _write(state));
  }

  Future<void> flush(StageState state) async {
    _debounce?.cancel();
    _debounce = null;
    await _write(state);
  }

  Future<void> _write(StageState state) async {
    try {
      final dir = await getApplicationSupportDirectory();
      final file = File('${dir.path}${Platform.pathSeparator}$fileName');
      await file.writeAsString(jsonEncode(state.toJson()), flush: true);
    } catch (e) {
      ref.read(loggerProvider.notifier).error(LogSource.stage, 'Gagal menyimpan stage.json: $e');
    }
  }

  /// Baca state stage tersimpan; null bila file tidak ada / rusak.
  Future<StageState?> load() async {
    try {
      final dir = await getApplicationSupportDirectory();
      final file = File('${dir.path}${Platform.pathSeparator}$fileName');
      if (!file.existsSync()) return null;
      final raw = jsonDecode(await file.readAsString());
      if (raw is! Map) return null;
      return StageState.fromJson(Map<String, dynamic>.from(raw));
    } catch (e) {
      ref.read(loggerProvider.notifier).error(LogSource.stage, 'Gagal membaca stage.json: $e');
      return null;
    }
  }
}

final stagePersistenceProvider = Provider<StagePersistence>((ref) {
  final p = StagePersistence(ref);
  ref.onDispose(() => p._debounce?.cancel());
  return p;
});
