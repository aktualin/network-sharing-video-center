import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:media_remote/core/config/session_store.dart';
import 'package:media_remote/core/protocol/protocol.dart';
import 'package:media_remote/features/signaling/connection_manager.dart';
import 'package:media_remote/features/signaling/connection_state.dart';
import 'package:media_remote/features/webrtc/peer_session_manager.dart';
import 'package:media_remote/ui/screens/servers_screen.dart';
import 'package:media_remote/ui/screens/settings_screen.dart';
import 'package:media_remote/ui/widgets/server_list_sheet.dart';

/// ConnectionManager palsu dengan state tetap; aksi hanya dicatat.
class FakeConnections extends ConnectionManager {
  FakeConnections(this._state);

  ConnectionManagerState _state;

  final List<String> disconnected = [];
  final List<(String, String)> windowCommands = [];

  @override
  ConnectionManagerState build() => _state;

  void setConnections(Map<String, SignalingStatus> connections) {
    _state = ConnectionManagerState(connections: connections);
    state = _state;
  }

  @override
  Future<void> disconnect(String serverId) async {
    disconnected.add(serverId);
  }

  @override
  Future<void> disconnectAll() async {
    disconnected.addAll(state.connections.keys);
  }

  @override
  bool sendTo(String serverId, SignalMessage msg) {
    if (msg.type == MessageType.windowCommand) {
      // Wire: payload['command'] adalah nama enum dalam bentuk string.
      windowCommands.add((serverId, msg.payload['command']! as String));
      return true;
    }
    return true;
  }
}

/// PeerSessionManager palsu: state transport tetap, tanpa WebRTC.
class FakePeerSessions extends PeerSessionManager {
  @override
  PeerSessionManagerState build() =>
      const PeerSessionManagerState(transportLabels: {'pc-a:45678': 'UDP'});
}

ConnectionManagerState _twoPcs() => ConnectionManagerState(
  connections: {
    'pc-a:45678': const SignalingStatus(
      phase: ConnectionPhase.connected,
      serverName: 'Studio A',
      role: Role.operator,
      pingMs: 12,
    ),
    'pc-b:45678': const SignalingStatus(
      phase: ConnectionPhase.connecting,
      serverName: 'Studio B',
    ),
  },
);

ProviderContainer _container(
  FakeConnections connections, {
  MemorySessionBackend? backend,
}) => ProviderContainer(
  overrides: [
    connectionManagerProvider.overrideWith(() => connections),
    peerSessionManagerProvider.overrideWith(FakePeerSessions.new),
    if (backend != null)
      sessionStoreProvider.overrideWithValue(SessionStore(backend)),
  ],
);

/// Bungkus [child] dengan container test.
Widget _app(ProviderContainer container, Widget child) =>
    UncontrolledProviderScope(
      container: container,
      child: MaterialApp(home: child),
    );

