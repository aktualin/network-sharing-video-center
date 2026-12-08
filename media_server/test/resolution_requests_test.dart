import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:media_server/core/protocol/protocol.dart';
import 'package:media_server/features/webrtc/resolution_requests.dart';

import 'helpers.dart';

void main() {
  group('ResolutionRequests — batas profil per perangkat', () {
    late ProviderContainer c;
    late Directory dir;

    setUp(() async {
      final (cc, d) = await testContainer();
      c = cc;
      dir = d;
    });

    tearDown(() async {
      await disposeTestContainer(c);
      await dir.delete(recursive: true);
    });

    test('tanpa permintaan, tidak ada batas profil', () {
      final rr = c.read(resolutionRequestsProvider);
      expect(rr.requests, isEmpty);
      expect(rr.profileCap('dev-1'), isNull);
    });

    test('p480 membatasi profil ke low', () async {
      final rr = c.read(resolutionRequestsProvider);
      await rr.apply('dev-1', ResolutionPreset.p480);
      expect(rr.requests['dev-1'], ResolutionPreset.p480);
      expect(rr.profileCap('dev-1'), QualityProfile.low);
    });

    test('p720 membatasi profil ke medium', () async {
      final rr = c.read(resolutionRequestsProvider);
      await rr.apply('dev-1', ResolutionPreset.p720);
      expect(rr.profileCap('dev-1'), QualityProfile.medium);
    });

    test('p1080 tidak membatasi profil (HP mampu 1080p)', () async {
      final rr = c.read(resolutionRequestsProvider);
      await rr.apply('dev-1', ResolutionPreset.p1080);
      expect(rr.profileCap('dev-1'), isNull);
    });

    test('auto tidak membatasi profil — server yang memutuskan', () async {
      final rr = c.read(resolutionRequestsProvider);
      await rr.apply('dev-1', ResolutionPreset.auto);
      expect(rr.profileCap('dev-1'), isNull);
    });

    test('mengubah preset memperbarui batas', () async {
      final rr = c.read(resolutionRequestsProvider);
      await rr.apply('dev-1', ResolutionPreset.p480);
      expect(rr.profileCap('dev-1'), QualityProfile.low);
      await rr.apply('dev-1', ResolutionPreset.p1080);
      expect(rr.profileCap('dev-1'), isNull);
    });

    test('permintaan per perangkat terpisah', () async {
      final rr = c.read(resolutionRequestsProvider);
      await rr.apply('dev-1', ResolutionPreset.p480);
      await rr.apply('dev-2', ResolutionPreset.p720);
      expect(rr.profileCap('dev-1'), QualityProfile.low);
      expect(rr.profileCap('dev-2'), QualityProfile.medium);
      expect(rr.profileCap('dev-3'), isNull);
    });

    test('forget() menghapus permintaan perangkat', () async {
      final rr = c.read(resolutionRequestsProvider);
      await rr.apply('dev-1', ResolutionPreset.p480);
      rr.forget('dev-1');
      expect(rr.requests.containsKey('dev-1'), false);
      expect(rr.profileCap('dev-1'), isNull);
    });
  });
}
