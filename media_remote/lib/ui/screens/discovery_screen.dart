import 'package:flutter/material.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/config/session_store.dart';
import '../../core/database/server_dao.dart';
import '../../features/discovery/discovered_server.dart';
import '../../features/discovery/mdns_scanner.dart';
import '../../features/signaling/connection_manager.dart';
import '../../features/signaling/connection_state.dart';
import '../../features/signaling/signaling_client.dart';
import '../../features/pairing/pairing_qr.dart';
import '../theme/app_theme.dart';
import '../widgets/rename_server_dialog.dart';
import 'pairing_dialog.dart';
import 'qr_scan_screen.dart';

/// Halaman awal: cari server di jaringan, atau ketik IP manual.
class DiscoveryScreen extends ConsumerStatefulWidget {
  const DiscoveryScreen({super.key});

  /// Kunci field pencarian — dipakai test.
  static const searchFieldKey = Key('discovery-search');

  @override
  ConsumerState<DiscoveryScreen> createState() => _DiscoveryScreenState();
}

class _DiscoveryScreenState extends ConsumerState<DiscoveryScreen> {
  final _manualController = TextEditingController();
  final _searchController = TextEditingController();
  bool _autoTried = false;

  /// Server yang dicentang di mode multi-pilih.
  final Set<String> _selected = <String>{};

  /// Mode multi-pilih aktif.
  bool get _multiSelect => _selected.isNotEmpty;

  @override
  void initState() {
    super.initState();
    Future.microtask(() async {
      await ref.read(mdnsScannerProvider.notifier).start();
      await _tryAutoConnect();
    });
  }

  @override
  void dispose() {
    _manualController.dispose();
    _searchController.dispose();
    super.dispose();
  }

  /// Auto-connect bila hanya ada satu server yang tersimpan dan pernah pairing.
  Future<void> _tryAutoConnect() async {
    if (_autoTried) return;
    final saved = await ref.read(savedServersProvider.future);
    if (saved.length != 1) return;

    final session = ref.read(sessionStoreProvider);
    if (!await session.isPaired()) return;

    _autoTried = true;
    await _connectSaved(saved.first, silent: true);
  }

  /// Hubungkan ke PC tersimpan.
  ///
  /// Kalau server ini pernah pairing sebelumnya, coba dulu tanpa PIN — server
  /// menerima perangkat yang pernah tersambung (rememberPairing, 24 jam).
  /// Hanya kalau ditolak, baru dialog PIN dibuka.
  Future<void> _connectSaved(SavedServer server, {bool silent = false}) async {
    final mgr = ref.read(connectionManagerProvider.notifier);

    if (silent || _wasPaired(server)) {
      final phase = await mgr.connectAndAwait(
        host: server.host,
        port: server.port,
        pin: '',
      );
      if (phase == ConnectionPhase.connected) return;
      // Ditolak (PIN salah / diblokir) → lanjut ke dialog PIN.
      if (!mounted) return;
      _showSnack(_rejectMessage(mgr, server));
    }

    final session = ref.read(sessionStoreProvider);
    final initialName = await session.displayName();
    if (!mounted) return;
    final result = await showPairingDialog(
      context,
      initialName: initialName,
      subtitle:
          'Server ${server.name ?? server.host} (${server.host}:${server.port})\n'
          'Masukkan PIN 4 digit yang tampil di server.',
    );
    if (result == null) return;
    if (result.name.isNotEmpty) {
      await ref.read(sessionStoreProvider).setDisplayName(result.name);
    }
    await mgr.connect(host: server.host, port: server.port, pin: result.pin);
  }

  /// True bila server ini pernah berhasil pairing (punya token tersimpan).
  bool _wasPaired(SavedServer server) =>
      (server.sessionToken ?? '').isNotEmpty || server.lastConnectedAt != null;

