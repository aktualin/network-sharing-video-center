import 'package:flutter_test/flutter_test.dart';
import 'package:media_remote/features/webrtc/reconnect_policy.dart';

void main() {
  test('disconnected menunggu 3 s, lalu ICE restart bila belum pulih', () {
    final p = ReconnectPolicy();
    expect(p.onIceStatus(IceStatus.disconnected), ReconnectAction.waitGrace);
    // Event disconnected kedua tidak membuat timer baru.
    expect(p.onIceStatus(IceStatus.disconnected), ReconnectAction.none);
    expect(p.onGraceElapsed(), ReconnectAction.restartIce);
    expect(p.iceRestarts, 1);
  });

  test('pulih sebelum masa tunggu habis → tidak restart', () {
    final p = ReconnectPolicy();
    p.onIceStatus(IceStatus.disconnected);
    p.onIceStatus(IceStatus.connected);
    expect(p.onGraceElapsed(), ReconnectAction.none);
  });

  test('failed: 3× ICE restart, lalu buat PC baru, lalu menyerah', () {
    final p = ReconnectPolicy();
    for (var i = 0; i < 3; i++) {
      expect(p.onIceStatus(IceStatus.failed), ReconnectAction.restartIce);
    }
    expect(p.onIceStatus(IceStatus.failed), ReconnectAction.recreatePeer);
    p.onPeerRecreated();
    // Setelah PC baru, ICE restart dihitung ulang.
    expect(p.onIceStatus(IceStatus.failed), ReconnectAction.restartIce);

    final q = ReconnectPolicy(maxIceRestarts: 0, maxRecreates: 1);
    expect(q.onIceStatus(IceStatus.failed), ReconnectAction.recreatePeer);
    expect(q.onIceStatus(IceStatus.failed), ReconnectAction.giveUp);
  });

  test('connected mereset semua hitungan', () {
    final p = ReconnectPolicy();
    p.onIceStatus(IceStatus.failed);
    p.onIceStatus(IceStatus.failed);
    p.onIceStatus(IceStatus.connected);
    expect(p.iceRestarts, 0);
    expect(p.recreates, 0);
  });

  test('config_update iceRestart selalu restart tanpa menghitung kegagalan', () {
    final p = ReconnectPolicy();
    expect(p.onConfigChanged(), ReconnectAction.restartIce);
    expect(p.iceRestarts, 0);
  });
}
