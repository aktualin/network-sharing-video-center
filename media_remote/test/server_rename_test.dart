import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:media_remote/core/config/session_store.dart';
import 'package:media_remote/core/database/app_database.dart';
import 'package:media_remote/core/database/server_dao.dart';
import 'package:media_remote/core/protocol/protocol.dart';
import 'package:media_remote/features/signaling/connection_manager.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import 'fake_server.dart';

void main() {
  setUpAll(() {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
  });

  ProviderContainer container() {
    final dir = Directory.systemTemp.createTempSync('nsvc_rename_');
    final c = ProviderContainer(
      overrides: [
        sessionStoreProvider.overrideWithValue(
          SessionStore(MemorySessionBackend()),
        ),
        deviceIdProvider.overrideWith((ref) async => 'test-device'),
        nsvcDatabaseProvider.overrideWithValue(
          FileNsvcDatabase(pathOverride: '${dir.path}/nsvc.db'),
        ),
      ],
    );
    addTearDown(c.dispose);
    return c;
  }

  /// Server palsu yang meniru PC: `hello_ack` + `server_info` beralias, dan
  /// membalas `server_rename` dengan `server_info` nama baru.
  Future<FakeServer> fakePc({
    String alias = 'PC-01',
    bool answerRename = true,
  }) async {
    final fake = await FakeServer.start();
    addTearDown(fake.close);
    fake.onMessage((msg, s) {
      SignalMessage info(String name) => SignalMessage.serverInfo(
        os: 'windows',
        name: 'DESKTOP-ABC',
        serverName: name,
        chainUpload: true,
      );
      if (msg.type == MessageType.hello) {
        s.send(
          SignalMessage.helloAck(
            sessionToken: 'token-test-123',
            role: Role.source,
            serverName: alias,
            config: const {},
          ),
        );
        s.send(info(alias));
      } else if (msg.type == MessageType.serverRename && answerRename) {
        s.send(info(sanitizeServerName(msg.str('name')!)!));
      }
    });
    return fake;
  }

  Future<(ConnectionManager, String)> connected(
    ProviderContainer c,
    FakeServer fake,
  ) async {
    final mgr = c.read(connectionManagerProvider.notifier);
    final serverId = '127.0.0.1:${fake.socketPort}';
    await mgr.connect(host: '127.0.0.1', port: fake.socketPort, pin: '1234');
    await waitFor(
      () =>
          mgr.connection(serverId)?.serverName == 'PC-01' &&
          mgr.connection(serverId)?.hostName == 'DESKTOP-ABC',
    );
    return (mgr, serverId);
  }

  test('server_info: serverName = alias, name = hostname (terpisah)', () async {
    final c = container();
    final (mgr, serverId) = await connected(c, await fakePc());
    final conn = mgr.connection(serverId)!;
    expect(conn.serverName, 'PC-01');
    expect(conn.hostName, 'DESKTOP-ABC');
    expect(
      c.read(connectionManagerProvider).connections[serverId]?.serverName,
      'PC-01',
    );
  });

  test(
    'nama diganti di PC → tampil di HP & daftar PC tersimpan ikut berubah',
    () async {
      final c = container();
      final fake = await fakePc();
      final (mgr, serverId) = await connected(c, fake);
      final dao = c.read(serverDaoProvider);
      final port = fake.socketPort;
      await waitForAsync(
        () async =>
            (await dao.findByHostPort('127.0.0.1', port))?.name == 'PC-01',
      );

      // PC (Settings atau HP lain) mengganti nama → server_info baru.
      fake.send(
        SignalMessage.serverInfo(
          os: 'windows',
          name: 'DESKTOP-ABC',
          serverName: 'Lab Utama',
        ),
      );

      await waitFor(
        () =>
            c
                .read(connectionManagerProvider)
                .connections[serverId]
                ?.serverName ==
            'Lab Utama',
      );
      expect(mgr.connection(serverId)!.hostName, 'DESKTOP-ABC');
      await waitForAsync(
        () async =>
            (await dao.findByHostPort('127.0.0.1', port))?.name == 'Lab Utama',
      );
    },
  );

  test(
    'renameServer mengirim server_rename & menunggu konfirmasi PC',
    () async {
      final c = container();
      final fake = await fakePc();
      final (mgr, serverId) = await connected(c, fake);

      final result = await mgr.renameServer(serverId, '  PC \n 02 ');

      expect(result, RenameServerResult.renamed);
      final sent = fake.receivedOfType(MessageType.serverRename);
      expect(sent, hasLength(1));
      expect(sent.single.str('name'), 'PC 02');
      expect(mgr.connection(serverId)!.serverName, 'PC 02');
      final saved = c.read(serverDaoProvider);
      await waitForAsync(
        () async =>
            (await saved.findByHostPort('127.0.0.1', fake.socketPort))?.name ==
            'PC 02',
      );
    },
  );

  test('renameServer: nama kosong ditolak tanpa mengirim apa pun', () async {
    final c = container();
    final fake = await fakePc();
    final (mgr, serverId) = await connected(c, fake);
    expect(
      await mgr.renameServer(serverId, '   '),
      RenameServerResult.invalidName,
    );
    expect(fake.receivedOfType(MessageType.serverRename), isEmpty);
  });

  test('renameServer: server tidak terhubung → notConnected', () async {
    final c = container();
    final mgr = c.read(connectionManagerProvider.notifier);
    expect(
      await mgr.renameServer('10.0.0.9:45678', 'PC-09'),
      RenameServerResult.notConnected,
    );
  });

  test(
    'renameServer: PC tidak mengonfirmasi → timeout, nama lama tetap',
    () async {
      final c = container();
      final fake = await fakePc(answerRename: false);
      final (mgr, serverId) = await connected(c, fake);
      final result = await mgr.renameServer(
        serverId,
        'PC-77',
        timeout: const Duration(milliseconds: 400),
      );
      expect(result, RenameServerResult.timeout);
      expect(mgr.connection(serverId)!.serverName, 'PC-01');
    },
  );
}

Future<void> waitForAsync(
  Future<bool> Function() condition, {
  Duration timeout = const Duration(seconds: 5),
}) async {
  final deadline = DateTime.now().add(timeout);
  while (!await condition()) {
    if (DateTime.now().isAfter(deadline)) {
      fail('kondisi tidak terpenuhi dalam $timeout');
    }
    await Future<void>.delayed(const Duration(milliseconds: 50));
  }
}
