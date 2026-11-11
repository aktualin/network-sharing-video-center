import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/config/config_store.dart';
import '../../core/network/server_service.dart';
import '../pairing/pin_controller.dart';

/// Identitas node relay PC ini: `ip:port` seperti yang dipakai HP.
///
/// Port yang dipakai adalah port yang **benar-benar terikat** (`boundPort`),
/// bukan `cfg.port`, karena `ServerService` bisa memilih port lain saat port
/// pilihan sedang dipakai. Alamat IP memakai preferensi yang sama dengan QR
/// dan sidebar (`lanAddressProvider`).
Future<String> selfNodeId(Ref ref) async {
  final ip = await ref.read(lanAddressProvider.future);
  final port = _boundPort(ref);
  return '$ip:$port';
}

/// Semua bentuk alamat yang mungkin dipakai HP untuk menyebut PC ini.
///
/// HP bisa menghubungi lewat IP (QR / input manual) **atau** hostname mDNS
/// (`nama-pc.local`), jadi pencocokan field `to` tidak boleh hanya memakai
/// IP. Port selalu ikut dibandingkan karena banyak PC memakai port default
/// yang sama.
Future<Set<String>> selfNodeIds(Ref ref) async {
  final ip = await ref.read(lanAddressProvider.future);
  final host = Platform.localHostname.split('.').first;
  return nodeIdsFor(ip: ip, hostname: host, port: _boundPort(ref));
}

/// Bentuk alamat yang dianggap "PC ini" (fungsi murni, mudah diuji).
Set<String> nodeIdsFor({
  required String ip,
  required String hostname,
  required int port,
}) => {'$ip:$port', '$hostname:$port', '$hostname.local:$port'};

int _boundPort(Ref ref) =>
    ref.read(serverServiceProvider).boundPort ??
    ref.read(configValueProvider).port;
