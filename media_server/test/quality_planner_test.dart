import 'package:flutter_test/flutter_test.dart';
import 'package:media_server/core/protocol/protocol.dart';
import 'package:media_server/features/stage/stage_state.dart';
import 'package:media_server/features/webrtc/quality_manager.dart';
import 'package:media_server/features/webrtc/quality_planner.dart';

StageBus bus(String layoutId, List<String?> ids) => StageBus(
      layoutId: layoutId,
      slots: [for (final (i, id) in ids.indexed) Slot(index: i, sourceId: id)],
    );

void main() {
  const planner = QualityPlanner();

  test('posisi: main program, small program, preview, hidden', () {
    final state = StageState(
      program: bus('pip1', ['a:1', 'b:1']),
      preview: bus('single', ['c:1']),
    );
    final pos = planner.positions(state, ['a:1', 'b:1', 'c:1', 'd:1']);
    expect(pos['a:1'], StreamPosition.mainProgram);
    expect(pos['b:1'], StreamPosition.smallProgram);
    expect(pos['c:1'], StreamPosition.preview);
    expect(pos['d:1'], StreamPosition.hidden);
  });

  test('profil awal: main high, small lebar medium, small kecil low', () {
    final sideBySide = planner.plan(
      state: StageState(program: bus('side_by_side', ['a:1', 'b:1'])),
      liveSourceIds: ['a:1', 'b:1'],
      budgetKbps: 100000,
    );
    expect(sideBySide['a:1']!.profile, QualityProfile.high);
    // Slot kanan side-by-side lebarnya ~50% → medium.
    expect(sideBySide['b:1']!.profile, QualityProfile.medium);

    final pip = planner.plan(
      state: StageState(program: bus('pip1', ['a:1', 'b:1'])),
      liveSourceIds: ['a:1', 'b:1'],
      budgetKbps: 100000,
    );
    expect(pip['b:1']!.profile, QualityProfile.low);
  });

  test('budget: turunkan hidden/preview dulu, main paling akhir', () {
    final state = StageState(
      program: bus('side_by_side', ['a:1', 'b:1']),
      preview: bus('single', ['c:1']),
    );
    // high 3500 + medium 1500 + low 600 = 5600. Budget 4000 → turunkan small dulu.
    final p = planner.plan(state: state, liveSourceIds: ['a:1', 'b:1', 'c:1'], budgetKbps: 4000);
    final total = p.values.fold<int>(0, (s, a) => s + a.kbps);
    expect(total, lessThanOrEqualTo(4000));
    expect(p['b:1']!.profile, QualityProfile.low);
    expect(p['a:1']!.profile.index, greaterThan(QualityProfile.low.index));
  });

  test('budget sangat kecil: semua low, tidak di bawah low', () {
    final state = StageState(program: bus('grid2x2', ['a:1', 'b:1', 'c:1', 'd:1']));
    final p = planner.plan(
        state: state, liveSourceIds: ['a:1', 'b:1', 'c:1', 'd:1'], budgetKbps: 100);
    expect(p.values.every((a) => a.profile == QualityProfile.low), isTrue);
  });

  test('pauseHidden: stream tak tampil 1 fps 100 kbps', () {
    final p = planner.plan(
      state: StageState(program: bus('single', ['a:1'])),
      liveSourceIds: ['a:1', 'z:1'],
      budgetKbps: 25000,
      pauseHidden: true,
    );
    expect(p['z:1']!.paused, isTrue);
    expect(p['z:1']!.fps, 1);
    expect(p['z:1']!.kbps, 100);
    expect(p['a:1']!.paused, isFalse);
  });

  test('network cap menurunkan profil stream bermasalah', () {
    final p = planner.plan(
      state: StageState(program: bus('single', ['a:1'])),
      liveSourceIds: ['a:1'],
      budgetKbps: 25000,
      networkCap: {'a:1': QualityProfile.medium},
    );
    expect(p['a:1']!.profile, QualityProfile.medium);
  });

  test('hysteresis: hanya kirim bila berubah, kenaikan ditahan 5 s', () {
    final h = QualityHysteresis();
    final t0 = DateTime(2026, 1, 1, 10);
    QualityAssignment a(QualityProfile p) =>
        QualityAssignment(sourceId: 'a:1', position: StreamPosition.mainProgram, profile: p);

    expect(h.diff({'a:1': a(QualityProfile.high)}, t0).length, 1);
    expect(h.diff({'a:1': a(QualityProfile.high)}, t0), isEmpty);

    // Turun → dikirim langsung.
    expect(h.diff({'a:1': a(QualityProfile.low)}, t0.add(const Duration(seconds: 1))).length, 1);
    // Naik 2 s kemudian → ditahan.
    expect(h.diff({'a:1': a(QualityProfile.high)}, t0.add(const Duration(seconds: 3))), isEmpty);
    // Setelah 5 s → dikirim.
    expect(h.diff({'a:1': a(QualityProfile.high)}, t0.add(const Duration(seconds: 7))).length, 1);
  });

  test('scaleDown relatif 1080p', () {
    const a = QualityAssignment(
        sourceId: 'x', position: StreamPosition.hidden, profile: QualityProfile.low);
    expect(a.scaleDown, closeTo(2.25, 0.001));
  });

  test('adaptasi jaringan: loss > 5% tiga kali turun, pulih setelah 10 sampel baik', () {
    final n = NetworkAdaptation();
    expect(n.sample('hp', lossPct: 8, current: QualityProfile.high), isFalse);
    expect(n.sample('hp', lossPct: 8, current: QualityProfile.high), isFalse);
    expect(n.sample('hp', lossPct: 8, current: QualityProfile.high), isTrue);
    expect(n.caps['hp'], QualityProfile.medium);

    for (var i = 0; i < 9; i++) {
      expect(n.sample('hp', lossPct: 0.2, rttMs: 20), isFalse);
    }
    expect(n.sample('hp', lossPct: 0.2, rttMs: 20), isTrue);
    expect(n.caps.containsKey('hp'), isFalse);
  });

  test('adaptasi jaringan tidak turun di bawah low', () {
    final n = NetworkAdaptation();
    for (var i = 0; i < 3; i++) {
      n.sample('hp', lossPct: 20, current: QualityProfile.low);
    }
    expect(n.caps.containsKey('hp'), isFalse);
  });
}
