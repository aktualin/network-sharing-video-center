import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:media_server/core/config/config_store.dart';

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
