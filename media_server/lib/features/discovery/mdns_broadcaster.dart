import 'dart:convert';
import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:nsd/nsd.dart' as nsd;

import '../../core/logger/app_logger.dart';

const mdnsServiceType = '_mediaserver._tcp';

enum MdnsState { stopped, running, error }

class MdnsStatus {
  const MdnsStatus({
    this.state = MdnsState.stopped,
    this.serviceName,
    this.error,
  });
  final MdnsState state;
  final String? serviceName;
  final String? error;
}

/// Mendaftarkan layanan `_mediaserver._tcp` agar HP menemukan server.
class MdnsBroadcaster extends Notifier<MdnsStatus> {
  nsd.Registration? _registration;

  @override
  MdnsStatus build() {
    ref.keepAlive();
    // Saat provider dibuang Riverpod melarang mengubah `state`, jadi di sini
    // hanya registrasi mDNS yang dilepas (tanpa menyentuh state).
    ref.onDispose(_unregister);
    return const MdnsStatus();
  }

  AppLogger get _log => ref.read(loggerProvider.notifier);

  Future<void> start({required String serverName, required int port}) async {
    await stop();
    if (Platform.environment['NSVC_DISABLE_MDNS'] == '1') {
      _log.info(LogSource.mdns, 'mDNS dinonaktifkan lewat NSVC_DISABLE_MDNS');
      return;
    }

    final host = Platform.localHostname.split('.').first;
    final name = serverName.isEmpty ? 'MediaServer-$host' : serverName;
    try {
      _registration = await nsd.register(
        nsd.Service(
          name: name,
          type: mdnsServiceType,
          port: port,
          txt: {'ver': utf8.encode('1'), 'name': utf8.encode(host)},
        ),
      );
      state = MdnsStatus(
        state: MdnsState.running,
        serviceName: _registration!.service.name,
      );
      _log.info(
        LogSource.mdns,
        'mDNS aktif: ${_registration!.service.name} $mdnsServiceType:$port',
      );
    } catch (e) {
      state = MdnsStatus(state: MdnsState.error, error: e.toString());
      _log.error(LogSource.mdns, 'gagal register mDNS: $e');
    }
  }

  /// Lepas registrasi mDNS tanpa mengubah `state` (aman dipanggil saat dispose).
  Future<void> _unregister() async {
    final r = _registration;
    _registration = null;
    if (r == null) return;
    try {
      await nsd.unregister(r);
      _log.info(LogSource.mdns, 'mDNS berhenti');
    } catch (e) {
      _log.warn(LogSource.mdns, 'unregister gagal: $e');
    }
  }

  Future<void> stop() async {
    await _unregister();
    state = const MdnsStatus();
  }
}

final mdnsProvider = NotifierProvider<MdnsBroadcaster, MdnsStatus>(
  MdnsBroadcaster.new,
);
