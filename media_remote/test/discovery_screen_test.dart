import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:media_remote/core/config/session_store.dart';
import 'package:media_remote/core/database/server_dao.dart';
import 'package:media_remote/features/discovery/discovered_server.dart';
import 'package:media_remote/features/discovery/mdns_scanner.dart';
import 'package:media_remote/features/signaling/connection_manager.dart';
import 'package:media_remote/features/signaling/connection_state.dart';
import 'package:media_remote/features/signaling/signaling_client.dart';
import 'package:media_remote/ui/screens/discovery_screen.dart';

/// Scanner palsu: hasil tetap, tanpa mDNS sungguhan.
class _FakeScanner extends MdnsScanner {
  _FakeScanner(this.servers);
  final List<DiscoveredServer> servers;
  int startCount = 0;

  @override
  MdnsScanResult build() =>
      MdnsScanResult(state: MdnsScanState.stopped, servers: servers);

  @override
  Future<void> start() async => startCount++;

  @override
  Future<void> refresh() async {}

  @override
  Future<void> stop() async {}
}

/// ConnectionManager palsu: tidak melakukan koneksi sungguhan.
class _FakeConnectionManager extends ConnectionManager {
  _FakeConnectionManager({this.awaitPhase = ConnectionPhase.failed});

  /// Hasil yang dikembalikan `connectAndAwait`.
  final ConnectionPhase awaitPhase;

  @override
  ConnectionManagerState build() {
    ref.keepAlive();
    return const ConnectionManagerState();
  }

  @override
  Future<bool> connect({
    required String host,
    required int port,
    required String pin,
    String? savedToken,
  }) async => false;

  @override
  Future<ConnectionPhase> connectAndAwait({
    required String host,
    required int port,
    required String pin,
    Duration timeout = const Duration(seconds: 10),
  }) async => awaitPhase;
}

Future<_FakeScanner> _pump(
  WidgetTester tester,
  List<DiscoveredServer> servers, {
  List<SavedServer> savedServers = const [],
}) async {
  final scanner = _FakeScanner(servers);
  await tester.pumpWidget(
    ProviderScope(
      overrides: [
        mdnsScannerProvider.overrideWith(() => scanner),
        sessionStoreProvider.overrideWithValue(
          SessionStore(MemorySessionBackend()),
        ),
        deviceIdProvider.overrideWith((ref) async => 'hp-uji'),
        savedServersProvider.overrideWith((_) async => savedServers),
        connectionManagerProvider.overrideWith(_FakeConnectionManager.new),
        signalingClientProvider.overrideWith(() => _FakeSignalingClient()),
      ],
      child: const MaterialApp(home: DiscoveryScreen()),
    ),
  );
  await tester.pumpAndSettle();
  return scanner;
}

class _FakeSignalingClient extends SignalingClient {
  @override
  SignalingStatus build() {
    ref.keepAlive();
    return const SignalingStatus();
  }
}

void main() {
  testWidgets('menampilkan daftar server hasil discovery', (tester) async {
    // Dua server agar auto-connect (hanya untuk satu server) tidak terpicu.
    final scanner = await _pump(tester, const [
      DiscoveredServer(host: '192.168.1.11', port: 8080, name: 'Studio PC'),
      DiscoveredServer(host: '192.168.1.20', port: 8080, name: 'Aula PC'),
    ]);

    expect(scanner.startCount, 1);
    expect(find.text('Server di jaringan'), findsOneWidget);
    expect(find.text('Studio PC'), findsOneWidget);
    expect(find.text('192.168.1.11:8080'), findsOneWidget);
    expect(find.text('Aula PC'), findsOneWidget);
    expect(find.text('192.168.1.20:8080'), findsOneWidget);
    expect(find.byType(ListTile), findsNWidgets(2));
    expect(find.textContaining('Server tidak ditemukan'), findsNothing);
  });

  testWidgets(
    'tanpa server: pesan kosong, input IP manual dan tombol Hubungkan aktif',
    (tester) async {
      await _pump(tester, const []);

      expect(find.textContaining('Server tidak ditemukan'), findsOneWidget);
      expect(find.text('Hubungkan manual'), findsOneWidget);

      // Dua TextField: pencarian + input IP manual.
      expect(find.byType(TextField), findsNWidgets(2));
      expect(find.text('192.168.1.10:$kDefaultPort'), findsOneWidget); // hint

      final button = tester.widget<FilledButton>(
        find.ancestor(
          of: find.text('Hubungkan'),
          matching: find.byType(FilledButton),
        ),
      );
      expect(button.onPressed, isNotNull);

      await tester.enterText(
        find.widgetWithText(TextField, '192.168.1.10:$kDefaultPort'),
        '10.0.2.2:8080',
      );
      expect(find.text('10.0.2.2:8080'), findsOneWidget);
    },
  );

  testWidgets('alamat manual kosong memunculkan pesan validasi', (
    tester,
  ) async {
    await _pump(tester, const []);

    await tester.tap(find.text('Hubungkan'));
    await tester.pump();

    expect(find.textContaining('Alamat tidak valid'), findsOneWidget);
  });

  testWidgets('server menolak tanpa PIN → dialog PIN muncul sebagai fallback', (
    tester,
  ) async {
    final now = DateTime.now();
    await _pump(
      tester,
      const [],
      savedServers: [
        SavedServer(
          host: '192.168.1.10',
          port: 45678,
          name: 'Studio PC',
          sessionToken: 'token-abcdefgh',
          lastConnectedAt: now,
          createdAt: now,
        ),
      ],
    );

    await tester.tap(find.text('Studio PC'));
    await tester.pumpAndSettle();

    // Dialog pairing PIN terbuka sebagai fallback.
    expect(find.text('Pairing dengan Server'), findsOneWidget);
    expect(find.textContaining('Masukkan PIN 4 digit'), findsOneWidget);

    // Tutup dialog + snackbar agar tidak ada timer tertinggal.
    await tester.tap(find.text('Batal'));
    await tester.pumpAndSettle();
    await tester.pumpWidget(const SizedBox());
    await tester.pumpAndSettle();
  });

  testWidgets(
    'PC tersimpan: nama + IP:port + ikon ganti nama, muat di layar 360 px',
    (tester) async {
      tester.view.physicalSize = const Size(360, 640);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetDevicePixelRatio);
      addTearDown(tester.view.resetPhysicalSize);
      final now = DateTime.now();
      await _pump(
        tester,
        const [],
        savedServers: [
          SavedServer(
            host: '192.168.1.10',
            port: 45678,
            name: 'Ruang Multimedia Lantai Dua',
            lastConnectedAt: now,
            createdAt: now,
          ),
        ],
      );

      expect(find.text('Ruang Multimedia Lantai Dua'), findsOneWidget);
      expect(find.textContaining('192.168.1.10:45678'), findsOneWidget);
      final rename = find.byKey(const Key('rename-saved-192.168.1.10:45678'));
      expect(rename, findsOneWidget);
      expect(tester.takeException(), isNull);

      // Belum terhubung → nama tidak bisa diganti (disimpan di PC), beri
      // petunjuk alih-alih membuka dialog.
      await tester.tap(rename);
      await tester.pump();
      expect(find.text('Ganti nama server'), findsNothing);
      expect(find.textContaining('Hubungkan ke'), findsOneWidget);

      await tester.pumpWidget(const SizedBox());
      await tester.pumpAndSettle();
    },
  );
}
