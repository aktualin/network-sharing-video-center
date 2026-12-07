import 'dart:convert';
import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:media_server/core/config/app_config.dart';
import 'package:media_server/core/config/config_store.dart';

void main() {
  group('defaultServerName', () {
    test('memakai username PC (Windows: USERNAME)', () {
      expect(
        defaultServerName(environment: {'USERNAME': 'Guru-01', 'USER': 'x'}),
        'Guru-01',
      );
    });

    test('macOS/Linux: USER, lalu LOGNAME', () {
      expect(defaultServerName(environment: {'USER': 'dandi'}), 'dandi');
      expect(defaultServerName(environment: {'LOGNAME': 'lab'}), 'lab');
    });

    test('tanpa username → nama komputer', () {
      expect(
        defaultServerName(environment: {'COMPUTERNAME': 'PC-LAB-07'}),
        'PC-LAB-07',
      );
      // Tanpa env sama sekali tetap menghasilkan nama yang valid.
      final name = defaultServerName(environment: const {});
      expect(name, isNotEmpty);
      expect(name.length, lessThanOrEqualTo(40));
    });

    test('effectiveServerName memakai config, default bila kosong', () {
      expect(
        effectiveServerName(const AppConfig(serverName: 'PC-01')),
        'PC-01',
      );
      expect(
        effectiveServerName(const AppConfig(serverName: '  ')),
        defaultServerName(),
      );
    });
  });

  group('config.json', () {
    Future<AppConfig> load(Directory dir) async {
      final c = ProviderContainer(
        overrides: [appDirProvider.overrideWith((ref) async => dir)],
      );
      addTearDown(c.dispose);
      return c.read(configProvider.future);
    }

    test('instal baru: nama default = username PC', () async {
      final dir = await Directory.systemTemp.createTemp('nsvc_name_');
      final cfg = await load(dir);
      expect(cfg.serverName, defaultServerName());
    });

    test('default lama MediaServer-<host> dimigrasi ke username', () async {
      final dir = await Directory.systemTemp.createTemp('nsvc_name_');
      final host = Platform.localHostname.split('.').first;
      final old = 'MediaServer-${host.isEmpty ? 'PC' : host}';
      File('${dir.path}/config.json').writeAsStringSync(
        jsonEncode(const AppConfig().copyWith(serverName: old).toJson()),
      );
      final cfg = await load(dir);
      expect(cfg.serverName, defaultServerName());
      final onDisk = jsonDecode(
        File('${dir.path}/config.json').readAsStringSync(),
      );
      expect(onDisk['serverName'], defaultServerName());
    });

    test('nama pilihan user tidak diubah', () async {
      final dir = await Directory.systemTemp.createTemp('nsvc_name_');
      File('${dir.path}/config.json').writeAsStringSync(
        jsonEncode(const AppConfig().copyWith(serverName: 'PC-01').toJson()),
      );
      final cfg = await load(dir);
      expect(cfg.serverName, 'PC-01');
    });
  });
}
