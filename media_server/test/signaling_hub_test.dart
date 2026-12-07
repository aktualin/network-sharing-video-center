import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:media_server/core/config/config_store.dart';
import 'package:media_server/core/network/server_service.dart';
import 'package:media_server/core/network/signaling_hub.dart';
import 'package:media_server/core/protocol/protocol.dart';
import 'package:media_server/features/devices/device_registry.dart';
import 'package:media_server/features/pairing/pin_controller.dart';
import 'package:web_socket_channel/web_socket_channel.dart';

import 'helpers.dart';

/// Klien WS uji: antre pesan masuk.
class TestClient {
  TestClient(this.ch) {
    ch.stream.listen(
      (d) {
        final m = SignalMessage.decode(d as String);
        if (m.type == MessageType.helloAck) token = m.str('sessionToken');
        if (_waiter != null && !_waiter!.isCompleted) {
          _waiter!.complete(m);
          _waiter = null;
        } else {
          _buffer.add(m);
        }
      },
      onDone: () => _closed.complete(),
      onError: (_) => _closed.complete(),
    );
  }

  final WebSocketChannel ch;
  final _closed = Completer<void>();
  final _buffer = <SignalMessage>[];
  Completer<SignalMessage>? _waiter;

  Future<void> get closed => _closed.future;

  /// sessionToken dari hello_ack; ditempel ke setiap pesan selain hello.
  String? token;

  void send(SignalMessage m) {
    final t = token;
    sendRaw(m.type != MessageType.hello && t != null ? m.withToken(t) : m);
  }

  /// Kirim apa adanya (tanpa menempel token).
  void sendRaw(SignalMessage m) => ch.sink.add(m.encode());

  /// Pesan berikutnya; yang tiba sebelum dipanggil tetap tersimpan di buffer.
  Future<SignalMessage> next({Duration timeout = const Duration(seconds: 3)}) {
    if (_buffer.isNotEmpty) return Future.value(_buffer.removeAt(0));
    _waiter = Completer<SignalMessage>();
    return _waiter!.future.timeout(timeout);
  }

  /// Tunggu pesan dengan type tertentu, abaikan `ping` dan `server_info`.
  Future<SignalMessage> expectType(MessageType t) async {
    for (var i = 0; i < 10; i++) {
      final m = await next();
      if (m.type == t) return m;
      if (m.type == MessageType.ping) continue;
      if (m.type == MessageType.serverInfo) continue;
      fail('dapat ${m.type.wire}, berharap ${t.wire}: ${m.payload}');
    }
    fail('tidak ada ${t.wire}');
  }

  Future<void> close() => ch.sink.close();
}

