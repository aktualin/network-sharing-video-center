import 'package:flutter_test/flutter_test.dart';
import 'package:media_server/features/devices/device_registry.dart';

/// Uji sebaran ping ke banyak PC (Stage 6).
///
/// Tujuannya: 100 PC tidak boleh diping serempak di detik yang sama.
void main() {
  group('DeviceRegistry.pingSlot', () {
    test('slot deterministik untuk id yang sama', () {
      expect(
        DeviceRegistry.pingSlot('hp-abc', DeviceRegistry.pingSlots),
        DeviceRegistry.pingSlot('hp-abc', DeviceRegistry.pingSlots),
      );
    });

    test('slot selalu di rentang yang valid', () {
      for (var i = 0; i < 200; i++) {
        final slot = DeviceRegistry.pingSlot(
          'dev-$i',
          DeviceRegistry.pingSlots,
        );
        expect(slot, inInclusiveRange(0, DeviceRegistry.pingSlots - 1));
      }
    });

    test('slots <= 1 selalu mengembalikan 0', () {
      expect(DeviceRegistry.pingSlot('apapun', 1), 0);
      expect(DeviceRegistry.pingSlot('apapun', 0), 0);
    });

    test('100 device tersebar ke semua slot (tidak ada slot kosong)', () {
      final counts = List<int>.filled(DeviceRegistry.pingSlots, 0);
      for (var i = 0; i < 100; i++) {
        counts[DeviceRegistry.pingSlot('dev-$i', DeviceRegistry.pingSlots)]++;
      }
      for (final c in counts) {
        expect(c, greaterThan(0), reason: 'slot kosong — ada PC yang menumpuk');
      }
      // Sebarannya cukup merata: tak ada slot lebih dari 2× rata-rata.
      final avg = 100 / DeviceRegistry.pingSlots;
      for (final c in counts) {
        expect(c, lessThan(avg * 2));
      }
    });
  });

  group('DeviceRegistry.isPingTurn', () {
    test('setiap device diping tepat sekali per putaran slot', () {
      const slots = DeviceRegistry.pingSlots;
      final turns = <String, int>{};
      for (var slot = 0; slot < slots; slot++) {
        for (var i = 0; i < 100; i++) {
          final id = 'dev-$i';
          if (DeviceRegistry.isPingTurn(id, slot, slots)) {
            turns[id] = (turns[id] ?? 0) + 1;
          }
        }
      }
      expect(turns.length, 100);
      for (final entry in turns.entries) {
        expect(
          entry.value,
          1,
          reason: '${entry.key} diping >/< 1× per putaran',
        );
      }
    });

    test('slot di luar rentang dilipat modulo', () {
      expect(
        DeviceRegistry.isPingTurn(
          'dev-1',
          DeviceRegistry.pingSlots,
          DeviceRegistry.pingSlots,
        ),
        DeviceRegistry.isPingTurn('dev-1', 0, DeviceRegistry.pingSlots),
      );
    });
  });

  test('pingTick dan pingSlots konsisten dengan pingInterval', () {
    // 4 slot × 500 ms = 2 s = satu interval ping.
    expect(
      DeviceRegistry.pingSlots * DeviceRegistry.pingTick.inMilliseconds,
      DeviceRegistry.pingInterval.inMilliseconds,
    );
  });
}
