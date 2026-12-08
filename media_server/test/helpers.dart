import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:media_server/core/config/config_store.dart';
import 'package:media_server/core/logger/app_logger.dart';

/// Container uji dengan direktori data sementara (tanpa path_provider).
///
/// `overrides` bertipe dinamis karena `Override` tidak diekspor flutter_riverpod;
/// elemen di-cast implisit saat di-spread ke list bertipe.
Future<(ProviderContainer, Directory)> testContainer({List<dynamic> overrides = const []}) async {
  final dir = await Directory.systemTemp.createTemp('nsvc_test_');
  final container = ProviderContainer(overrides: [
    appDirProvider.overrideWith((ref) async => dir),
    ...overrides,
  ]);
  await container.read(configProvider.future);
  return (container, dir);
}

Future<void> disposeTestContainer(ProviderContainer container) async {
  await container.read(loggerProvider.notifier).close();
  container.dispose();
}

/// Container uji sinkron untuk widget test.
///
/// [testContainer] tidak bisa dipakai di dalam `testWidgets`: `await` pada
/// widget test berjalan di zona fake-async sehingga operasi I/O asli
/// (menulis `config.json`) tidak pernah selesai dan test menggantung.
/// Container di sini dibuat tanpa menunggu config; provider config pun
/// di-override terpisah bila memang dibutuhkan.
ProviderContainer widgetTestContainer({List<dynamic> overrides = const []}) {
  final dir = Directory.systemTemp.createTempSync('nsvc_widget_');
  return ProviderContainer(overrides: [
    appDirProvider.overrideWith((ref) async => dir),
    ...overrides,
  ]);
}
