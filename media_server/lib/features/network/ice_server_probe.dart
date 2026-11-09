import 'dart:async';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

/// Hasil uji satu URL ICE server.
class IceProbeResult {
  const IceProbeResult({required this.ok, required this.message, this.rttMs});
  final bool ok;
  final String message;
  final int? rttMs;
}

/// Bagian URL ICE (`stun:host:port`, `turn:host:port?transport=tcp`).
class IceUrl {
  const IceUrl({
    required this.scheme,
    required this.host,
    required this.port,
    required this.transport,
  });

  /// `stun`, `stuns`, `turn`, `turns`.
  final String scheme;
  final String host;
  final int port;

  /// `udp` atau `tcp`.
  final String transport;

  bool get isTurn => scheme == 'turn' || scheme == 'turns';
  bool get isTls => scheme == 'stuns' || scheme == 'turns';

  /// Parse URL ICE; null kalau formatnya salah.
  static IceUrl? parse(String raw) {
    final text = raw.trim();
    final m = RegExp(r'^(stuns?|turns?):([^?]+?)(?::(\d{1,5}))?(?:\?transport=(udp|tcp))?$',
            caseSensitive: false)
        .firstMatch(text);
    if (m == null) return null;
    final scheme = m.group(1)!.toLowerCase();
    var host = m.group(2)!;
    if (host.isEmpty || host.contains(' ') || host.contains('/')) return null;
    if (host.startsWith('[') && host.endsWith(']')) host = host.substring(1, host.length - 1);
    final tls = scheme == 'stuns' || scheme == 'turns';
    final port = m.group(3) == null ? (tls ? 5349 : 3478) : int.parse(m.group(3)!);
    if (port < 1 || port > 65535) return null;
    final transport = (m.group(4) ?? (tls ? 'tcp' : 'udp')).toLowerCase();
    return IceUrl(scheme: scheme, host: host, port: port, transport: transport);
  }
}

/// Uji keterjangkauan ICE server tanpa membuat PeerConnection.
///
/// UDP: kirim STUN Binding Request (RFC 5389) dan tunggu Binding Response.
/// coturn juga menjawab Binding di port TURN. TCP/TLS: cukup cek koneksi
/// TCP terbuka (kredensial TURN tidak diuji di sini).
class IceServerProbe {
  const IceServerProbe({this.timeout = const Duration(seconds: 3)});

  final Duration timeout;

  static const _magicCookie = 0x2112A442;

  Future<IceProbeResult> probe(String url) async {
    final parsed = IceUrl.parse(url);
    if (parsed == null) {
      return const IceProbeResult(ok: false, message: 'format URL salah');
    }
    try {
      return parsed.transport == 'udp' ? await _probeUdp(parsed) : await _probeTcp(parsed);
    } on SocketException catch (e) {
      return IceProbeResult(ok: false, message: 'gagal: ${e.message}');
    } on TimeoutException {
      return const IceProbeResult(ok: false, message: 'tidak ada jawaban (timeout)');
    }
  }

  Future<IceProbeResult> _probeTcp(IceUrl url) async {
    final sw = Stopwatch()..start();
    final socket = await Socket.connect(url.host, url.port, timeout: timeout);
    sw.stop();
    socket.destroy();
    return IceProbeResult(
      ok: true,
      message: 'port TCP terbuka',
      rttMs: sw.elapsedMilliseconds,
    );
  }

  Future<IceProbeResult> _probeUdp(IceUrl url) async {
    final addresses = await InternetAddress.lookup(url.host).timeout(timeout);
    if (addresses.isEmpty) {
      return const IceProbeResult(ok: false, message: 'host tidak ditemukan');
    }
    final target = addresses.first;
    final bind = target.type == InternetAddressType.IPv6
        ? InternetAddress.anyIPv6
        : InternetAddress.anyIPv4;
    final socket = await RawDatagramSocket.bind(bind, 0);
    final txId = _randomTxId();
    final completer = Completer<IceProbeResult>();
    final sw = Stopwatch()..start();

    final sub = socket.listen((event) {
      if (event != RawSocketEvent.read) return;
      final dg = socket.receive();
      if (dg == null || completer.isCompleted) return;
      if (isBindingSuccess(dg.data, txId)) {
        sw.stop();
        completer.complete(IceProbeResult(
          ok: true,
          message: 'STUN menjawab',
          rttMs: sw.elapsedMilliseconds,
        ));
      }
    });

    try {
      socket.send(buildBindingRequest(txId), target, url.port);
      return await completer.future.timeout(timeout);
    } finally {
      await sub.cancel();
      socket.close();
    }
  }

  static Uint8List _randomTxId() {
    final rng = Random.secure();
    return Uint8List.fromList(List<int>.generate(12, (_) => rng.nextInt(256)));
  }

  /// STUN Binding Request: header 20 byte, tanpa atribut.
  static Uint8List buildBindingRequest(Uint8List txId) {
    final b = ByteData(20)
      ..setUint16(0, 0x0001)
      ..setUint16(2, 0)
      ..setUint32(4, _magicCookie);
    final out = b.buffer.asUint8List();
    out.setRange(8, 20, txId);
    return out;
  }

  /// True kalau [data] adalah Binding Success Response untuk [txId].
  static bool isBindingSuccess(Uint8List data, Uint8List txId) {
    if (data.length < 20) return false;
    final b = ByteData.sublistView(data);
    if (b.getUint16(0) != 0x0101) return false;
    if (b.getUint32(4) != _magicCookie) return false;
    for (var i = 0; i < 12; i++) {
      if (data[8 + i] != txId[i]) return false;
    }
    return true;
  }
}