void main() {
  group('ServersScreen (tab Daftar PC)', () {
    testWidgets(
      'menampilkan tiap PC: status, transport, ping, badge operator',
      (tester) async {
        final connections = FakeConnections(_twoPcs());
        final container = _container(connections);
        addTearDown(container.dispose);

        await tester.pumpWidget(_app(container, const ServersScreen()));
        await tester.pumpAndSettle();

        // Header menghitung hanya yang connected.
        expect(find.text('PC Terhubung (1)'), findsOneWidget);
        // Tile Studio A: terhubung + transport + ping + operator.
        expect(find.text('Studio A'), findsOneWidget);
        expect(find.text('Terhubung · UDP · 12 ms'), findsOneWidget);
        expect(find.text('OPERATOR'), findsOneWidget);
        // Tile Studio B: sedang menyambung.
        expect(find.text('Studio B'), findsOneWidget);
        expect(find.text('Menghubungkan…'), findsOneWidget);
        expect(find.text('Belum ada PC terhubung'), findsNothing);
      },
    );

    testWidgets('tanpa PC menampilkan state kosong', (tester) async {
      final connections = FakeConnections(const ConnectionManagerState());
      final container = _container(connections);
      addTearDown(container.dispose);

      await tester.pumpWidget(_app(container, const ServersScreen()));
      await tester.pumpAndSettle();

      expect(find.text('PC Terhubung (0)'), findsOneWidget);
      expect(find.text('Belum ada PC terhubung'), findsOneWidget);
    });

    testWidgets('tombol putus/minimize/restore mengirim ke server yang benar', (
      tester,
    ) async {
      final connections = FakeConnections(_twoPcs());
      final container = _container(connections);
      addTearDown(container.dispose);

      await tester.pumpWidget(_app(container, const ServersScreen()));
      await tester.pumpAndSettle();

      await tester.tap(find.byTooltip('Minimize jendela server').first);
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('Restore jendela server').first);
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('Putuskan').first);
      await tester.pumpAndSettle();

      expect(connections.windowCommands[0], ('pc-a:45678', 'minimize'));
      expect(connections.windowCommands[1], ('pc-a:45678', 'restore'));
      expect(connections.disconnected, ['pc-a:45678']);
    });
  });

  group('ServerListSheet', () {
    testWidgets('isi identik dengan tab Daftar PC (satu sumber widget)', (
      tester,
    ) async {
      final connections = FakeConnections(_twoPcs());
      final container = _container(connections);
      addTearDown(container.dispose);

      await tester.pumpWidget(
        _app(
          container,
          Builder(
            builder: (context) => TextButton(
              onPressed: () => ServerListSheet.show(context),
              child: const Text('buka'),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      await tester.tap(find.text('buka'));
      await tester.pumpAndSettle();

      expect(find.text('PC Terhubung (1)'), findsOneWidget);
      // Tile yang sama: status, transport, ping, operator.
      expect(find.text('Studio A'), findsOneWidget);
      expect(find.text('Terhubung · UDP · 12 ms'), findsOneWidget);
      expect(find.text('OPERATOR'), findsOneWidget);
      expect(find.text('Studio B'), findsOneWidget);
    });

    testWidgets('sheet kosong tetap informatif', (tester) async {
      final connections = FakeConnections(const ConnectionManagerState());
      final container = _container(connections);
      addTearDown(container.dispose);

      await tester.pumpWidget(
        _app(
          container,
          Builder(
            builder: (context) => TextButton(
              onPressed: () => ServerListSheet.show(context),
              child: const Text('buka'),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      await tester.tap(find.text('buka'));
      await tester.pumpAndSettle();

      expect(find.text('PC Terhubung (0)'), findsOneWidget);
      expect(find.text('Belum ada PC terhubung'), findsOneWidget);
    });
  });

  group('SettingsScreen', () {
    testWidgets('pilihan resolusi tersimpan dan diterapkan', (tester) async {
      final backend = MemorySessionBackend();
      final container = _container(
        FakeConnections(_twoPcs()),
        backend: backend,
      );
      addTearDown(container.dispose);

      await tester.pumpWidget(_app(container, const SettingsScreen()));
      // Beri waktu _load() selesai.
      await tester.pumpAndSettle();

      // Default: Auto terpilih.
      final autoChip = tester.widget<ChoiceChip>(
        find.ancestor(of: find.text('Auto'), matching: find.byType(ChoiceChip)),
      );
      expect(autoChip.selected, isTrue);

      // Pilih 720p → tersimpan ke backend.
      await tester.tap(find.text('720p'));
      await tester.pumpAndSettle();
      expect(backend.data['settings_resolution_preset'], 'p720');

      final p720Chip = tester.widget<ChoiceChip>(
        find.ancestor(of: find.text('720p'), matching: find.byType(ChoiceChip)),
      );
      expect(p720Chip.selected, isTrue);
      // State manager juga mengikuti (dipakai capture berikutnya).
      expect(
        container.read(peerSessionManagerProvider).resolutionPreset,
        ResolutionPreset.p720,
      );
    });

    testWidgets('skala dan mikrofon tersimpan', (tester) async {
      final backend = MemorySessionBackend();
      final container = _container(
        FakeConnections(_twoPcs()),
        backend: backend,
      );
      addTearDown(container.dispose);

      await tester.pumpWidget(_app(container, const SettingsScreen()));
      await tester.pumpAndSettle();

      // Skala 50%.
      await tester.tap(find.text('50%'));
      await tester.pumpAndSettle();
      expect(backend.data['settings_capture_scale'], 'half');

      // Mikrofon: default aktif → matikan.
      final micSwitch = find.byType(SwitchListTile);
      expect(
        tester.widget<SwitchListTile>(micSwitch).value,
        isTrue,
        reason: 'mikrofon default aktif',
      );
      await tester.tap(micSwitch);
      await tester.pumpAndSettle();
      expect(backend.data['settings_mic_enabled'], false);
      expect(container.read(peerSessionManagerProvider).micEnabled, isFalse);
    });

    testWidgets('pengaturan tersimpan dimuat lagi saat dibuka ulang', (
      tester,
    ) async {
      final backend = MemorySessionBackend({
        'settings_resolution_preset': 'p1080',
        'settings_capture_scale': 'threeQuarter',
        'settings_mic_enabled': false,
      });
      final container = _container(
        FakeConnections(_twoPcs()),
        backend: backend,
      );
      addTearDown(container.dispose);

      await tester.pumpWidget(_app(container, const SettingsScreen()));
      await tester.pumpAndSettle();

      bool selected(String label) => tester
          .widgetList<ChoiceChip>(
            find.ancestor(
              of: find.text(label),
              matching: find.byType(ChoiceChip),
            ),
          )
          .first
          .selected;

      expect(selected('1080p'), isTrue, reason: 'preset tersimpan dimuat');
      expect(selected('75%'), isTrue, reason: 'skala tersimpan dimuat');
      expect(
        tester.widget<SwitchListTile>(find.byType(SwitchListTile)).value,
        isFalse,
      );
      expect(container.read(peerSessionManagerProvider).micEnabled, isFalse);
    });
  });
}
