import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:nsd/nsd.dart' as nsd;

import '../../core/logger/app_logger.dart';
import 'discovered_server.dart';

const mdnsServiceType = '_mediaserver._tcp';

enum MdnsScanState { stopped, scanning, error }

class MdnsScanResult {
  const MdnsScanResult({
    this.state = MdnsScanState.stopped,
    this.servers = const [],
    this.error,
  });

  final MdnsScanState state;
  final List<DiscoveredServer> servers;
  final String? error;

  MdnsScanResult copyWith({
    MdnsScanState? state,
    List<DiscoveredServer>? servers,
    String? error,
  }) =>
      MdnsScanResult(
        state: state ?? this.state,
        servers: servers ?? this.servers,
        error: error ?? this.error,
      );
}

/// Menelusuri server `_mediaserver._tcp` di jaringan lokal.
class MdnsScanner extends Notifier<MdnsScanResult> {
  nsd.Discovery? _discovery;

  @override
  MdnsScanResult build() {
    ref.keepAlive();
    ref.onDispose(() => stop());
    return const MdnsScanResult();
  }

  AppLogger get _log => ref.read(appLoggerProvider);

  /// Mulai (atau ulang) pemindaian.
  Future<void> start() async {
    await stop();
    state = const MdnsScanResult(state: MdnsScanState.scanning);
    try {
      _discovery = await nsd.startDiscovery(
        mdnsServiceType,
        autoResolve: true,
        ipLookupType: nsd.IpLookupType.v4,
      );
      _discovery!.addServiceListener(_onService);
      _log.info(LogSource.discovery, 'mDNS scan started: $mdnsServiceType');
    } on nsd.NsdError catch (e) {
      state = state.copyWith(state: MdnsScanState.error, error: e.toString());
      _log.error(LogSource.discovery, 'mDNS gagal: $e');
    } catch (e) {
      state = state.copyWith(state: MdnsScanState.error, error: e.toString());
      _log.error(LogSource.discovery, 'mDNS gagal: $e');
    }
  }

  /// Refresh: hentikan lalu mulai ulang.
  Future<void> refresh() async {
    state = const MdnsScanResult(state: MdnsScanState.scanning);
    await start();
  }

  Future<void> stop() async {
    final d = _discovery;
    _discovery = null;
    if (d != null) {
      try {
        await nsd.stopDiscovery(d);
      } catch (e) {
        _log.warn(LogSource.discovery, 'stopDiscovery gagal: $e');
      }
    }
    if (state.state != MdnsScanState.error) {
      state = const MdnsScanResult();
    }
  }

  void _onService(nsd.Service service, nsd.ServiceStatus status) {
    final server = DiscoveredServer.fromService(service);
    if (server == null) return;

    final servers = [...state.servers];
    final idx = servers.indexOf(server);
    if (status == nsd.ServiceStatus.lost) {
      if (idx >= 0) servers.removeAt(idx);
    } else if (idx >= 0) {
      servers[idx] = server;
    } else {
      servers.add(server);
      _log.info(LogSource.discovery, 'server ditemukan: ${server.displayName} (${server.wsUrl})');
    }
    state = state.copyWith(servers: servers);
  }
}

final mdnsScannerProvider =
    NotifierProvider<MdnsScanner, MdnsScanResult>(MdnsScanner.new);

/// Server hasil discovery + input manual yang digabung.
final discoveredServersProvider = Provider<List<DiscoveredServer>>((ref) {
  final scanned = ref.watch(mdnsScannerProvider).servers;
  final manual = ref.watch(manualServerProvider);
  if (manual == null) return scanned;
  if (scanned.contains(manual)) return scanned;
  return [...scanned, manual];
});

/// Server yang diketik manual oleh user.
class ManualServerNotifier extends Notifier<DiscoveredServer?> {
  @override
  DiscoveredServer? build() => null;

  void set(DiscoveredServer? server) => state = server;
}

final manualServerProvider =
    NotifierProvider<ManualServerNotifier, DiscoveredServer?>(ManualServerNotifier.new);
