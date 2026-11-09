import 'dart:convert';
import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:path_provider/path_provider.dart';

import 'app_config.dart';

/// Direktori data aplikasi (config, stage.json, scenes.json, media/).
final appDirProvider = FutureProvider<Directory>((ref) async {
  ref.keepAlive();
  final dir = await getApplicationSupportDirectory();
  final d = Directory('${dir.path}${Platform.pathSeparator}nsvc');
  if (!d.existsSync()) d.createSync(recursive: true);
  return d;
});

class ConfigController extends AsyncNotifier<AppConfig> {
  File? _file;

  @override
  Future<AppConfig> build() async {
    ref.keepAlive();
    final dir = await ref.watch(appDirProvider.future);
    _file = File('${dir.path}${Platform.pathSeparator}config.json');
    if (_file!.existsSync()) {
      try {
        final raw = jsonDecode(await _file!.readAsString());
        if (raw is Map) return AppConfig.fromJson(Map<String, dynamic>.from(raw));
      } catch (_) {
        // config rusak → pakai default, file akan ditimpa saat save berikutnya
      }
    }
    final cfg = AppConfig(serverName: _defaultServerName());
    await _write(cfg);
    return cfg;
  }

  static String _defaultServerName() {
    final host = Platform.localHostname.split('.').first;
    return 'MediaServer-${host.isEmpty ? 'PC' : host}';
  }

  Future<void> _write(AppConfig cfg) async {
    final f = _file;
    if (f == null) return;
    await f.writeAsString(const JsonEncoder.withIndent('  ').convert(cfg.toJson()));
  }

  /// Nilai saat ini atau default bila belum termuat.
  AppConfig get current => state.value ?? const AppConfig();

  /// Ubah config lalu simpan. (Bukan `update` agar tidak menimpa API AsyncNotifier.)
  Future<void> mutate(AppConfig Function(AppConfig) fn) async {
    final next = fn(current);
    state = AsyncData(next);
    await _write(next);
  }
}

final configProvider =
    AsyncNotifierProvider<ConfigController, AppConfig>(ConfigController.new);

/// Shortcut sinkron: config saat ini atau default.
final configValueProvider = Provider<AppConfig>((ref) {
  return ref.watch(configProvider).value ?? const AppConfig();
});