  /// Pesan yang tepat setelah percobaan tanpa PIN ditolak.
  ///
  /// Kalau server menolak autentikasi → masukkan PIN. Kalau tidak ada
  /// jawaban sama sekali → masalah jaringan, bukan PIN.
  String _rejectMessage(ConnectionManager mgr, SavedServer server) {
    final conn = mgr.connection('${server.host}:${server.port}');
    if (conn?.authRejected == true) {
      return 'Server menolak koneksi tanpa PIN — masukkan PIN 4 digit.';
    }
    return 'Tidak bisa menghubungi server. Periksa IP/port dan Wi-Fi.';
  }

  /// Hubungkan ke server yang ditemukan mDNS (server baru).
  Future<void> _connect(
    DiscoveredServer server, {
    String? pin,
    String? name,
  }) async {
    final client = ref.read(signalingClientProvider.notifier);

    if (pin == null) {
      // Sudah pernah pairing dengan PC ini? coba tanpa PIN dulu.
      final mgr = ref.read(connectionManagerProvider.notifier);
      final phase = await _tryWithoutPin(server);
      if (phase == ConnectionPhase.connected) return;
      if (!mounted) return;
      if (phase == ConnectionPhase.failed &&
          mgr.connection('${server.host}:${server.port}')?.authRejected ==
              true) {
        _showSnack('Server menolak koneksi tanpa PIN — masukkan PIN 4 digit.');
      }

      final session = ref.read(sessionStoreProvider);
      final initialName = name ?? await session.displayName();
      if (!mounted) return;
      final result = await showPairingDialog(
        context,
        initialName: initialName,
        subtitle:
            'Server ${server.displayName} (${server.host}:${server.port})\n'
            'Masukkan PIN 4 digit yang tampil di server.',
      );
      if (result == null) return;
      if (result.name.isNotEmpty) {
        await ref.read(sessionStoreProvider).setDisplayName(result.name);
      }
      await client.connect(
        host: server.host,
        port: server.port,
        pin: result.pin,
      );
    } else {
      if (name != null && name.isNotEmpty) {
        await ref.read(sessionStoreProvider).setDisplayName(name);
      }
      await client.connect(host: server.host, port: server.port, pin: pin);
    }
  }

  /// Coba hubungkan tanpa PIN untuk server yang pernah pairing.
  ///
  /// Server menerima perangkat yang pernah tersambung (rememberPairing 24 jam),
  /// jadi tidak perlu minta PIN lagi. Mengembalikan fase hasil percobaan:
  /// `connected` berarti berhasil, `failed` berarti ditolak / tidak terjangkau.
  Future<ConnectionPhase> _tryWithoutPin(DiscoveredServer server) async {
    final saved = await ref.read(savedServersProvider.future);
    final match = saved
        .where((s) => s.host == server.host && s.port == server.port)
        .firstOrNull;
    if (match == null || !_wasPaired(match)) return ConnectionPhase.idle;

    final mgr = ref.read(connectionManagerProvider.notifier);
    return mgr.connectAndAwait(host: server.host, port: server.port, pin: '');
  }

  /// QR berisi host, port, PIN → langsung terhubung tanpa dialog PIN.
  Future<void> _scanQr() async {
    final qr = await Navigator.of(
      context,
    ).push<PairingQr>(MaterialPageRoute(builder: (_) => const QrScanScreen()));
    if (qr == null || !mounted) return;
    final server = DiscoveredServer(
      host: qr.host,
      port: qr.port,
      name: qr.name ?? qr.host,
    );
    ref.read(manualServerProvider.notifier).set(server);
    await _connect(server, pin: qr.pin);
  }

  void _submitManual() {
    final server = DiscoveredServer.fromManual(_manualController.text);
    if (server == null) {
      _showSnack(
        'Alamat tidak valid. Contoh: 192.168.1.10 atau 192.168.1.10:45678',
      );
      return;
    }
    ref.read(manualServerProvider.notifier).set(server);
    _manualController.clear();
    _connect(server);
  }

  Future<void> _deleteSaved(SavedServer server) async {
    if (server.id == null) return;
    await ref.read(serverDaoProvider).deleteById(server.id!);
    ref.invalidate(savedServersProvider);
    _showSnack('${server.name ?? server.host} dihapus dari daftar tersimpan');
  }

