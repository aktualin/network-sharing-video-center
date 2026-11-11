import 'package:flutter_test/flutter_test.dart';
import 'package:media_remote/core/protocol/protocol.dart';
import 'package:media_remote/features/webrtc/capture_sizing.dart';

/// Bukti bahwa preset resolusi di HP benar-benar mengubah parameter yang
/// dikirim ke capture (bukan hanya label di UI).
void main() {
  group('videoConstraints — parameter yang dikirim ke capture', () {
    test('preset 480p menghasilkan ideal 640x480', () {
      final c = videoConstraints(
        width: adaptiveWidth(1, ResolutionPreset.p480),
        height: adaptiveHeight(1, ResolutionPreset.p480),
      );
      expect(c['width'], {'ideal': 640});
      expect(c['height'], {'ideal': 480});
    });

    test('preset 720p menghasilkan ideal 1280x720', () {
      final c = videoConstraints(
        width: adaptiveWidth(1, ResolutionPreset.p720),
        height: adaptiveHeight(1, ResolutionPreset.p720),
      );
      expect(c['width'], {'ideal': 1280});
      expect(c['height'], {'ideal': 720});
    });

    test('preset 1080p menghasilkan ideal 1920x1080', () {
      final c = videoConstraints(
        width: adaptiveWidth(1, ResolutionPreset.p1080),
        height: adaptiveHeight(1, ResolutionPreset.p1080),
      );
      expect(c['width'], {'ideal': 1920});
      expect(c['height'], {'ideal': 1080});
    });

    test('ganti preset mengubah ideal width/height yang dikirim', () {
      final before = videoConstraints(
        width: adaptiveWidth(1, ResolutionPreset.p480),
        height: adaptiveHeight(1, ResolutionPreset.p480),
      );
      final after = videoConstraints(
        width: adaptiveWidth(1, ResolutionPreset.p1080),
        height: adaptiveHeight(1, ResolutionPreset.p1080),
      );
      expect(before['width'], isNot(after['width']));
      expect(before['height'], isNot(after['height']));
    });

    test('facingMode hanya ikut kalau diberikan (kamera)', () {
      final plain = videoConstraints(width: 1280, height: 720);
      expect(plain.containsKey('facingMode'), isFalse);

      final camera = videoConstraints(
        width: 1280,
        height: 720,
        facingMode: 'environment',
      );
      expect(camera['facingMode'], 'environment');
    });

    test('frameRate default 30 dan bisa ditimpa', () {
      expect(videoConstraints(width: 640, height: 480)['frameRate'], {
        'ideal': 30,
      });
      expect(
        videoConstraints(width: 640, height: 480, frameRate: 15)['frameRate'],
        {'ideal': 15},
      );
    });
  });

  group('presetScaleDown — faktor encoder relatif 1080p', () {
    test('480p → 2.25, 720p → 1.5, 1080p → 1.0', () {
      expect(presetScaleDown(ResolutionPreset.p480), closeTo(2.25, 1e-9));
      expect(presetScaleDown(ResolutionPreset.p720), closeTo(1.5, 1e-9));
      expect(presetScaleDown(ResolutionPreset.p1080), 1.0);
    });

    test('auto tidak mengunci apa pun', () {
      expect(presetScaleDown(ResolutionPreset.auto), 1.0);
    });
  });

  group('CaptureScale — zoom output', () {
    test('100% tidak/downscale sama sekali', () {
      expect(CaptureScale.full.scaleDownBy, 1.0);
      expect(CaptureScale.full.label, '100%');
    });

    test('75% berarti turunkan 1/0.75', () {
      expect(CaptureScale.threeQuarter.scaleDownBy, closeTo(1.3333, 1e-3));
      expect(CaptureScale.threeQuarter.label, '75%');
    });

    test('50% berarti turunkan 2x', () {
      expect(CaptureScale.half.scaleDownBy, 2.0);
      expect(CaptureScale.half.label, '50%');
    });

    test('fromWire jatuh ke full untuk nilai aneh', () {
      expect(CaptureScale.fromWire('half'), CaptureScale.half);
      expect(CaptureScale.fromWire('ngawur'), CaptureScale.full);
      expect(CaptureScale.fromWire(null), CaptureScale.full);
    });
  });

  group('effectiveScaleDown — gabungan permintaan server dan user', () {
    test('yang lebih agresif menang', () {
      expect(effectiveScaleDown(serverScaleDown: 1.0, userScaleDown: 2.0), 2.0);
      expect(
        effectiveScaleDown(serverScaleDown: 2.25, userScaleDown: 1.0),
        2.25,
      );
    });

    test('hanya satu pihak yang minta → faktor itu yang dipakai', () {
      expect(effectiveScaleDown(serverScaleDown: 1.0, userScaleDown: 1.0), 1.0);
    });
  });

  group('serverScaleToCapture — terjemahan scaleDown server', () {
    test('capture 1080p: faktor server dipakai apa adanya', () {
      expect(
        serverScaleToCapture(serverScaleDown: 1.5, captureHeight: 1080),
        closeTo(1.5, 1e-9),
      );
    });

    test('capture 480p + server minta 720p → tidak di-downscale lagi', () {
      // Server: 1080/720 = 1.5 → target 720p. Capture sudah 480p → faktor 1.
      expect(
        serverScaleToCapture(serverScaleDown: 1.5, captureHeight: 480),
        1.0,
      );
    });

    test('capture 1080p + server minta 480p → 2.25', () {
      expect(
        serverScaleToCapture(serverScaleDown: 2.25, captureHeight: 1080),
        closeTo(2.25, 1e-9),
      );
    });

    test('capture 720p + server minta 480p → 1.5', () {
      // Target 480p, capture 720p → turunkan 1.5x.
      expect(
        serverScaleToCapture(serverScaleDown: 2.25, captureHeight: 720),
        closeTo(1.5, 1e-9),
      );
    });

    test('capture height null (mode layar) → faktor server apa adanya', () {
      expect(
        serverScaleToCapture(serverScaleDown: 1.5, captureHeight: null),
        1.5,
      );
    });

    test('tidak pernah menghasilkan faktor < 1 (encoder tak bisa upscale)', () {
      for (final h in [240, 480, 540, 720, 1080]) {
        for (final s in [1.0, 1.5, 2.25]) {
          expect(
            serverScaleToCapture(serverScaleDown: s, captureHeight: h),
            greaterThanOrEqualTo(1.0),
          );
        }
      }
    });
  });

  group('planCapture — rencana perubahan ukuran per mode', () {
    test('kamera: capture dibuka ulang pada ukuran preset', () {
      final plan = planCapture(
        kind: StreamKind.camera,
        preset: ResolutionPreset.p480,
        scale: CaptureScale.full,
        pcCount: 1,
      );
      expect(plan.reopenCapture, isTrue);
      expect(plan.captureWidth, 640);
      expect(plan.captureHeight, 480);
      expect(plan.encoderScaleDown, 1.0);
    });

    test('kamera: zoom user masuk ke encoder, capture tetap ukuran preset', () {
      final plan = planCapture(
        kind: StreamKind.camera,
        preset: ResolutionPreset.p1080,
        scale: CaptureScale.half,
        pcCount: 1,
      );
      expect(plan.captureWidth, 1920);
      expect(plan.captureHeight, 1080);
      expect(plan.encoderScaleDown, 2.0);
    });

    test('layar: capture tidak dibuka ulang (MediaProjection terkunci)', () {
      final plan = planCapture(
        kind: StreamKind.screen,
        preset: ResolutionPreset.p480,
        scale: CaptureScale.full,
        pcCount: 1,
      );
      expect(plan.reopenCapture, isFalse);
      expect(plan.captureWidth, isNull);
      // 1080/480 = 2.25
      expect(plan.encoderScaleDown, closeTo(2.25, 1e-9));
    });

    test('layar: preset dan zoom digabung', () {
      final plan = planCapture(
        kind: StreamKind.screen,
        preset: ResolutionPreset.p720,
        scale: CaptureScale.half,
        pcCount: 1,
      );
      // (1080/720) * 2 = 3.0
      expect(plan.encoderScaleDown, closeTo(3.0, 1e-9));
    });

    test('auto: ukuran menyesuaikan jumlah PC tujuan', () {
      final plan1 = planCapture(
        kind: StreamKind.camera,
        preset: ResolutionPreset.auto,
        scale: CaptureScale.full,
        pcCount: 1,
      );
      expect(plan1.captureWidth, 1280);
      expect(plan1.captureHeight, 720);

      final plan5 = planCapture(
        kind: StreamKind.camera,
        preset: ResolutionPreset.auto,
        scale: CaptureScale.full,
        pcCount: 5,
      );
      expect(plan5.captureWidth, 640);
      expect(plan5.captureHeight, 480);
    });

    test('semua mode: preset eksplisit mengabaikan jumlah PC', () {
      for (final kind in StreamKind.values) {
        final plan = planCapture(
          kind: kind,
          preset: ResolutionPreset.p1080,
          scale: CaptureScale.full,
          pcCount: 8,
        );
        if (kind == StreamKind.camera) {
          expect(plan.captureWidth, 1920);
          expect(plan.captureHeight, 1080);
        }
      }
    });
  });

  group('effectiveEncodeTargets — 1 encoder saat relay', () {
    test('relay aktif selalu 1, berapa pun PC terhubung', () {
      for (final n in [0, 1, 2, 5, 8, 50]) {
        expect(effectiveEncodeTargets(relayActive: true, pcCount: n), 1);
      }
    });

    test('tanpa relay memakai jumlah PC', () {
      expect(effectiveEncodeTargets(relayActive: false, pcCount: 0), 0);
      expect(effectiveEncodeTargets(relayActive: false, pcCount: 3), 3);
      expect(effectiveEncodeTargets(relayActive: false, pcCount: 8), 8);
    });

    test('jumlah negatif dijepit ke 0', () {
      expect(effectiveEncodeTargets(relayActive: false, pcCount: -2), 0);
    });

    test('preset auto tidak menurunkan resolusi saat relay (8 PC)', () {
      final plain = planCapture(
        kind: StreamKind.camera,
        preset: ResolutionPreset.auto,
        scale: CaptureScale.full,
        pcCount: effectiveEncodeTargets(relayActive: false, pcCount: 8),
      );
      final relayed = planCapture(
        kind: StreamKind.camera,
        preset: ResolutionPreset.auto,
        scale: CaptureScale.full,
        pcCount: effectiveEncodeTargets(relayActive: true, pcCount: 8),
      );
      expect(plain.captureWidth, 640);
      expect(relayed.captureWidth, 1280);
      expect(relayed.captureHeight, 720);
    });
  });
}
