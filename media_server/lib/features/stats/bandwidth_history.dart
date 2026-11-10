import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../devices/device_registry.dart';

const _maxSamples = 60;

class BandwidthSample {
  const BandwidthSample({required this.inKbps});
  final int inKbps;
}

class BandwidthHistory extends Notifier<List<BandwidthSample>> {
  Timer? _timer;

  @override
  List<BandwidthSample> build() {
    ref.onDispose(() => _timer?.cancel());
    _timer = Timer.periodic(const Duration(seconds: 2), (_) => _tick());
    return const [];
  }

  void _tick() {
    final devices = ref.read(deviceRegistryProvider).values;
    var totalIn = 0;
    for (final d in devices) {
      totalIn += d.bitrateKbps ?? 0;
    }
    final list = [...state, BandwidthSample(inKbps: totalIn)];
    state = list.length > _maxSamples ? list.sublist(list.length - _maxSamples) : list;
  }
}

final bandwidthHistoryProvider =
    NotifierProvider<BandwidthHistory, List<BandwidthSample>>(BandwidthHistory.new);