  void _showSnack(String message) {
    if (!mounted) return;
    ScaffoldMessenger.of(context)
        .showSnackBar(SnackBar(content: Text(message)));
  }

  /// True bila [query] cocok dengan nama atau host.
  static bool _matches(String query, String name, String host) {
    if (query.isEmpty) return true;
    final q = query.toLowerCase();
    return name.toLowerCase().contains(q) || host.toLowerCase().contains(q);
  }

  /// Tambah/hapus server dari pilihan multi-pilih.
  void _toggleSelect(String serverId) {
    setState(() {
      if (!_selected.remove(serverId)) _selected.add(serverId);
    });
  }

  /// Kosongkan pilihan multi-pilih.
  void _clearSelection() {
    if (_selected.isEmpty) return;
    setState(() => _selected.clear());
  }

  /// Hubungkan semua server yang dicentang sekaligus.
  ///
  /// PIN tidak diketahui untuk server yang baru ditemukan, jadi koneksi
  /// dicoba tanpa PIN — server yang pernah pairing menerima perangkatnya
  /// (24 jam). Server yang menolak dilaporkan sebagai gagal supaya operator
  /// tahu mana yang perlu PIN.
  Future<void> _connectSelected(
    List<SavedServer> saved,
    List<DiscoveredServer> found,
  ) async {
    final mgr = ref.read(connectionManagerProvider.notifier);
    final targets = <ServerTarget>[];
    for (final id in _selected) {
      final s = saved.where((e) => '${e.host}:${e.port}' == id).firstOrNull;
      if (s != null) {
        targets.add(ServerTarget(host: s.host, port: s.port));
        continue;
      }
      final d = found.where((e) => '${e.host}:${e.port}' == id).firstOrNull;
      if (d != null) targets.add(ServerTarget(host: d.host, port: d.port));
    }
    if (targets.isEmpty) return;

    _showSnack('Menghubungkan ${targets.length} PC…');
    final result = await mgr.connectMany(targets);
    if (!mounted) return;
    final ok = result.connected.length;
    final failed = result.failed.length;
    _showSnack(
      failed == 0
          ? '$ok PC terhubung'
          : '$ok PC terhubung, $failed gagal (perlu PIN?)',
    );
    _clearSelection();
  }

