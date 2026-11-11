/// Uji **pacing** fan-out chunked secara deterministik — tanpa WebRTC native.
///
/// Yang diuji adalah `RelayChunkPump`, modul yang **dipakai produksi** oleh
/// `RelayManager` (lihat `lib/features/relay/relay_manager.dart`). Jadi
/// jeda antar chunk, ukuran chunk, urutan, dan penanganan kegagalan yang
/// diuji di sini adalah perilaku yang benar-benar dipakai di server.
///
/// Waktu pakai `fakeAsync` supaya tidak ada ketergantungan pada kecepatan
/// mesin — tidak perlu menjalankan aplikasi.
library;

import 'package:fake_async/fake_async.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:media_server/features/relay/relay_fanout.dart';

void main() {
  group('RelayChunkPump — pacing', () {
    test('melayani anak per chunk sesuai chunkSize', () {
      fakeAsync((async) {
        final children = List.generate(10, (i) => 'anak-$i');
        final chunks = <List<String>>[];
        late final RelayChunkPump pump;
        pump = RelayChunkPump(
          policy: const RelayFanoutPolicy(
            chunkSize: 4,
            chunkInterval: Duration(milliseconds: 500),
          ),
          desiredProvider: () => children,
          onChunk: (chunk) async {
            chunks.add(chunk);
            for (final id in chunk) {
              pump.fanout.markAdmitted(id);
            }
          },
        );

        pump.pump();
        async.flushMicrotasks();
        expect(chunks.length, 1);
        expect(chunks.first.length, 4);

        async.elapse(const Duration(milliseconds: 500));
        async.flushMicrotasks();
        expect(chunks.length, 2);

        async.elapse(const Duration(milliseconds: 500));
        async.flushMicrotasks();
        expect(chunks.length, 3);
        expect(chunks[2].length, 2, reason: 'chunk terakhir boleh lebih kecil');

        // Semua anak terlayani tepat sekali, urutan dipertahankan.
        final served = chunks.expand((c) => c).toList();
        expect(served, children);
        expect(served.toSet().length, children.length);
        expect(pump.isComplete, isTrue);
        expect(pump.hasScheduledChunk, isFalse);
      });
    });

    test('jeda antar chunk = chunkInterval', () {
      fakeAsync((async) {
        final children = List.generate(6, (i) => 'anak-$i');
        final times = <Duration>[];
        late final RelayChunkPump pump;
        pump = RelayChunkPump(
          policy: const RelayFanoutPolicy(
            chunkSize: 2,
            chunkInterval: Duration(milliseconds: 500),
          ),
          desiredProvider: () => children,
          onChunk: (chunk) async {
            times.add(async.elapsed);
            for (final id in chunk) {
              pump.fanout.markAdmitted(id);
            }
          },
        );

        pump.pump();
        async.flushMicrotasks();
        async.elapse(const Duration(milliseconds: 500));
        async.flushMicrotasks();
        async.elapse(const Duration(milliseconds: 500));
        async.flushMicrotasks();

        expect(times.length, 3);
        expect(times[0], Duration.zero);
        expect(times[1] - times[0], const Duration(milliseconds: 500));
        expect(times[2] - times[1], const Duration(milliseconds: 500));
      });
    });

    test('chunk tidak dilayani sebelum jeda berakhir', () {
      fakeAsync((async) {
        final children = List.generate(4, (i) => 'anak-$i');
        var chunks = 0;
        late final RelayChunkPump pump;
        pump = RelayChunkPump(
          policy: const RelayFanoutPolicy(
            chunkSize: 2,
            chunkInterval: Duration(milliseconds: 500),
          ),
          desiredProvider: () => children,
          onChunk: (chunk) async {
            chunks++;
            for (final id in chunk) {
              pump.fanout.markAdmitted(id);
            }
          },
        );

        pump.pump();
        async.flushMicrotasks();
        expect(chunks, 1);

        // 499 ms belum cukup.
        async.elapse(const Duration(milliseconds: 499));
        async.flushMicrotasks();
        expect(chunks, 1);

        async.elapse(const Duration(milliseconds: 1));
        async.flushMicrotasks();
        expect(chunks, 2);
      });
    });

    test('anak yang gagal tidak diantrekan ulang', () {
      fakeAsync((async) {
        final children = List.generate(3, (i) => 'anak-$i');
        final chunks = <List<String>>[];
        late final RelayChunkPump pump;
        pump = RelayChunkPump(
          policy: const RelayFanoutPolicy(
            chunkSize: 3,
            chunkInterval: Duration(milliseconds: 500),
          ),
          desiredProvider: () => children,
          onChunk: (chunk) async {
            chunks.add(chunk);
            for (final id in chunk) {
              if (id == 'anak-1') {
                pump.fanout.markFailed(id);
              } else {
                pump.fanout.markAdmitted(id);
              }
            }
          },
        );

        pump.pump();
        async.flushMicrotasks();
        async.elapse(const Duration(milliseconds: 500));
        async.flushMicrotasks();

        final served = chunks.expand((c) => c).toList();
        expect(served.where((id) => id == 'anak-1').length, 1);
        expect(pump.fanout.failed, contains('anak-1'));
      });
    });

    test('daftar anak di-refresh tiap chunk (topologi berubah)', () {
      fakeAsync((async) {
        final children = <String>['a', 'b'];
        final chunks = <List<String>>[];
        late final RelayChunkPump pump;
        pump = RelayChunkPump(
          policy: const RelayFanoutPolicy(
            chunkSize: 2,
            chunkInterval: Duration(milliseconds: 500),
          ),
          desiredProvider: () => List<String>.from(children),
          onChunk: (chunk) async {
            chunks.add(chunk);
            for (final id in chunk) {
              pump.fanout.markAdmitted(id);
            }
          },
        );

        pump.pump();
        async.flushMicrotasks();
        expect(chunks.first, ['a', 'b']);

        // 'b' keluar, 'c' masuk — pemompa berikutnya harus menyesuaikan
        // (di server, perubahan topologi memicu sinkronisasi ulang).
        children
          ..remove('b')
          ..add('c');

        pump.pump();
        async.flushMicrotasks();
        expect(chunks[1], ['c']);
        expect(chunks[1], isNot(contains('b')));
      });
    });

    test('stop() membatalkan chunk berikutnya', () {
      fakeAsync((async) {
        final children = List.generate(4, (i) => 'anak-$i');
        var chunks = 0;
        late final RelayChunkPump pump;
        pump = RelayChunkPump(
          policy: const RelayFanoutPolicy(
            chunkSize: 2,
            chunkInterval: Duration(milliseconds: 500),
          ),
          desiredProvider: () => children,
          onChunk: (chunk) async {
            chunks++;
            for (final id in chunk) {
              pump.fanout.markAdmitted(id);
            }
          },
        );

        pump.pump();
        async.flushMicrotasks();
        expect(chunks, 1);

        pump.stop();
        async.elapse(const Duration(seconds: 5));
        async.flushMicrotasks();
        expect(chunks, 1);
        expect(pump.hasScheduledChunk, isFalse);
      });
    });

    test('reset() mengosongkan status antrean', () {
      fakeAsync((async) {
        final children = List.generate(4, (i) => 'anak-$i');
        late final RelayChunkPump pump;
        pump = RelayChunkPump(
          policy: const RelayFanoutPolicy(
            chunkSize: 2,
            chunkInterval: Duration(milliseconds: 500),
          ),
          desiredProvider: () => children,
          onChunk: (chunk) async {
            for (final id in chunk) {
              pump.fanout.markAdmitted(id);
            }
          },
        );

        pump.pump();
        async.flushMicrotasks();
        expect(pump.fanout.admitted.length, 2);

        pump.reset();
        expect(pump.fanout.admitted, isEmpty);
        expect(pump.fanout.state.chunksServed, 0);
        expect(pump.hasScheduledChunk, isFalse);
      });
    });

    test('20 anak → 5 chunk dengan ukuran rata (fan-out nyata)', () {
      fakeAsync((async) {
        final children = List.generate(20, (i) => 'anak-$i');
        final sizes = <int>[];
        late final RelayChunkPump pump;
        pump = RelayChunkPump(
          policy: const RelayFanoutPolicy(
            chunkSize: 4,
            chunkInterval: Duration(milliseconds: 500),
          ),
          desiredProvider: () => children,
          onChunk: (chunk) async {
            sizes.add(chunk.length);
            for (final id in chunk) {
              pump.fanout.markAdmitted(id);
            }
          },
        );

        pump.pump();
        async.flushMicrotasks();
        for (var i = 0; i < 4; i++) {
          async.elapse(const Duration(milliseconds: 500));
          async.flushMicrotasks();
        }

        expect(sizes, [4, 4, 4, 4, 4]);
        // 5 chunk @ 500 ms → total ramp 2,5 s (bukan 20 link sekaligus).
        expect(pump.isComplete, isTrue);
        expect(pump.fanout.admitted.length, 20);
      });
    });
  });
}
