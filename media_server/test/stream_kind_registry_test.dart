import 'package:flutter_test/flutter_test.dart';
import 'package:media_server/core/protocol/protocol.dart';
import 'package:media_server/features/webrtc/stream_kind_registry.dart';

void main() {
  group('StreamKindRegistry', () {
    test('jenis yang tiba sebelum offer tetap terbaca', () {
      final reg = StreamKindRegistry();
      // Urutan nyata di wire: stream_started -> offer (sesi dibuat saat offer).
      reg.record('dev1', 's1', StreamKind.screen);
      expect(reg.kindOf('dev1', 's1'), StreamKind.screen);
    });

    test('sumber tanpa jenis memakai fallback camera', () {
      final reg = StreamKindRegistry();
      expect(reg.kindOf('dev1', 's1'), StreamKind.camera);
      expect(
        reg.kindOf('dev1', 's1', fallback: StreamKind.screen),
        StreamKind.screen,
      );
      expect(reg.has('dev1', 's1'), isFalse);
    });

    test('jenis per sumber tidak saling menimpa', () {
      final reg = StreamKindRegistry();
      reg.record('dev1', 's1', StreamKind.screen);
      reg.record('dev1', 's2', StreamKind.camera);
      reg.record('dev2', 's1', StreamKind.camera);
      expect(reg.kindOf('dev1', 's1'), StreamKind.screen);
      expect(reg.kindOf('dev1', 's2'), StreamKind.camera);
      expect(reg.kindOf('dev2', 's1'), StreamKind.camera);
    });

    test('stop stream menghapus jenisnya', () {
      final reg = StreamKindRegistry();
      reg.record('dev1', 's1', StreamKind.screen);
      reg.remove('dev1', 's1');
      expect(reg.has('dev1', 's1'), isFalse);
    });

    test('putus perangkat menghapus semua jenisnya', () {
      final reg = StreamKindRegistry();
      reg.record('dev1', 's1', StreamKind.screen);
      reg.record('dev1', 's2', StreamKind.camera);
      reg.record('dev2', 's1', StreamKind.camera);
      reg.removeDevice('dev1');
      expect(reg.has('dev1', 's1'), isFalse);
      expect(reg.has('dev1', 's2'), isFalse);
      expect(reg.kindOf('dev2', 's1'), StreamKind.camera);
    });
  });
}
