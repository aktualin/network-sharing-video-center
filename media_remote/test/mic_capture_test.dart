/// Uji keputusan capture mikrofon saat berbagi layar.
///
/// Modul `mic_capture.dart` memisahkan *keputusan* dari *eksekusi*
/// (`getUserMedia`), jadi aturan "HP harus capture mic terpisah lalu
/// menggabungkannya ke stream layar" bisa diuji tanpa perangkat nyata.
///
/// Yang TIDAK bisa diuji di sini (butuh HP + server sungguhan):
/// - track mic benar-benar tere-encode dan terdengar di server,
/// - Track audio benar-benar sampai ke PC server.
library;

import 'package:flutter_test/flutter_test.dart';
import 'package:media_remote/features/webrtc/mic_capture.dart';

void main() {
  group('planMicCapture', () {
    test('tanpa mic diminta & stream kosong → skip', () {
      expect(
        planMicCapture(wantMic: false, existingAudioTracks: 0),
        MicCapturePlan.skip,
      );
    });

    test('mic diminta & stream video-only → captureAndAttach', () {
      // Ini kasus Android saat share layar: `getDisplayMedia` tidak pernah
      // mengembalikan track audio, jadi mic harus dicapture terpisah.
      expect(
        planMicCapture(wantMic: true, existingAudioTracks: 0),
        MicCapturePlan.captureAndAttach,
      );
    });

    test('mic diminta & stream sudah punya track audio → alreadyHasAudio', () {
      expect(
        planMicCapture(wantMic: true, existingAudioTracks: 1),
        MicCapturePlan.alreadyHasAudio,
      );
    });

    test(
      'mic tidak diminta tapi stream punya track audio → alreadyHasAudio',
      () {
        // Track yang sudah ada tidak dibuang.
        expect(
          planMicCapture(wantMic: false, existingAudioTracks: 2),
          MicCapturePlan.alreadyHasAudio,
        );
      },
    );

    test('tidak pernah capture mic dua kali untuk stream yang sama', () {
      // Setelah track digabung, jumlah track audio naik → rencana berikutnya
      // adalah `alreadyHasAudio`, bukan capture lagi.
      var tracks = 0;
      var captures = 0;
      for (var i = 0; i < 3; i++) {
        final plan = planMicCapture(wantMic: true, existingAudioTracks: tracks);
        if (plan == MicCapturePlan.captureAndAttach) {
          captures++;
          tracks++;
        }
      }
      expect(captures, 1);
      expect(tracks, 1);
    });
  });

  group('describeMicCapturePlan', () {
    test('setiap rencana punya keterangan', () {
      for (final plan in MicCapturePlan.values) {
        expect(describeMicCapturePlan(plan), isNotEmpty);
      }
    });

    test('rencana capture menjelaskan penggabungan track', () {
      expect(
        describeMicCapturePlan(MicCapturePlan.captureAndAttach),
        contains('digabung'),
      );
    });
  });
}
