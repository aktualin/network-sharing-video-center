import 'dart:convert';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:media_server/core/config/config_store.dart';
import 'package:media_server/core/network/server_service.dart';
import 'package:media_server/core/protocol/protocol.dart';
import 'package:media_server/features/pairing/pin_controller.dart';
import 'package:media_server/features/relay/relay_manager.dart';
import 'package:nsvc_shared/nsvc_shared.dart' show sha256Hex;
import 'package:web_socket_channel/web_socket_channel.dart';

import 'helpers.dart';

/// Klien WebSocket sederhana yang merekam semua pesan masuk.
class _Phone {
  _Phone(this.socket, this.deviceId);

  final WebSocketChannel socket;
  final String deviceId;
  final List<SignalMessage> messages = [];
  String token = '';

  List<SignalMessage> ofType(MessageType type) =>
      messages.where((m) => m.type == type).toList();

  /// Pesan `file_uploaded` yang beralamat ke PC (perintah tarik berantai).
  List<SignalMessage> get addressedFiles =>
      ofType(MessageType.fileUploaded)
          .where((m) => (m.str('to') ?? '').isNotEmpty)
          .toList();
}

/// Rantai upload Stage 5 diuji dengan server asli + WS asli + HTTP asli:
/// hub menerima satu upload, memverifikasi checksum, lalu menitipkan perintah
/// tarik ke HP pemilik setiap anak. Penarikan oleh PC sendiri tidak dijalankan
/// di sini (butuh PC kedua) — itu diuji `upload_chain_test.dart`.
void main() {
  group('rantai upload (hub asli)', () {
    late ProviderContainer c;
    late int port;

    setUp(() async {
      final (cc, _) = await testContainer();
      c = cc;
      c.read(pinProvider.notifier).set('1234');
      await c
          .read(configProvider.notifier)
          .mutate((cfg) => cfg.copyWith(relayHubEnabled: true));
      await c.read(serverServiceProvider).start(0);
      port = c.read(serverServiceProvider).boundPort!;
      await c.read(relayManagerProvider).start();
    });

    tearDown(() async {
      await c.read(relayManagerProvider).closeAll();
      await c.read(serverServiceProvider).stop();
      c.dispose();
    });

    Future<_Phone> connect(String deviceId) async {
      final ch = WebSocketChannel.connect(Uri.parse('ws://127.0.0.1:$port/ws'));
      final phone = _Phone(ch, deviceId);
      ch.sink.add(
        SignalMessage.hello(
          pin: '1234',
          deviceId: deviceId,
          name: deviceId,
          model: 'Test',
          osVersion: 'T',
          appVersion: '1',
        ).encode(),
      );

      final sub = ch.stream.listen((raw) {
        final m = SignalMessage.decode(raw as String);
        phone.messages.add(m);
        if (m.type == MessageType.helloAck) {
          phone.token = m.str('sessionToken') ?? '';
        }
        if (m.type == MessageType.ping && phone.token.isNotEmpty) {
          ch.sink.add(
            SignalMessage.pong(
              t: m.integer('t') ?? 0,
              replyTo: m.id,
            ).withToken(phone.token).encode(),
          );
        }
      });
      addTearDown(sub.cancel);

      for (var i = 0; i < 100 && phone.token.isEmpty; i++) {
        await Future<void>.delayed(const Duration(milliseconds: 20));
      }
      expect(phone.token, isNotEmpty, reason: 'tidak menerima hello_ack');
      return phone;
    }

    Future<void> waitFor(bool Function() condition, String what) async {
      final deadline = DateTime.now().add(const Duration(seconds: 5));
      while (!condition()) {
        if (DateTime.now().isAfter(deadline)) {
          fail('timeout menunggu $what');
        }
        await Future<void>.delayed(const Duration(milliseconds: 20));
      }
    }

    Future<({int status, Map<String, dynamic> body})> upload(
      _Phone phone,
      List<int> bytes, {
      required String checksum,
      required bool chain,
    }) async {
      final req =
          http.MultipartRequest(
              'POST',
              Uri.parse('http://127.0.0.1:$port/api/upload'),
            )
            ..headers['authorization'] = 'Bearer ${phone.token}'
            ..fields['checksum'] = checksum
            ..fields['chain'] = chain ? '1' : '0'
            ..files.add(
              http.MultipartFile.fromBytes(
                'file',
                bytes,
                filename: 'rantai.mp4',
              ),
            );
      final sent = await req.send();
      return (
        status: sent.statusCode,
        body: jsonDecode(
          await sent.stream.bytesToString(),
        ) as Map<String, dynamic>,
      );
    }

    test('hub dengan tree lengkap menerima satu upload lalu menitipkan '
        'perintah tarik ke HP', () async {
      const child1 = '10.9.9.1:45678';
      const child2 = '10.9.9.2:45678';
      final phone = await connect('device-a');

      // HP melaporkan PC lain yang bisa menjadi anak hub.
      phone.socket.sink.add(
        SignalMessage.topologyUpdate(
          hubId: 'hub',
          role: RelayRole.none,
          childIds: const [child1, child2],
          tier: 1,
          fanOutMax: 2,
        ).withToken(phone.token).encode(),
      );

      await waitFor(
        () => c.read(relayManagerProvider).canChainUpload,
        'hub menyatakan rantai siap',
      );

      // Hub mengumumkannya juga ke HP lewat `topology_update`.
      final hubRole = phone
          .ofType(MessageType.topologyUpdate)
          .where((m) => (m.str('to') ?? '').isEmpty)
          .where((m) => m.str('role') == 'hub')
          .last;
      expect(hubRole.payload['chainUpload'], isTrue);

      final bytes = List<int>.generate(4096, (i) => i % 251);
      final sum = sha256Hex(bytes);
      final res = await upload(phone, bytes, checksum: sum, chain: true);

      expect(res.status, 200);
      expect(res.body['chain'], isTrue);
      expect(res.body['childCount'], 2);
      expect(res.body['checksum'], sum);

      await waitFor(
        () => phone.addressedFiles.length == 2,
        'dua perintah tarik',
      );
      final addressed = phone.addressedFiles;
      expect(addressed.map((m) => m.str('to')).toSet(), {child1, child2});
      final hubId = hubRole.str('hubId');
      expect(hubId, isNotNull);
      for (final m in addressed) {
        expect(m.str('from'), hubId, reason: 'from = induk yang dihitung hub');
        expect(m.str('sourceHubId'), hubId);
        expect(m.str('checksum'), sum);
        expect(m.str('fileId'), res.body['fileId']);
        expect(m.str('pullToken'), isNotEmpty);
        expect(m.integer('size'), bytes.length);
      }

      // Token yang dititipkan benar-benar bisa dipakai menarik berkas.
      final token = addressed.first.str('pullToken')!;
      final fileId = res.body['fileId'] as String;
      final pulled = await http.get(
        Uri.parse('http://127.0.0.1:$port/api/files/$fileId'),
        headers: {'x-nsvc-pull-token': token, 'range': 'bytes=100-'},
      );
      expect(pulled.statusCode, 206);
      expect(pulled.bodyBytes, bytes.sublist(100));
    });

    test('tanpa anak, hub hanya broadcast dan HP harus mesh', () async {
      final phone = await connect('device-a');

      // Belum ada laporan kandidat: tree hanya berisi hub. HP tidak meminta
      // rantai karena `childIds` kosong (lihat `planUploadTargets`), tetapi
      // bila request datang hub tetap hanya broadcast.
      await waitFor(
        () => phone
            .ofType(MessageType.topologyUpdate)
            .any((m) => m.str('role') == 'hub'),
        'pengumuman peran hub',
      );
      final role = phone
          .ofType(MessageType.topologyUpdate)
          .lastWhere((m) => m.str('role') == 'hub');
      expect(role.payload['childIds'], isEmpty);

      final bytes = List<int>.filled(64, 7);
      final sum = sha256Hex(bytes);
      final res = await upload(phone, bytes, checksum: sum, chain: true);

      expect(res.status, 200);
      expect(res.body['chain'], isFalse);
      expect(res.body['childCount'], 0);
      expect(phone.addressedFiles, isEmpty);
    });
  });
}
