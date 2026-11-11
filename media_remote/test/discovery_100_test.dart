import 'package:flutter/material.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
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

/// ConnectionManager palsu: mencatat batch connect, tidak melakukan I/O.
class _FakeConnectionManager extends ConnectionManager {
  final List<List<ServerTarget>> batches = [];

  @override
  ConnectionManagerState build() {
    ref.keepAlive();
    return const ConnectionManagerState();
  }

  @override
  Future<ConnectionPhase> connectAndAwait({
    required String host,
    required int port,
    required String pin,
    Duration timeout = const Duration(seconds: 10),
  }) async => ConnectionPhase.failed;

  @override
  Future<BatchConnectResult> connectMany(
    List<ServerTarget> targets, {
    Duration timeout = const Duration(seconds: 10),
  }) async {
    batches.add(targets);
    return BatchConnectResult(targets, [
      for (var i = 0; i < targets.length; i++) i,
    ], const []);
  }
}

class _FakeSignalingClient extends SignalingClient {
  @override
  SignalingStatus build() {
    ref.keepAlive();
    return const SignalingStatus();
  }
}

Future<_FakeConnectionManager> _pump(
  WidgetTester tester,
  List<DiscoveredServer> servers, {
  List<SavedServer> savedServers = const [],
}) async {
  final mgr = _FakeConnectionManager();
  await tester.pumpWidget(
    ProviderScope(
      overrides: [
        mdnsScannerProvider.overrideWith(() => _FakeScanner(servers)),
        sessionStoreProvider.overrideWithValue(
          SessionStore(MemorySessionBackend()),
        ),
        deviceIdProvider.overrideWith((ref) async => 'hp-uji'),
        savedServersProvider.overrideWith((_) async => savedServers),
        connectionManagerProvider.overrideWith(() => mgr),
        signalingClientProvider.overrideWith(() => _FakeSignalingClient()),
      ],
      child: const MaterialApp(home: DiscoveryScreen()),
    ),
  );
  await tester.pumpAndSettle();
  return mgr;
}

List<DiscoveredServer> _many(int count) => [
  for (var i = 0; i < count; i++)
    DiscoveredServer(
      host: '192.168.1.${i + 1}',
      port: 45678,
      name: 'PC-${i + 1}',
    ),
];

void main() {
  testWidgets('100 server: hanya yang terlihat yang dibangun (lazy)', (
    tester,
  ) async {
    await _pump(tester, _many(100));

    // Daftar panjang → widget server yang dibangun harus jauh lebih sedikit
    // dari 100. Kalau seluruhnya dibangun, UI akan berat.
    final built = find.byType(ListTile, skipOffstage: false);
    expect(built, findsWidgets);
    expect(built.evaluate().length, lessThan(40));

    // Item terakhir tidak boleh sudah dibangun.
    expect(find.text('PC-100'), findsNothing);
  });

  testWidgets('scroll ke bawah membangun item yang tadi tidak ada', (
    tester,
  ) async {
    await _pump(tester, _many(100));

    await tester.scrollUntilVisible(
      find.text('PC-100'),
      400,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.pumpAndSettle();

    expect(find.text('PC-100'), findsWidgets);
  });

  testWidgets('pencarian menyaring daftar', (tester) async {
    await _pump(tester, _many(100));

    await tester.enterText(find.byKey(DiscoveryScreen.searchFieldKey), 'PC-55');
    await tester.pumpAndSettle();

    // Hanya PC-55 yang cocok (nama persis, bukan PC-5 atau PC-56).
    expect(find.widgetWithText(ListTile, 'PC-55'), findsOneWidget);
    expect(find.widgetWithText(ListTile, 'PC-5'), findsNothing);
    expect(find.widgetWithText(ListTile, 'PC-56'), findsNothing);
  });

  testWidgets('tekan-tahan memilih server, "Hubungkan semua" mengirim batch', (
    tester,
  ) async {
    final mgr = await _pump(tester, _many(3));

    await tester.longPress(find.text('PC-1'));
    await tester.pumpAndSettle();

    // Mode multi-pilih aktif → app bar berubah.
    expect(find.text('1 dipilih'), findsOneWidget);

    await tester.tap(find.text('PC-2'));
    await tester.pumpAndSettle();
    expect(find.text('2 dipilih'), findsOneWidget);

    // Tombol hubungkan semua (ikon link).
    await tester.tap(find.byIcon(LucideIcons.link));
    await tester.pumpAndSettle();

    expect(mgr.batches.length, 1);
    expect(mgr.batches.single.length, 2);
    expect(mgr.batches.single.map((t) => t.serverId).toSet(), {
      '192.168.1.1:45678',
      '192.168.1.2:45678',
    });
  });
}