void main() {
  late ProviderContainer c;
  late int port;

  setUp(() async {
    final (cc, _) = await testContainer();
    c = cc;
    // Port 0: OS memilih port bebas, tidak bentrok antar file test.
    await c.read(serverServiceProvider).start(0);
    port = c.read(serverServiceProvider).boundPort!;
    c.read(pinProvider.notifier).set('1234');
  });

  tearDown(() async {
    await c.read(serverServiceProvider).stop();
    c.dispose();
  });

  TestClient connect() =>
      TestClient(WebSocketChannel.connect(Uri.parse('ws://127.0.0.1:$port/ws')));

  SignalMessage hello(String deviceId, String pin, {String name = 'Uji'}) =>
      SignalMessage.hello(pin: pin, deviceId: deviceId, name: name, model: 'Test', osVersion: 'T', appVersion: '1');

  test('/health menjawab', () async {
    final client = HttpClientLite();
    final body = await client.get('http://127.0.0.1:$port/health');
    expect(body, contains('"ok":true'));
  });

  test('pesan sebelum hello → NOT_AUTHENTICATED + close', () async {
    final cl = connect();
    cl.send(SignalMessage.ping());
    final err = await cl.expectType(MessageType.error);
    expect(err.payload['code'], 'NOT_AUTHENTICATED');
    await cl.closed.timeout(const Duration(seconds: 3));
  });

  test('PIN salah → AUTH_FAILED + close; PIN benar → hello_ack', () async {
    final bad = connect();
    bad.send(hello('dev-aaaaaaaa', '0000'));
    final err = await bad.expectType(MessageType.error);
    expect(err.payload['code'], 'AUTH_FAILED');
    await bad.closed.timeout(const Duration(seconds: 3));

    final good = connect();
    good.send(hello('dev-aaaaaaaa', '1234', name: 'Tablet'));
    final ack = await good.expectType(MessageType.helloAck);
    expect(ack.payload['role'], 'source');
    expect((ack.payload['sessionToken'] as String).length, greaterThan(20));
    expect(ack.obj('config')?['transportMode'], 'auto');

    // Terdaftar di registry
    final reg = c.read(deviceRegistryProvider);
    expect(reg['dev-aaaaaaaa']?.name, 'Tablet');
    expect(reg['dev-aaaaaaaa']?.online, isTrue);
    await good.close();
  });

  test('role source mengirim stage_command → FORBIDDEN', () async {
    final cl = connect();
    cl.send(hello('dev-bbbbbbbb', '1234'));
    await cl.expectType(MessageType.helloAck);
    cl.send(SignalMessage.stageCommand(command: 'take'));
    final err = await cl.expectType(MessageType.error);
    expect(err.payload['code'], 'FORBIDDEN');
    await cl.close();
  });

  test('operator dari config mendapat role operator', () async {
    await c.read(configProvider.notifier).mutate((x) => x.copyWith(operatorDevices: {'dev-opopopop'}));
    final cl = connect();
    cl.send(hello('dev-opopopop', '1234'));
    final ack = await cl.expectType(MessageType.helloAck);
    expect(ack.payload['role'], 'operator');
    await cl.close();
  });

  test('perangkat diblokir ditolak dengan BLOCKED tanpa cek PIN', () async {
    await c.read(configProvider.notifier).mutate((x) => x.copyWith(blockedDevices: {'dev-blocked1'}));
    final cl = connect();
    cl.send(hello('dev-blocked1', '1234'));
    final err = await cl.expectType(MessageType.error);
    expect(err.payload['code'], 'BLOCKED');
    await cl.closed.timeout(const Duration(seconds: 3));
  });

  test('APK versi lama (v1) → UNSUPPORTED_VERSION, dibalas memakai v1', () async {
    // Klien mentah: v1 ditolak SignalMessage.decode (versi lokal 2), jadi
    // respons dibaca sebagai JSON apa adanya.
    final ch = WebSocketChannel.connect(Uri.parse('ws://127.0.0.1:$port/ws'));
    final raw = <String>[];
    final done = Completer<void>();
    ch.stream.listen(
      (d) {
        raw.add(d as String);
        if (!done.isCompleted) done.complete();
      },
      onDone: () {
        if (!done.isCompleted) done.complete();
      },
      onError: (_) {
        if (!done.isCompleted) done.complete();
      },
    );

    ch.sink.add(jsonEncode({
      'v': 1,
      'type': 'hello',
      'id': 'legacy-1',
      'payload': {'pin': '1234', 'deviceId': 'dev-legacy', 'name': 'Lama'},
    }));
    await done.future.timeout(const Duration(seconds: 3));

    expect(raw, isNotEmpty);
    final json = jsonDecode(raw.first) as Map<String, dynamic>;
    expect(json['type'], 'error');
    final payload = json['payload'] as Map<String, dynamic>;
    expect(payload['code'], 'UNSUPPORTED_VERSION');
    // Balas memakai versi klien supaya APK lama bisa membaca pesannya.
    expect(json['v'], 1);
    expect(payload['message'], contains('perbarui'));
    await ch.sink.close();
  });

  test('ping dari server dibalas pong → wsPingMs terisi', () async {
    final cl = connect();
    cl.send(hello('dev-pingping', '1234'));
    await cl.expectType(MessageType.helloAck);
    // Lewati server_info yang dikirim setelah hello_ack.
    final ping = await cl.expectType(MessageType.ping);
    expect(ping.type, MessageType.ping);
    cl.send(SignalMessage.pong(t: ping.integer('t')!, replyTo: ping.id));
    await Future<void>.delayed(const Duration(milliseconds: 100));
    expect(c.read(deviceRegistryProvider)['dev-pingping']?.wsPingMs, isNotNull);
    await cl.close();
  });

  test('koneksi kedua dengan deviceId sama menggantikan yang lama (kick replaced)', () async {
    final a = connect();
    a.send(hello('dev-dupdupdup', '1234'));
    await a.expectType(MessageType.helloAck);
    final b = connect();
    b.send(hello('dev-dupdupdup', '1234'));
    await b.expectType(MessageType.helloAck);
    final kick = await a.expectType(MessageType.kick);
    expect(kick.payload['reason'], 'replaced');
    await a.closed.timeout(const Duration(seconds: 3));
    expect(c.read(signalingHubProvider).connectedCount, 1);
    await b.close();
  });

  test('rememberPairing: PIN lama diterima ≤ 24 jam untuk device yang pernah berhasil', () async {
    final first = connect();
    first.send(hello('dev-remember', '1234'));
    await first.expectType(MessageType.helloAck);
    await first.close();
    await Future<void>.delayed(const Duration(milliseconds: 100));

    c.read(pinProvider.notifier).set('9999');
    final again = connect();
    again.send(hello('dev-remember', '1234')); // PIN lama
    await again.expectType(MessageType.helloAck);
    await again.close();
  });

  test('perangkat yang pernah pairing diterima tanpa PIN', () async {
    final first = connect();
    first.send(hello('dev-nopin00', '1234'));
    await first.expectType(MessageType.helloAck);
    await first.close();
    await Future<void>.delayed(const Duration(milliseconds: 100));

    // PIN server berubah → yang bisa menerima hanya pairing memory.
    c.read(pinProvider.notifier).set('9999');
    final again = connect();
    again.send(hello('dev-nopin00', '')); // tanpa PIN
    final ack = await again.expectType(MessageType.helloAck);
    expect(ack.payload['role'], 'source');
    await again.close();
  });

  test('percobaan tanpa PIN tidak menambah penghitung kegagalan PIN', () async {
    // Banyak percobaan tanpa PIN dari IP yang sama (mis. remote mencoba
    // pairing ulang tanpa PIN) tidak boleh mengunci IP.
    for (var i = 0; i < 8; i++) {
      final cl = connect();
      cl.send(hello('dev-nopin-$i', ''));
      final err = await cl.expectType(MessageType.error);
      expect(err.payload['code'], 'AUTH_FAILED');
      await cl.closed.timeout(const Duration(seconds: 3));
    }

    // PIN benar masih diterima → IP tidak terkunci oleh percobaan tanpa PIN.
    final ok = connect();
    ok.send(hello('dev-nopin-ok', '1234'));
    await ok.expectType(MessageType.helloAck);
    await ok.close();
  });

  test('percobaan tanpa PIN tidak me-reset penghitung PIN salah', () async {
    // 4 PIN salah + beberapa percobaan tanpa PIN → masih di bawah batas.
    for (var i = 0; i < SignalingHub.maxPinFailures - 1; i++) {
      final cl = connect();
      cl.send(hello('dev-campur-$i', '0000'));
      await cl.expectType(MessageType.error);
      await cl.closed.timeout(const Duration(seconds: 3));
    }
    for (var i = 0; i < 3; i++) {
      final cl = connect();
      cl.send(hello('dev-campur-ks-$i', ''));
      await cl.expectType(MessageType.error);
      await cl.closed.timeout(const Duration(seconds: 3));
    }

    final ok = connect();
    ok.send(hello('dev-campur-ok', '1234'));
    await ok.expectType(MessageType.helloAck);
    await ok.close();
  });

  test('lockout setelah 5 PIN salah dari IP yang sama', () async {
    for (var i = 0; i < SignalingHub.maxPinFailures; i++) {
      final cl = connect();
      cl.send(hello('dev-brute00$i', '0000'));
      await cl.expectType(MessageType.error);
      await cl.closed.timeout(const Duration(seconds: 3));
    }
    final cl = connect();
    cl.send(hello('dev-brute-ok', '1234')); // PIN benar tapi IP terkunci
    final err = await cl.expectType(MessageType.error);
    expect(err.payload['code'], 'AUTH_FAILED');
    expect(err.payload['retryAfterSec'], isA<int>());
    await cl.closed.timeout(const Duration(seconds: 3));
  });

  test('handler fitur terdaftar dipanggil; token dapat dicari', () async {
    final hub = c.read(signalingHubProvider);
    final got = Completer<SignalMessage>();
    hub.registerHandler(MessageType.showRequest, (conn, msg) async => got.complete(msg));
    final cl = connect();
    cl.send(hello('dev-handler1', '1234'));
    final ack = await cl.expectType(MessageType.helloAck);
    cl.send(SignalMessage.showRequest(message: 'halo'));
    final m = await got.future.timeout(const Duration(seconds: 3));
    expect(m.payload['message'], 'halo');
    expect(hub.byToken(ack.payload['sessionToken'] as String)?.deviceId, 'dev-handler1');
    await cl.close();
  });

  group('token per pesan', () {
    Future<(TestClient, Completer<SignalMessage>)> setUpClient(String deviceId) async {
      final hub = c.read(signalingHubProvider);
      final got = Completer<SignalMessage>();
      hub.registerHandler(MessageType.showRequest, (conn, msg) async {
        if (!got.isCompleted) got.complete(msg);
      });
      final cl = connect();
      cl.send(hello(deviceId, '1234'));
      await cl.expectType(MessageType.helloAck);
      return (cl, got);
    }

    test('tanpa token → NOT_AUTHENTICATED, tidak di-dispatch', () async {
      final (cl, got) = await setUpClient('dev-notoken1');
      final m = SignalMessage.showRequest(message: 'x');
      cl.sendRaw(m);
      final err = await cl.expectType(MessageType.error);
      expect(err.payload['code'], 'NOT_AUTHENTICATED');
      expect(err.payload['replyTo'], m.id);
      await Future<void>.delayed(const Duration(milliseconds: 100));
      expect(got.isCompleted, isFalse);
      await cl.close();
    });

    test('token salah → NOT_AUTHENTICATED, tidak di-dispatch', () async {
      final (cl, got) = await setUpClient('dev-badtoken');
      cl.sendRaw(SignalMessage.showRequest(message: 'x').withToken('bukan-token-yang-benar'));
      final err = await cl.expectType(MessageType.error);
      expect(err.payload['code'], 'NOT_AUTHENTICATED');
      await Future<void>.delayed(const Duration(milliseconds: 100));
      expect(got.isCompleted, isFalse);
      await cl.close();
    });

    test('token benar → di-dispatch', () async {
      final (cl, got) = await setUpClient('dev-oktoken1');
      cl.send(SignalMessage.showRequest(message: 'halo'));
      final m = await got.future.timeout(const Duration(seconds: 3));
      expect(m.payload['message'], 'halo');
      await cl.close();
    });

    test('${SignalingHub.maxInvalidTokens} token salah berturut-turut → koneksi ditutup', () async {
      final (cl, _) = await setUpClient('dev-tokspam1');
      for (var i = 0; i < SignalingHub.maxInvalidTokens; i++) {
        cl.sendRaw(SignalMessage.showRequest(message: 'x'));
        await cl.expectType(MessageType.error);
      }
      await cl.closed.timeout(const Duration(seconds: 3));
      expect(c.read(signalingHubProvider).connectionOf('dev-tokspam1'), isNull);
    });

    test('pesan valid mereset hitungan token salah', () async {
      final (cl, got) = await setUpClient('dev-tokreset');
      for (var i = 0; i < SignalingHub.maxInvalidTokens - 1; i++) {
        cl.sendRaw(SignalMessage.showRequest(message: 'x'));
        await cl.expectType(MessageType.error);
      }
      cl.send(SignalMessage.showRequest(message: 'ok'));
      await got.future.timeout(const Duration(seconds: 3));
      cl.sendRaw(SignalMessage.showRequest(message: 'x'));
      await cl.expectType(MessageType.error);
      expect(c.read(signalingHubProvider).connectionOf('dev-tokreset'), isNotNull);
      await cl.close();
    });
  });

  group('nama alias server', () {
    /// Lewati pesan sampai `server_info` dengan alias [alias] tiba.
    Future<SignalMessage> serverInfoNamed(TestClient cl, String alias) async {
      for (var i = 0; i < 20; i++) {
        final m = await cl.next();
        if (m.type == MessageType.serverInfo && m.str('serverName') == alias) {
          return m;
        }
        if (m.type == MessageType.kick) fail('HP ditendang: ${m.payload}');
      }
      fail('server_info "$alias" tidak tiba');
    }

    Future<TestClient> paired(String deviceId) async {
      final cl = connect();
      cl.send(hello(deviceId, '1234'));
      await cl.expectType(MessageType.helloAck);
      return cl;
    }

    test('hello_ack & server_info awal memakai alias dari config', () async {
      await c
          .read(configProvider.notifier)
          .mutate((x) => x.copyWith(serverName: 'PC-01'));
      final cl = connect();
      cl.send(hello('dev-aliasack', '1234'));
      final ack = await cl.expectType(MessageType.helloAck);
      expect(ack.str('serverName'), 'PC-01');
      final info = await serverInfoNamed(cl, 'PC-01');
      // `name` tetap hostname PC (dipakai pencocokan alamat hub di HP).
      expect(info.str('name'), isNotEmpty);
      await cl.close();
    });

    test('server_rename dari satu HP → tersimpan di PC & diumumkan ke semua '
        'HP tanpa memutus koneksi', () async {
      final a = await paired('dev-renamea1');
      final b = await paired('dev-renameb1');

      a.send(SignalMessage.serverRename(name: '  Lab   Utama '));

      final infoA = await serverInfoNamed(a, 'Lab Utama');
      final infoB = await serverInfoNamed(b, 'Lab Utama');
      expect(infoA.str('serverName'), 'Lab Utama');
      expect(infoB.str('serverName'), 'Lab Utama');
      expect(c.read(configValueProvider).serverName, 'Lab Utama');
      expect(c.read(signalingHubProvider).serverName, 'Lab Utama');
      // Ganti nama tidak boleh me-restart server / menendang HP.
      expect(c.read(signalingHubProvider).connectedCount, 2);

      // HP yang tersambung belakangan langsung menerima nama baru.
      final third = connect();
      third.send(hello('dev-renamec1', '1234'));
      final ack = await third.expectType(MessageType.helloAck);
      expect(ack.str('serverName'), 'Lab Utama');

      await a.close();
      await b.close();
      await third.close();
    });

    test('rename dari Settings PC (renameServer) diumumkan ke HP', () async {
      final cl = await paired('dev-renamepc');
      final saved = await c
          .read(signalingHubProvider)
          .renameServer('Studio\nDepan');
      expect(saved, 'Studio Depan');
      final info = await serverInfoNamed(cl, 'Studio Depan');
      expect(info.str('serverName'), 'Studio Depan');
      expect(c.read(configValueProvider).serverName, 'Studio Depan');
      await cl.close();
    });

    test('renameServer dengan nama kosong ditolak, nama lama dipertahankan',
        () async {
      await c
          .read(configProvider.notifier)
          .mutate((x) => x.copyWith(serverName: 'Tetap'));
      expect(await c.read(signalingHubProvider).renameServer('   '), isNull);
      expect(c.read(configValueProvider).serverName, 'Tetap');
    });

    test('server_rename kosong dari HP → BAD_MESSAGE, nama tidak berubah',
        () async {
      await c
          .read(configProvider.notifier)
          .mutate((x) => x.copyWith(serverName: 'Awal'));
      final cl = await paired('dev-renamebad');
      cl.send(SignalMessage.serverRename(name: '   '));
      final err = await cl.expectType(MessageType.error);
      expect(err.payload['code'], 'BAD_MESSAGE');
      expect(c.read(configValueProvider).serverName, 'Awal');
      await cl.close();
    });
  });

  test('constantTimeEquals', () {
    expect(constantTimeEquals('abc', 'abc'), isTrue);
    expect(constantTimeEquals('abc', 'abd'), isFalse);
    expect(constantTimeEquals('abc', 'abcd'), isFalse);
    expect(constantTimeEquals('', ''), isTrue);
    expect(constantTimeEquals('', 'a'), isFalse);
  });
}

/// GET sederhana tanpa dependency tambahan.
class HttpClientLite {
  Future<String> get(String url) async {
    final client = HttpClient();
    try {
      final req = await client.getUrl(Uri.parse(url));
      final res = await req.close();
      return await res.transform(const Utf8Decoder()).join();
    } finally {
      client.close();
    }
  }
}
