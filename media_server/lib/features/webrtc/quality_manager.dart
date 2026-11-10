import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/config/config_store.dart';
import '../../core/logger/app_logger.dart';
import '../../core/network/signaling_hub.dart';
import '../../core/protocol/protocol.dart';
import '../devices/device_registry.dart';
import '../stage/stage_controller.dart';
import 'media_source.dart';
import 'quality_planner.dart';

/// Penurunan kualitas karena jaringan, per perangkat (docs/06: Adaptasi).
class NetworkAdaptation {
  final Map<String, int> _bad = {};
  final Map<String, int> _good = {};
  final Map<String, QualityProfile> _cap = {};

  static const badLossPct = 5.0;
  static const badSamples = 3;
  static const goodLossPct = 1.0;
  static const goodRttMs = 100;
  static const goodSamples = 10;

  Map<String, QualityProfile> get caps => Map.unmodifiable(_cap);

  /// Masukkan satu sampel stats; true bila cap perangkat berubah.
  bool sample(
    String deviceId, {
    double? lossPct,
    int? rttMs,
    QualityProfile? current,
  }) {
    if (lossPct == null) return false;
    if (lossPct > badLossPct) {
      _good[deviceId] = 0;
      final n = (_bad[deviceId] ?? 0) + 1;
      _bad[deviceId] = n;
      if (n >= badSamples) {
        _bad[deviceId] = 0;
        final base = _cap[deviceId] ?? current ?? QualityProfile.high;
        if (base == QualityProfile.low) return false;
        _cap[deviceId] = QualityProfile.values[base.index - 1];
        return true;
      }
      return false;
    }
    _bad[deviceId] = 0;
    if (lossPct < goodLossPct && (rttMs == null || rttMs < goodRttMs)) {
      final n = (_good[deviceId] ?? 0) + 1;
      _good[deviceId] = n;
      if (n >= goodSamples && _cap.containsKey(deviceId)) {
        _cap.remove(deviceId);
        _good[deviceId] = 0;
        return true;
      }
    } else {
      _good[deviceId] = 0;
    }
    return false;
  }

  void forget(String deviceId) {
    _bad.remove(deviceId);
    _good.remove(deviceId);
    _cap.remove(deviceId);
  }
}

/// Mengatur kualitas stream HP lewat `quality_request` (B10.3).
///
/// Dievaluasi saat stage/sumber berubah, tiap 10 s, dan saat stats
/// menunjukkan jaringan memburuk atau pulih.
class QualityManager {
  QualityManager(this.ref);

  final Ref ref;
  final _planner = const QualityPlanner();
  final _hysteresis = QualityHysteresis();
  final _network = NetworkAdaptation();
  Timer? _timer;
  bool _started = false;

  /// Satu sampel per perangkat per ~2 s; registry juga berubah karena ping.
  final Map<String, DateTime> _lastSampleAt = {};

  /// Batas atas profil per perangkat, dari `resolution_request` (R→S).
  final Map<String, QualityProfile> _resolutionCaps = {};

  /// Rencana terakhir, untuk UI (badge kualitas).
  Map<String, QualityAssignment> lastPlan = const {};

  AppLogger get _log => ref.read(loggerProvider.notifier);

  void start() {
    if (_started) return;
    _started = true;
    ref.listen(stageControllerProvider, (_, _) => evaluate());
    ref.listen(liveSourcesProvider, (_, _) => evaluate());
    ref.listen(deviceRegistryProvider, (_, _) => _onDevices());
    _timer = Timer.periodic(const Duration(seconds: 10), (_) => evaluate());
  }

  void stop() {
    _timer?.cancel();
    _timer = null;
  }

  void _onDevices() {
    var changed = false;
    final reg = ref.read(deviceRegistryProvider);
    for (final d in reg.values) {
      if (!d.online) {
        _network.forget(d.deviceId);
        _lastSampleAt.remove(d.deviceId);
        continue;
      }
      final now = DateTime.now();
      final last = _lastSampleAt[d.deviceId];
      if (last != null &&
          now.difference(last) < const Duration(milliseconds: 1800)) {
        continue;
      }
      _lastSampleAt[d.deviceId] = now;
      final current = _profileOfDevice(d.deviceId);
      if (_network.sample(
        d.deviceId,
        lossPct: d.packetLoss,
        rttMs: d.rtcRttMs,
        current: current,
      )) {
        changed = true;
        final cap = _network.caps[d.deviceId];
        _log.info(
          LogSource.webrtc,
          cap == null
              ? 'jaringan pulih, kualitas kembali normal'
              : 'loss tinggi, kualitas diturunkan ke ${cap.name}',
          deviceId: d.deviceId,
        );
      }
    }
    if (changed) evaluate();
  }

  QualityProfile? _profileOfDevice(String deviceId) {
    QualityProfile? best;
    for (final a in lastPlan.values) {
      if (SourceId.deviceOf(a.sourceId) != deviceId) continue;
      if (best == null || a.profile.index > best.index) best = a.profile;
    }
    return best;
  }

  /// Setel batas atas profil untuk satu perangkat (dari `resolution_request`).
  ///
  /// `null` menghapus batas (perangkat kembali punya profil penuh).
  void setResolutionCap(String deviceId, QualityProfile? cap) {
    if (cap == null) {
      _resolutionCaps.remove(deviceId);
    } else {
      _resolutionCaps[deviceId] = cap;
    }
  }

  /// Hitung ulang rencana dan kirim perubahan ke HP.
  void evaluate() {
    final cfg = ref.read(configValueProvider);
    final live = ref.read(liveSourcesProvider);
    final liveIds = live.values.map((s) => s.sourceId).toList();

    final caps = <String, QualityProfile>{};
    for (final id in liveIds) {
      final deviceId = SourceId.deviceOf(id);
      if (deviceId == null) continue;

      // Batas atas dari jaringan buruk.
      final netCap = _network.caps[deviceId];
      if (netCap != null) caps[id] = netCap;

      // Batas atas dari resolusi yang diminta HP (resolution_request).
      final resCap = _resolutionCaps[deviceId];
      if (resCap != null) {
        final current = caps[id];
        if (current == null || resCap.index < current.index) caps[id] = resCap;
      }
    }

    final plan = _planner.plan(
      state: ref.read(stageControllerProvider),
      liveSourceIds: liveIds,
      budgetKbps: cfg.budgetKbps,
      pauseHidden: cfg.pauseHidden,
      networkCap: caps,
    );
    lastPlan = plan;

    final hub = ref.read(signalingHubProvider);
    for (final a in _hysteresis.diff(plan, DateTime.now())) {
      final deviceId = SourceId.deviceOf(a.sourceId);
      final streamId = SourceId.streamOf(a.sourceId);
      if (deviceId == null || streamId == null) continue;
      hub.send(
        deviceId,
        SignalMessage.qualityRequest(
          streamId: streamId,
          profile: a.profile,
          maxBitrateKbps: a.kbps,
          maxFps: a.fps,
          scaleDown: a.scaleDown,
        ),
      );
      _log.debug(
        LogSource.webrtc,
        'quality_request ${a.sourceId}: ${a.profile.name}'
        '${a.paused ? ' (dijeda)' : ''} ${a.kbps} kbps',
        deviceId: deviceId,
      );
    }
  }
}

final qualityManagerProvider = Provider<QualityManager>((ref) {
  ref.keepAlive();
  final m = QualityManager(ref);
  ref.onDispose(m.stop);
  return m;
});
