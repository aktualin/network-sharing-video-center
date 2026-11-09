import '../../core/config/app_config.dart';
import '../../core/protocol/protocol.dart';
import '../stage/layout.dart';
import '../stage/stage_state.dart';

/// Posisi stream di stage (docs/06: Aturan Penetapan Profil).
enum StreamPosition { mainProgram, smallProgram, preview, hidden }

/// Profil yang ditetapkan untuk satu stream live.
class QualityAssignment {
  const QualityAssignment({
    required this.sourceId,
    required this.position,
    required this.profile,
    this.paused = false,
  });

  final String sourceId;
  final StreamPosition position;
  final QualityProfile profile;

  /// `pauseHidden`: stream tak tampil dibuat hampir diam (1 fps, 100 kbps).
  final bool paused;

  int get kbps => paused ? QualityPlanner.pausedKbps : defaultProfiles[profile]!.kbps;
  int get fps => paused ? 1 : defaultProfiles[profile]!.fps;

  /// `scaleResolutionDownBy` relatif 1080p.
  double get scaleDown => 1080 / defaultProfiles[profile]!.height;

  @override
  bool operator ==(Object other) =>
      other is QualityAssignment &&
      other.sourceId == sourceId &&
      other.profile == profile &&
      other.paused == paused;

  @override
  int get hashCode => Object.hash(sourceId, profile, paused);
}

/// Penentu profil kualitas — fungsi murni, tanpa jaringan (B10.3).
class QualityPlanner {
  const QualityPlanner();

  static const pausedKbps = 100;

  /// Slot program dengan lebar ≥ 40% kanvas dapat `medium`.
  static const mediumWidthThreshold = 0.4;

  /// Tentukan posisi tiap sumber live yang dikenal.
  Map<String, StreamPosition> positions(StageState state, Iterable<String> liveSourceIds) {
    final result = <String, StreamPosition>{
      for (final id in liveSourceIds) id: StreamPosition.hidden,
    };

    // Preview dulu, nanti ditimpa posisi program yang lebih tinggi.
    for (final slot in state.preview.slots) {
      final id = slot.sourceId;
      if (id != null && result.containsKey(id)) result[id] = StreamPosition.preview;
    }

    final layout = layoutById(state.program.layoutId) ?? builtInLayouts[defaultLayoutId]!;
    final mainIndex = _mainSlotIndex(layout);
    for (final slot in state.program.slots) {
      final id = slot.sourceId;
      if (id == null || !result.containsKey(id)) continue;
      final pos = slot.index == mainIndex ? StreamPosition.mainProgram : StreamPosition.smallProgram;
      final current = result[id]!;
      if (current == StreamPosition.mainProgram) continue;
      result[id] = pos;
    }
    return result;
  }

  /// Slot utama = index 0, kecuali ada slot lain yang lebih luas.
  int _mainSlotIndex(StageLayout layout) {
    if (layout.slots.isEmpty) return 0;
    var best = 0;
    var bestArea = layout.slots.first.w * layout.slots.first.h;
    for (var i = 1; i < layout.slots.length; i++) {
      final area = layout.slots[i].w * layout.slots[i].h;
      if (area > bestArea + 1e-9) {
        best = i;
        bestArea = area;
      }
    }
    return best;
  }

  /// Lebar relatif slot program tempat [sourceId] tampil (terbesar).
  double _programWidth(StageState state, String sourceId) {
    final layout = layoutById(state.program.layoutId) ?? builtInLayouts[defaultLayoutId]!;
    var w = 0.0;
    for (final slot in state.program.slots) {
      if (slot.sourceId != sourceId) continue;
      if (slot.index < layout.slots.length && layout.slots[slot.index].w > w) {
        w = layout.slots[slot.index].w;
      }
    }
    return w;
  }

  /// Rencana profil untuk semua sumber live, sudah dalam batas [budgetKbps].
  Map<String, QualityAssignment> plan({
    required StageState state,
    required Iterable<String> liveSourceIds,
    required int budgetKbps,
    bool pauseHidden = false,
    Map<String, QualityProfile> networkCap = const {},
  }) {
    final pos = positions(state, liveSourceIds);
    final out = <String, QualityAssignment>{};
    for (final e in pos.entries) {
      var profile = switch (e.value) {
        StreamPosition.mainProgram => QualityProfile.high,
        StreamPosition.smallProgram => _programWidth(state, e.key) >= mediumWidthThreshold
            ? QualityProfile.medium
            : QualityProfile.low,
        StreamPosition.preview => QualityProfile.low,
        StreamPosition.hidden => QualityProfile.low,
      };
      // Penurunan karena jaringan buruk (docs/06: Adaptasi).
      final cap = networkCap[e.key];
      if (cap != null && cap.index < profile.index) profile = cap;
      out[e.key] = QualityAssignment(
        sourceId: e.key,
        position: e.value,
        profile: profile,
        paused: pauseHidden && e.value == StreamPosition.hidden,
      );
    }
    return _fitBudget(out, budgetKbps);
  }

  /// Turunkan satu tingkat berulang, mulai dari posisi terendah, sampai
  /// total bitrate ≤ budget atau semua sudah `low`.
  Map<String, QualityAssignment> _fitBudget(
      Map<String, QualityAssignment> plan, int budgetKbps) {
    final result = {...plan};
    int total() => result.values.fold(0, (sum, a) => sum + a.kbps);
    const order = [
      StreamPosition.hidden,
      StreamPosition.preview,
      StreamPosition.smallProgram,
      StreamPosition.mainProgram,
    ];
    var changed = true;
    while (total() > budgetKbps && changed) {
      changed = false;
      for (final position in order) {
        final candidates = result.values
            .where((a) => a.position == position && !a.paused && a.profile != QualityProfile.low)
            .toList()
          ..sort((a, b) => a.sourceId.compareTo(b.sourceId));
        if (candidates.isEmpty) continue;
        final a = candidates.first;
        result[a.sourceId] = QualityAssignment(
          sourceId: a.sourceId,
          position: a.position,
          profile: QualityProfile.values[a.profile.index - 1],
        );
        changed = true;
        break;
      }
    }
    return result;
  }
}

/// Mencatat profil terakhir yang dikirim dan menahan kenaikan profil 5 s
/// setelah penurunan terakhir (hysteresis, docs/06).
class QualityHysteresis {
  QualityHysteresis({this.holdUp = const Duration(seconds: 5)});

  final Duration holdUp;
  final Map<String, QualityAssignment> _sent = {};
  final Map<String, DateTime> _lastDown = {};

  /// Assignment yang perlu dikirim sekarang (berubah dan tidak tertahan).
  List<QualityAssignment> diff(Map<String, QualityAssignment> plan, DateTime now) {
    final out = <QualityAssignment>[];
    for (final a in plan.values) {
      final prev = _sent[a.sourceId];
      if (prev == a) continue;
      final goingUp = prev != null && (a.profile.index > prev.profile.index || (prev.paused && !a.paused));
      if (goingUp) {
        final down = _lastDown[a.sourceId];
        if (down != null && now.difference(down) < holdUp) continue;
      }
      if (prev != null && (a.profile.index < prev.profile.index || (a.paused && !prev.paused))) {
        _lastDown[a.sourceId] = now;
      }
      _sent[a.sourceId] = a;
      out.add(a);
    }
    _sent.removeWhere((id, _) => !plan.containsKey(id));
    _lastDown.removeWhere((id, _) => !plan.containsKey(id));
    return out;
  }

  void forget(String sourceId) {
    _sent.remove(sourceId);
    _lastDown.remove(sourceId);
  }
}
