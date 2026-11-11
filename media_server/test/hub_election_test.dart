import 'package:flutter_test/flutter_test.dart';
import 'package:media_server/features/relay/hub_election.dart';
import 'package:media_server/features/relay/relay_identity.dart';

/// Aturan failover hub (Stage 4) — murni, tanpa WebRTC/jaringan.
void main() {
  group('HubEndpoint.parse', () {
    test('host:port valid', () {
      final e = HubEndpoint.parse('192.168.1.10:45678');
      expect(e, isNotNull);
      expect(e!.host, '192.168.1.10');
      expect(e.port, 45678);
      expect(e.id, '192.168.1.10:45678');
    });

    test('hostname mDNS diterima', () {
      final e = HubEndpoint.parse(' pc-kantor.local:45678 ');
      expect(e?.host, 'pc-kantor.local');
      expect(e?.port, 45678);
    });

    test('bentuk tidak valid ditolak', () {
      for (final raw in [
        null,
        '',
        '   ',
        'host',
        'host:',
        ':45678',
        'host:0',
        'host:70000',
        'http://host:45678',
        r'host\name:45678',
        'host name:45678',
        // IPv6 tidak didukung (sama seperti serverId di seluruh kode).
        '::1:45678',
      ]) {
        expect(HubEndpoint.parse(raw), isNull, reason: '$raw');
      }
    });
  });

  group('HubEndpoint.normalize', () {
    test('huruf kecil dan .local dibuang, port dipertahankan', () {
      expect(HubEndpoint.normalize('PC-Kantor.LOCAL:45678'), 'pc-kantor:45678');
      expect(HubEndpoint.normalize('192.168.1.10:45678'), '192.168.1.10:45678');
    });

    test('tanpa port tetap dinormalisasi', () {
      expect(HubEndpoint.normalize('PC-Kantor.local'), 'pc-kantor');
      expect(HubEndpoint.normalize('PC-Kantor'), 'pc-kantor');
    });

    test('alias IP dan hostname tidak dianggap sama', () {
      expect(
        HubEndpoint.normalize('192.168.1.10:45678'),
        isNot(HubEndpoint.normalize('pc-kantor.local:45678')),
      );
    });
  });

  group('resolveHubConflict', () {
    test('tanpa kandidat → null', () {
      expect(resolveHubConflict(const []), isNull);
      expect(resolveHubConflict(['', '']), isNull);
    });

    test('id terkecil menang, urutan input tidak berpengaruh', () {
      expect(
        resolveHubConflict(['192.168.1.20:45678', '192.168.1.9:45678']),
        '192.168.1.20:45678',
      );
      expect(
        resolveHubConflict(['192.168.1.9:45678', '192.168.1.20:45678']),
        '192.168.1.20:45678',
      );
    });

    test('perbandingan string, bukan angka', () {
      // "10" < "9" secara leksikografis.
      expect(resolveHubConflict(['9:1', '10:1']), '10:1');
    });
  });

  group('hubConflict', () {
    test('id terkecil menang dan lawannya kalah', () {
      final p = hubConflict(
        current: '192.168.1.20:45678',
        candidate: '192.168.1.9:45678',
      );
      expect(p?.winner, '192.168.1.20:45678');
      expect(p?.loser, '192.168.1.9:45678');
    });

    test('urutan argumen tidak mengubah pemenang', () {
      final a = hubConflict(current: 'a:1', candidate: 'b:1');
      final b = hubConflict(current: 'b:1', candidate: 'a:1');
      expect(a?.winner, 'a:1');
      expect(b?.winner, 'a:1');
      expect(a?.loser, 'b:1');
      expect(b?.loser, 'b:1');
    });
  });

  group('HubHeartbeatMonitor', () {
    final t0 = DateTime.utc(2026, 11, 11, 10);

    test('belum ada heartbeat → tidak pernah kedaluwarsa', () {
      final m = HubHeartbeatMonitor();
      expect(m.hasSignal, isFalse);
      expect(m.expired(t0.add(const Duration(minutes: 5))), isFalse);
    });

    test('kedaluwarsa setelah 3 heartbeat hilang (1,5 s)', () {
      final m = HubHeartbeatMonitor();
      m.record(hubId: 'hub:1', seq: 1, at: t0);
      expect(m.expired(t0.add(const Duration(milliseconds: 499))), isFalse);
      expect(m.expired(t0.add(const Duration(milliseconds: 1499))), isFalse);
      expect(m.expired(t0.add(const Duration(milliseconds: 1500))), isTrue);
    });

    test('heartbeat berikutnya memperpanjang batas', () {
      final m = HubHeartbeatMonitor();
      m.record(hubId: 'hub:1', seq: 1, at: t0);
      m.record(
        hubId: 'hub:1',
        seq: 2,
        at: t0.add(const Duration(milliseconds: 500)),
      );
      expect(m.expired(t0.add(const Duration(milliseconds: 1900))), isFalse);
      expect(m.expired(t0.add(const Duration(milliseconds: 2000))), isTrue);
    });

    test('start() menghapus sampel hub lama', () {
      final m = HubHeartbeatMonitor();
      m.record(hubId: 'hub:1', seq: 4, at: t0);
      m.start('hub:2');
      expect(m.hasSignal, isFalse);
      expect(m.hubId, 'hub:2');
      expect(m.expired(t0.add(const Duration(minutes: 1))), isFalse);
    });

    test('reset() kembali ke kondisi awal', () {
      final m = HubHeartbeatMonitor();
      m.record(hubId: 'hub:1', seq: 1, at: t0);
      m.reset();
      expect(m.hasSignal, isFalse);
      expect(m.hubId, isNull);
      expect(m.expired(t0.add(const Duration(minutes: 1))), isFalse);
    });

    test('konstanta waktu konsisten dengan target < 3 s', () {
      expect(kHubHeartbeatInterval.inMilliseconds, 500);
      expect(kHubMissedHeartbeats, 3);
      expect(
        kHubHeartbeatTimeout.inMilliseconds,
        kHubHeartbeatInterval.inMilliseconds * kHubMissedHeartbeats,
      );
      expect(
        kHubWatchdogInterval.inMilliseconds,
        lessThan(kHubHeartbeatTimeout.inMilliseconds),
      );
      expect(kHubFailoverGraceMs, 0);
    });
  });

  group('failoverTarget', () {
    const connected = ['192.168.1.10:45678', '192.168.1.20:45678'];

    test('backup terhubung → dipromosikan', () {
      expect(
        failoverTarget(
          backupId: '192.168.1.20:45678',
          currentHubId: '192.168.1.10:45678',
          connected: connected,
        ),
        '192.168.1.20:45678',
      );
    });

    test('tanpa backup → null (mesh)', () {
      expect(
        failoverTarget(
          backupId: null,
          currentHubId: '192.168.1.10:45678',
          connected: connected,
        ),
        isNull,
      );
      expect(
        failoverTarget(
          backupId: '',
          currentHubId: '192.168.1.10:45678',
          connected: connected,
        ),
        isNull,
      );
    });

    test('backup = hub aktif → null', () {
      expect(
        failoverTarget(
          backupId: '192.168.1.10:45678',
          currentHubId: '192.168.1.10:45678',
          connected: connected,
        ),
        isNull,
      );
    });

    test('backup tidak terhubung → null (jangan kirim ke alamat mati)', () {
      expect(
        failoverTarget(
          backupId: '192.168.1.30:45678',
          currentHubId: '192.168.1.10:45678',
          connected: connected,
        ),
        isNull,
      );
    });
  });

  group('identitas PC sendiri', () {
    const selfIds = [
      '192.168.1.10:45678',
      'pc-kantor:45678',
      'pc-kantor.local:45678',
    ];

    test('isSelfHubId mengenali IP dan hostname', () {
      expect(isSelfHubId('192.168.1.10:45678', selfIds), isTrue);
      expect(isSelfHubId('PC-Kantor.local:45678', selfIds), isTrue);
      expect(isSelfHubId('pc-kantor:45678', selfIds), isTrue);
      expect(isSelfHubId('192.168.1.20:45678', selfIds), isFalse);
      // Port ikut dibandingkan: banyak PC memakai port default yang sama.
      expect(isSelfHubId('pc-kantor:45700', selfIds), isFalse);
    });

    test('announcedBackupId menolak backup kosong/tidak valid', () {
      expect(announcedBackupId(pinned: null, selfIds: selfIds), isNull);
      expect(announcedBackupId(pinned: '', selfIds: selfIds), isNull);
      expect(
        announcedBackupId(pinned: 'bukan-host-port', selfIds: selfIds),
        isNull,
      );
    });

    test('announcedBackupId menolak PC sendiri', () {
      expect(
        announcedBackupId(pinned: 'pc-kantor.local:45678', selfIds: selfIds),
        isNull,
      );
    });

    test('announcedBackupId meneruskan PC lain', () {
      expect(
        announcedBackupId(pinned: '192.168.1.20:45678', selfIds: selfIds),
        '192.168.1.20:45678',
      );
    });

    test('nodeIdsFor menyertakan bentuk IP dan hostname', () {
      expect(
        nodeIdsFor(ip: '192.168.1.10', hostname: 'pc-kantor', port: 45678),
        {'192.168.1.10:45678', 'pc-kantor:45678', 'pc-kantor.local:45678'},
      );
    });
  });
}