  @override
  Widget build(BuildContext context) {
    final scan = ref.watch(mdnsScannerProvider);
    final servers = ref.watch(discoveredServersProvider);
    final connection = ref.watch(signalingClientProvider);
    final savedAsync = ref.watch(savedServersProvider);
    final query = _searchController.text.trim();

    ref.listen(signalingClientProvider, (prev, next) {
      if (next.phase == ConnectionPhase.failed && next.lastError != null) {
        _showSnack(next.lastError!);
      }
    });

    final saved = savedAsync.value ?? const <SavedServer>[];

    return Scaffold(
      appBar: AppBar(
        title: Text(
          _multiSelect ? '${_selected.length} dipilih' : 'NSVC Remote Server',
        ),
        actions: [
          if (_multiSelect) ...[
            IconButton(
              tooltip: 'Hubungkan semua yang dipilih',
              onPressed: () => _connectSelected(saved, servers),
              icon: const Icon(LucideIcons.link),
            ),
            IconButton(
              tooltip: 'Batal pilih',
              onPressed: _clearSelection,
              icon: const Icon(LucideIcons.x),
            ),
          ] else
            IconButton(
              tooltip: 'Scan ulang',
              onPressed: () => ref.read(mdnsScannerProvider.notifier).refresh(),
              icon: const Icon(LucideIcons.refreshCw),
            ),
        ],
      ),
      body: SafeArea(
        // Sliver supaya 100+ server dibangun lazily — hanya item yang terlihat
        // yang di-build.
        child: Align(
          alignment: Alignment.topCenter,
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 720),
            child: CustomScrollView(
              slivers: [
                SliverToBoxAdapter(
                  child: Padding(
                    padding: const EdgeInsets.fromLTRB(
                      AppSpacing.lg,
                      AppSpacing.lg,
                      AppSpacing.lg,
                      0,
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        _StatusCard(connection: connection),
                        const SizedBox(height: AppSpacing.md),
                        TextField(
                          key: DiscoveryScreen.searchFieldKey,
                          controller: _searchController,
                          style: const TextStyle(color: AppColors.text),
                          decoration: const InputDecoration(
                            hintText: 'Cari nama atau IP…',
                            hintStyle: TextStyle(
                              color: AppColors.textSecondary,
                            ),
                            prefixIcon: Icon(
                              LucideIcons.search,
                              color: AppColors.textSecondary,
                            ),
                          ),
                          onChanged: (_) => setState(() {}),
                        ),
                      ],
                    ),
                  ),
                ),

                // ── PC Tersimpan ──────────────────────────────────────────────
                SliverToBoxAdapter(
                  child: Padding(
                    padding: const EdgeInsets.fromLTRB(
                      AppSpacing.lg,
                      AppSpacing.lg,
                      AppSpacing.lg,
                      AppSpacing.sm,
                    ),
                    child: Text(
                      'PC Tersimpan',
                      style: Theme.of(context).textTheme.titleMedium
                          ?.copyWith(color: AppColors.text),
                    ),
                  ),
                ),
                if (saved.isEmpty)
                  const SliverToBoxAdapter(child: SizedBox.shrink())
                else
                  SliverList.builder(
                    itemCount: saved.length,
                    itemBuilder: (context, index) {
                      final s = saved[index];
                      if (!_matches(query, s.name ?? '', s.host)) {
                        return const SizedBox.shrink();
                      }
                      final id = '${s.host}:${s.port}';
                      return _SavedServerTile(
                        server: s,
                        selected: _selected.contains(id),
                        selectionMode: _multiSelect,
                        onTap: () =>
                            _multiSelect ? _toggleSelect(id) : _connectSaved(s),
                        onLongPress: () => _toggleSelect(id),
                        onDelete: () => _deleteSaved(s),
                        onRename: () => renameServerWithDialog(
                          context,
                          ref,
                          serverId: id,
                          host: s.host,
                          port: s.port,
                          currentName: s.name,
                        ),
                      );
                    },
                  ),

                // ── Ditemukan di Jaringan ─────────────────────────────────────
                SliverToBoxAdapter(
                  child: Padding(
                    padding: const EdgeInsets.fromLTRB(
                      AppSpacing.lg,
                      AppSpacing.lg,
                      AppSpacing.lg,
                      AppSpacing.sm,
                    ),
                    child: Text(
                      'Server di jaringan',
                      style: Theme.of(context).textTheme.titleMedium
                          ?.copyWith(color: AppColors.text),
                    ),
                  ),
                ),
                if (scan.state == MdnsScanState.scanning && servers.isEmpty)
                  const SliverToBoxAdapter(
                    child: Padding(
                      padding: EdgeInsets.symmetric(vertical: AppSpacing.xl),
                      child: Center(child: CircularProgressIndicator()),
                    ),
                  )
                else if (servers.isEmpty)
                  SliverToBoxAdapter(
                    child: Padding(
                      padding: const EdgeInsets.symmetric(
                        horizontal: AppSpacing.lg,
                      ),
                      child: Card(
                        child: Padding(
                          padding: const EdgeInsets.all(AppSpacing.lg),
                          child: Column(
                            children: [
                              const Icon(
                                LucideIcons.radar,
                                size: 36,
                                color: AppColors.textSecondary,
                              ),
                              const SizedBox(height: AppSpacing.sm),
                              const Text(
                                'Server tidak ditemukan.\n'
                                'Pastikan HP dan server di Wi-Fi yang sama, lalu ketik IP manual di bawah.',
                                textAlign: TextAlign.center,
                                style: TextStyle(
                                  color: AppColors.textSecondary,
                                  fontSize: 13,
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                    ),
                  )
                else
                  SliverList.builder(
                    itemCount: servers.length,
                    itemBuilder: (context, index) {
                      final s = servers[index];
                      if (!_matches(query, s.displayName, s.host)) {
                        return const SizedBox.shrink();
                      }
                      final id = '${s.host}:${s.port}';
                      return _ServerTile(
                        server: s,
                        selected: _selected.contains(id),
                        selectionMode: _multiSelect,
                        onTap: () =>
                            _multiSelect ? _toggleSelect(id) : _connect(s),
                        onLongPress: () => _toggleSelect(id),
                      );
                    },
                  ),

                // ── Hubungkan Manual ──────────────────────────────────────────
                SliverToBoxAdapter(
                  child: Padding(
                    padding: const EdgeInsets.fromLTRB(
                      AppSpacing.lg,
                      AppSpacing.xl,
                      AppSpacing.lg,
                      AppSpacing.lg,
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          'Hubungkan manual',
                          style: Theme.of(context).textTheme.titleMedium
                              ?.copyWith(color: AppColors.text),
                        ),
                        const SizedBox(height: AppSpacing.sm),
                        Row(
                          children: [
                            Expanded(
                              child: TextField(
                                controller: _manualController,
                                style: const TextStyle(color: AppColors.text),
                                keyboardType: TextInputType.url,
                                decoration: const InputDecoration(
                                  hintText: '192.168.1.10:45678',
                                  hintStyle: TextStyle(
                                    color: AppColors.textSecondary,
                                  ),
                                ),
                                onSubmitted: (_) => _submitManual(),
                              ),
                            ),
                            const SizedBox(width: AppSpacing.sm),
                            FilledButton(
                              onPressed: _submitManual,
                              child: const Text('Hubungkan'),
                            ),
                          ],
                        ),
                        const SizedBox(height: AppSpacing.sm),
                        OutlinedButton.icon(
                          icon: const Icon(LucideIcons.qrCode),
                          label: const Text('Pindai QR dari server'),
                          onPressed: _scanQr,
                        ),
                        const SizedBox(height: AppSpacing.md),
                        const Text(
                          'Catatan: emulator Android tidak bisa melihat mDNS di LAN. '
                          'Gunakan input IP manual.',
                          style: TextStyle(
                            color: AppColors.textSecondary,
                            fontSize: 12,
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _StatusCard extends StatelessWidget {
  const _StatusCard({required this.connection});
  final SignalingStatus connection;

  @override
  Widget build(BuildContext context) {
    final color = switch (connection.phase) {
      ConnectionPhase.connected => AppColors.success,
      ConnectionPhase.failed => AppColors.onAir,
      ConnectionPhase.kicked => AppColors.onAir,
      ConnectionPhase.reconnecting => AppColors.warning,
      _ => AppColors.textSecondary,
    };
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(AppSpacing.lg),
        child: Row(
          children: [
            Container(
              width: 12,
              height: 12,
              decoration: BoxDecoration(color: color, shape: BoxShape.circle),
            ),
            const SizedBox(width: AppSpacing.md),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    connection.statusText,
                    style: const TextStyle(
                      color: AppColors.text,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                  if (connection.host != null)
                    Text(
                      '${connection.host}:${connection.port}',
                      style: const TextStyle(
                        color: AppColors.textSecondary,
                        fontSize: 12,
                      ),
                    ),
                ],
              ),
            ),
            if (connection.isBusy && connection.nextRetrySeconds != null)
              Text(
                'retry ${connection.nextRetrySeconds}s',
                style: const TextStyle(color: AppColors.warning, fontSize: 12),
              ),
          ],
        ),
      ),
    );
  }
}

/// Tile untuk PC tersimpan di SQLite — bisa di-swipe untuk hapus.
class _SavedServerTile extends StatelessWidget {
  const _SavedServerTile({
    required this.server,
    required this.onTap,
    required this.onDelete,
    this.onRename,
    this.onLongPress,
    this.selected = false,
    this.selectionMode = false,
  });

  final SavedServer server;
  final VoidCallback onTap;
  final VoidCallback onDelete;

  /// Ikon pensil → ganti nama alias server (di PC dan semua HP).
  final VoidCallback? onRename;

  /// Tekan-tahan → masuk mode multi-pilih.
  final VoidCallback? onLongPress;

  final bool selected;
  final bool selectionMode;

  String _formatLastConnected(DateTime? dt) {
    if (dt == null) return '';
    final diff = DateTime.now().difference(dt);
    if (diff.inMinutes < 60) return '${diff.inMinutes} menit lalu';
    if (diff.inHours < 24) return '${diff.inHours} jam lalu';
    return '${diff.inDays} hari lalu';
  }

  @override
  Widget build(BuildContext context) {
    final lastConnected = _formatLastConnected(server.lastConnectedAt);
    return Padding(
      padding: const EdgeInsets.only(bottom: AppSpacing.sm),
      child: Dismissible(
        key: ValueKey('saved_${server.host}_${server.port}'),
        direction: DismissDirection.endToStart,
        background: Container(
          alignment: Alignment.centerRight,
          padding: const EdgeInsets.only(right: AppSpacing.lg),
          decoration: BoxDecoration(
            color: AppColors.onAir,
            borderRadius: BorderRadius.circular(12),
          ),
          child: const Icon(LucideIcons.trash, color: Colors.white),
        ),
        confirmDismiss: (_) async {
          onDelete();
          return false; // FutureProvider sudah direfresh — Dismissible tidak perlu hapus widget
        },
        child: Card(
          child: ListTile(
            leading: Icon(
              selectionMode ? LucideIcons.checkSquare : LucideIcons.square,
              color: selected ? AppColors.accent : AppColors.textSecondary,
            ),
            title: Text(
              server.name ?? server.host,
              style: const TextStyle(color: AppColors.text),
            ),
            subtitle: Text(
              '${server.host}:${server.port}'
              '${lastConnected.isNotEmpty ? '  •  $lastConnected' : ''}',
              style: const TextStyle(
                color: AppColors.textSecondary,
                fontSize: 12,
              ),
            ),
            trailing: selectionMode
                ? null
                : Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      if (onRename != null)
                        IconButton(
                          key: Key('rename-saved-${server.key}'),
                          tooltip: 'Ganti nama server',
                          onPressed: onRename,
                          icon: const Icon(
                            LucideIcons.pencil,
                            size: 18,
                            color: AppColors.textSecondary,
                          ),
                        ),
                      const Icon(
                        LucideIcons.chevronRight,
                        color: AppColors.textSecondary,
                      ),
                    ],
                  ),
            onTap: onTap,
            onLongPress: onLongPress,
          ),
        ),
      ),
    );
  }
}

class _ServerTile extends StatelessWidget {
  const _ServerTile({
    required this.server,
    required this.onTap,
    this.onLongPress,
    this.selected = false,
    this.selectionMode = false,
  });

  final DiscoveredServer server;
  final VoidCallback onTap;

  /// Tekan-tahan → masuk mode multi-pilih.
  final VoidCallback? onLongPress;

  final bool selected;
  final bool selectionMode;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(bottom: AppSpacing.sm),
      child: Card(
        child: ListTile(
          leading: Icon(
            selectionMode ? LucideIcons.checkSquare : LucideIcons.square,
            color: selected ? AppColors.accent : AppColors.textSecondary,
          ),
          title: Text(
            server.displayName,
            style: const TextStyle(color: AppColors.text),
          ),
          subtitle: Text(
            '${server.host}:${server.port}',
            style: const TextStyle(
              color: AppColors.textSecondary,
              fontSize: 12,
            ),
          ),
          trailing: selectionMode
              ? null
              : const Icon(
                  LucideIcons.chevronRight,
                  color: AppColors.textSecondary,
                ),
          onTap: onTap,
          onLongPress: onLongPress,
        ),
      ),
    );
  }
}
