import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:media_remote/core/config/session_store.dart';
import 'package:media_remote/core/protocol/protocol.dart';
import 'package:media_remote/features/signaling/connection_manager.dart';
import 'package:media_remote/features/signaling/connection_state.dart';
import 'package:media_remote/ui/widgets/connected_servers_list.dart';
import 'package:media_remote/ui/widgets/rename_server_dialog.dart';

/// Manager dengan state tetap — tanpa koneksi WebSocket sungguhan.
class _FixedManager extends ConnectionManager {
  _FixedManager(this.fixed);
  final ConnectionManagerState fixed;

  @override
  ConnectionManagerState build() => fixed;
}

const _serverId = '192.168.1.20:45678';

Future<void> _pumpList(
  WidgetTester tester, {
  required ConnectionPhase phase,
  String name = 'PC-01',
  Size size = const Size(360, 640),
}) async {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.resetDevicePixelRatio);
  addTearDown(tester.view.resetPhysicalSize);
  await tester.pumpWidget(
    ProviderScope(
      overrides: [
        sessionStoreProvider.overrideWithValue(
          SessionStore(MemorySessionBackend()),
        ),
        connectionManagerProvider.overrideWith(
          () => _FixedManager(
            ConnectionManagerState(
              connections: {
                _serverId: SignalingStatus(
                  phase: phase,
                  host: '192.168.1.20',
                  port: 45678,
                  serverName: name,
                  role: Role.operator,
                ),
              },
            ),
          ),
        ),
      ],
      child: const MaterialApp(
        home: Scaffold(
          body: SingleChildScrollView(child: ConnectedServersList()),
        ),
      ),
    ),
  );
  await tester.pump();
}

void main() {
  group('RenameServerDialog', () {
    Future<void> open(WidgetTester tester, {String? current}) async {
      await tester.pumpWidget(
        MaterialApp(
          home: Builder(
            builder: (context) => TextButton(
              onPressed: () => showDialog<String>(
                context: context,
                builder: (_) => RenameServerDialog(
                  host: '192.168.1.20',
                  port: 45678,
                  currentName: current,
                ),
              ),
              child: const Text('buka'),
            ),
          ),
        ),
      );
      await tester.tap(find.text('buka'));
      await tester.pumpAndSettle();
      expect(find.text('192.168.1.20:45678'), findsOneWidget);
    }

    testWidgets('nama kosong → pesan error, dialog tetap terbuka', (
      tester,
    ) async {
      await open(tester, current: 'PC-01');
      await tester.enterText(find.byKey(RenameServerDialog.fieldKey), '   ');
      await tester.tap(find.byKey(RenameServerDialog.saveKey));
      await tester.pump();
      expect(find.text('Nama tidak boleh kosong'), findsOneWidget);
      expect(find.byType(RenameServerDialog), findsOneWidget);
    });

    testWidgets('nama valid → dialog menutup dengan nama itu', (tester) async {
      String? result;
      await tester.pumpWidget(
        MaterialApp(
          home: Builder(
            builder: (context) => TextButton(
              onPressed: () async {
                result = await showDialog<String>(
                  context: context,
                  builder: (_) => const RenameServerDialog(
                    host: '192.168.1.20',
                    port: 45678,
                    currentName: 'PC-01',
                  ),
                );
              },
              child: const Text('buka'),
            ),
          ),
        ),
      );
      await tester.tap(find.text('buka'));
      await tester.pumpAndSettle();
      expect(find.text('PC-01'), findsOneWidget); // terisi nama sekarang
      await tester.enterText(find.byKey(RenameServerDialog.fieldKey), 'PC-02');
      await tester.tap(find.byKey(RenameServerDialog.saveKey));
      await tester.pumpAndSettle();
      expect(find.byType(RenameServerDialog), findsNothing);
      expect(result, 'PC-02');
    });
  });

  group('ConnectedServersList', () {
    testWidgets('menampilkan nama alias + IP:port, tidak overflow di 360 px', (
      tester,
    ) async {
      await _pumpList(
        tester,
        phase: ConnectionPhase.connected,
        name: 'Ruang Multimedia Lantai Dua Gedung Barat',
      );
      expect(
        find.text('Ruang Multimedia Lantai Dua Gedung Barat'),
        findsOneWidget,
      );
      expect(find.textContaining(_serverId), findsOneWidget);
      expect(find.byKey(const Key('rename-server-$_serverId')), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets('ketuk nama → dialog ganti nama terbuka', (tester) async {
      await _pumpList(tester, phase: ConnectionPhase.connected);
      await tester.tap(find.byKey(const Key('rename-server-$_serverId')));
      await tester.pumpAndSettle();
      expect(find.byType(RenameServerDialog), findsOneWidget);
      expect(find.text('Ganti nama server'), findsOneWidget);
    });

    testWidgets('PC belum terhubung → tidak bisa diganti namanya', (
      tester,
    ) async {
      await _pumpList(tester, phase: ConnectionPhase.reconnecting);
      await tester.tap(find.byKey(const Key('rename-server-$_serverId')));
      await tester.pumpAndSettle();
      expect(find.byType(RenameServerDialog), findsNothing);
    });
  });
}
