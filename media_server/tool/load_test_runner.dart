// Uji beban & chaos (Stage 7) tanpa 100 mesin fisik.
//
// Script ini menyalakan proses `headless_server` sungguhan (signaling + HTTP
// + mDNS tanpa UI) lalu:
//
//   [Hub headless] <-WS- [N klien in-process]        (fase signaling)
//   [Hub headless] <-WS- [HP palsu] -WS-> [Node 1..M] (fase tree)
//   [Hub A] <-WS- [HP palsu] -WS-> [Hub B]            (fase failover)
//
// Yang diukur:
//
//   * ramp koneksi: waktu sampai semua klien terautentikasi;
//   * latensi signaling server ke klien (satu arah; jam server dan klien
//     sama karena satu mesin) → p50 / p95 / p99;
//   * latensi fan-out nyata: satu `file_uploaded` (lewat antrean ber-rate
//     limit Stage 6) sampai diterima semua klien;
//   * CPU/RSS tiap proses server selama tiap fase;
//   * pembentukan tree relay + waktu pemulihan setelah sebagian node mati;
//   * simulasi Wi-Fi putus (socket WS ditutup N detik) + waktu reconnect;
//   * failover: kill hub utama → berapa lama backup dipromosikan.
//
// Jalankan dari `media_server/` (binary headless harus sudah di-build):
//
//   flutter build macos --release -t tool/headless_server.dart
//   dart run tool/load_test_runner.dart --clients 100 --nodes 4
//
// Opsi: --clients N, --nodes M, --mode signaling|tree|failover|all,
//       --binary PATH, --port-base P, --pin PIN, --out DIR,
//       --kill-nodes K, --outage-s S, --measure-s S, --timeout-s S, --keep
//
// Script ini hanya memakai dart:io — tidak mengimpor Flutter.
import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'load_test_config.dart';

Future<void> main(List<String> args) async {
  final LoadTestOptions? opts;
  try {
    opts = LoadTestOptions.parse(args);
  } on FormatException catch (e) {
    stderr.writeln(e.message);
    _usage();
    exit(64);
  }
  if (opts == null) {
    _usage();
    exit(64);
  }
  final code = await _Runner(opts).execute();
  exit(code);
}

void _usage() {
  stdout.writeln(
    'usage: dart run tool/load_test_runner.dart [options]\n'
    '\n'
    '  --clients N     jumlah klien WS in-process ke hub (default 100)\n'
    '  --nodes M       jumlah proses headless node relay (default 0)\n'
    '  --mode MODE     signaling | tree | failover | all (default all)\n'
    '  --binary PATH   binary headless (default: build/macos/.../Release)\n'
    '  --port-base P   port dasar (default 47200)\n'
    '  --pin PIN       PIN pairing (default 1234)\n'
    '  --out DIR       folder hasil JSON/CSV (default build/load_test)\n'
    '  --kill-nodes K  jumlah node acak yang dibunuh saat fase tree\n'
    '  --outage-s S    lama socket WS diputus saat simulasi Wi-Fi putus\n'
    '  --measure-s S   lama pengukuran latensi (default 10)\n'
    '  --timeout-s S   batas tunggu per fase (default 120)\n'
    '  --keep          jangan hapus folder data sementara\n',
  );
}

// ---------------------------------------------------------------------------
// Proses server headless
// ---------------------------------------------------------------------------

class _Server {
  _Server({
    required this.label,
    required this.port,
    required this.isHub,
    required this.dataDir,
    required this.logFile,
    this.fanout = 200,
    this.backupHubId,
    this.operatorDevices = const [],
  });

  final String label;
  final int port;
  final bool isHub;
  final Directory dataDir;
  final File logFile;
  final int fanout;
  final String? backupHubId;
  final List<String> operatorDevices;

  Process? process;
  String? address;
  Completer<String>? _ready;
  String _stdoutTail = '';
  String _outputTail = '';

  String get httpBase => 'http://$address';
  String get wsUrl => 'ws://$address/ws';
  String get id => address ?? '$label:$port';

  Future<void> start(String binary, String pin) async {
    await dataDir.create(recursive: true);
    File('${dataDir.path}/config.json').writeAsStringSync(
      jsonEncode({
        'serverName': label,
        'port': port,
        'relayHubEnabled': isHub,
        if (isHub) 'maxRelayLeaves': fanout,
        if (backupHubId != null) 'relayBackupHubId': backupHubId,
        if (operatorDevices.isNotEmpty) 'operatorDevices': operatorDevices,
      }),
    );
    _ready = Completer<String>();
    process = await Process.start(
      File(binary).absolute.path,
      const [],
      workingDirectory: File(binary).absolute.parent.path,
      environment: {
        'NSVC_PORT': '$port',
        'NSVC_NAME': label,
        'NSVC_DATA_DIR': dataDir.absolute.path,
        'NSVC_PIN': pin,
        // Load-test clients connect directly over localhost; mDNS is unrelated
        // and can block startup on hosted runners without a usable multicast interface.
        'NSVC_DISABLE_MDNS': '1',
      },
    );
    final sink = logFile.openWrite();
    process!.stdout.listen((data) => _recordOutput(data, sink, isStdout: true));
    process!.stderr.listen((data) => _recordOutput(data, sink));
    unawaited(process!.exitCode.then((_) => sink.close()));
  }

  void _recordOutput(List<int> data, IOSink sink, {bool isStdout = false}) {
    sink.add(data);
    unawaited(sink.flush());

    final text = utf8.decode(data, allowMalformed: true);
    _outputTail = _appendTail(_outputTail, text);
    if (!isStdout) return;

    _stdoutTail = _appendTail(_stdoutTail, text);
    final match = RegExp(r'alamat\s*:\s*([^\s:]+):(\d+)')
        .firstMatch(_stdoutTail);
    final ready = _ready;
    if (_stdoutTail.contains('headless server siap') &&
        match != null &&
        ready != null &&
        !ready.isCompleted) {
      ready.complete('${match.group(1)}:${match.group(2)}');
    }
  }

  String _appendTail(String current, String text) {
    const maxLength = 16 * 1024;
    final combined = '$current$text';
    return combined.length <= maxLength
        ? combined
        : combined.substring(combined.length - maxLength);
  }

  Future<void> waitReady(Duration timeout) async {
    final ready = _ready;
    final child = process;
    if (ready == null || child == null) {
      throw StateError('$label process was not started');
    }

    final reportedAddress =
        await Future.any<String>([
          ready.future,
          child.exitCode.then<String>((code) {
            throw StateError(
              '$label exited with code $code before readiness\n'
              '${_tail(_outputTail, 12)}',
            );
          }),
        ]).timeout(
          timeout,
          onTimeout: () => throw StateError(
            '$label tidak siap dalam ${timeout.inSeconds}s\n'
            '${_tail(_outputTail, 12)}',
          ),
        );
    final match = RegExp(r'^([^\s:]+):(\d+)$').firstMatch(reportedAddress);
    if (match == null) {
      throw StateError('$label reported an invalid address: $reportedAddress');
    }
    final boundPort = int.tryParse(match.group(2) ?? '') ?? port;
    if (boundPort != port) {
      throw StateError(
        '$label memakai port $boundPort, bukan $port — '
        'port sudah dipakai proses lain',
      );
    }
    address = '${match.group(1)}:$port';
  }

  Future<void> stop() async {
    final p = process;
    if (p == null) return;
    p.kill(ProcessSignal.sigterm);
    try {
      await p.exitCode.timeout(const Duration(seconds: 5));
    } on TimeoutException {
      p.kill(ProcessSignal.sigkill);
    }
  }

  /// PID proses (untuk sampling CPU/RSS).
  int? get pid => process?.pid;
}

String _tail(String text, int lines) {
  final parts = text.trimRight().split('\n');
  return parts.sublist(max(0, parts.length - lines)).join('\n');
}

// ---------------------------------------------------------------------------
// Klien WebSocket in-process
// ---------------------------------------------------------------------------

/// Klien uji: hello lalu token, membalas ping, mengukur latensi satu arah.
///
/// Server dan klien berada di mesin yang sama, jadi selisih jam
/// `sekarang - t` pada payload ping adalah ukuran latensi yang sah (jam
/// berbeda mustahil terjadi di satu host).
class _Client {
  _Client(this.server, {required this.deviceId});

  final _Server server;
  final String deviceId;

  WebSocket? socket;
  bool closed = false;
  String? token;
  DateTime? authenticatedAt;
  Completer<void> authed = Completer<void>();

  /// Sampel latensi server ke klien (ms).
  final List<int> latencySamples = [];

  /// Waktu (epoch ms) saat menerima `file_uploaded` — untuk mengukur fan-out.
  final List<int> fileUploadedAt = [];

  /// Waktu (epoch ms) saat menerima `stage_snapshot`.
  final List<int> stageSnapshotAt = [];

  int pings = 0;

  /// Alamat server yang youthful dipakai (`host:port`).
  String get address => server.address!;

  /// Callback untuk pesan yang perlu ditangani_phone (mis. penugasan).
  void Function(Map<String, dynamic> msg)? router;

  /// Callback saat koneksi ditutup (dipakai untuk deteksi PC mati).
  void Function()? onClosed;

  void send(Map<String, dynamic> payload) {
    final ws = socket;
    if (closed || ws == null || ws.readyState != WebSocket.open) return;
    ws.add(jsonEncode(payload));
  }

  Future<void> open() async {
    final ws = await WebSocket.connect(server.wsUrl)
        .timeout(const Duration(seconds: 10));
    socket = ws;
    ws.listen(
      _onData,
      onError: (Object e) => stderr.writeln('WS $deviceId error: $e'),
      onDone: () {
        closed = true;
        if (!authed.isCompleted) {
          authed.completeError(
            StateError('koneksi $deviceId ditutup sebelum hello_ack'),
          );
        }
        onClosed?.call();
      },
    );
  }

  Future<void> hello(String pin) async {
    send({
      'v': 2,
      'type': 'hello',
      'id': _nextId(),
      'payload': {
        'pin': pin,
        'deviceId': deviceId,
        'name': deviceId,
        'model': 'load_test_runner',
        'osVersion': 'macos',
        'appVersion': '0.0.1',
        'capabilities': {'video': true, 'audio': false, 'files': true},
      },
    });
    await authed.future.timeout(const Duration(seconds: 15));
    authenticatedAt = DateTime.now();
  }

  void _onData(dynamic data) {
    if (data is! String) return;
    final Map<String, dynamic> msg;
    try {
      msg = Map<String, dynamic>.from(jsonDecode(data) as Map);
    } catch (_) {
      return;
    }
    final type = msg['type'] as String? ?? '';
    final payload = (msg['payload'] as Map?) ?? const <String, dynamic>{};

    switch (type) {
      case 'hello_ack':
        token = payload['sessionToken'] as String?;
        if (!authed.isCompleted) authed.complete();
      case 'ping':
        pings++;
        final t = payload['t'];
        if (t is int) {
          final latency = DateTime.now().millisecondsSinceEpoch - t;
          if (latency >= 0 && latency < 60000) latencySamples.add(latency);
        }
        send({
          'v': 2,
          'type': 'pong',
          'id': _nextId(),
          'token': token,
          'payload': {'t': t ?? 0, 'replyTo': msg['id']},
        });
      case 'error':
        stderr.writeln('ERROR dari ${server.label}: $payload');
      case 'file_uploaded':
        fileUploadedAt.add(DateTime.now().millisecondsSinceEpoch);
      case 'stage_snapshot':
        stageSnapshotAt.add(DateTime.now().millisecondsSinceEpoch);
      default:
        break;
    }
    router?.call(msg);
  }

  /// Tutup lalu sambung ulang (simulasi Wi-Fi putus).
  Future<void> reconnect(String pin) async {
    await close();
    closed = false;
    token = null;
    authed = Completer<void>();
    await open();
    await hello(pin);
  }

  Future<void> close() async {
    closed = true;
    await socket?.close();
  }
}

// ---------------------------------------------------------------------------
// HP palsu (fase tree & failover)
// ---------------------------------------------------------------------------

/// Meniru remote Android: satu deviceId untuk semua server, melaporkan kandidat
/// PC ke hub, meneruskan penugasan beralamat, dan memicu failover.
class _FakePhone {
  _FakePhone(this.links);

  final List<_Client> links;

  final Map<String, _Client> _byAddress = {};

  String? hubId;
  List<String> hubChildIds = const [];
  String? backupId;
  int hubHeartbeats = 0;
  int forwardedAssignments = 0;
  int droppedForwards = 0;

  /// Epoch ms heartbeat terakhir yang diterima dari hub.
  int lastHeartbeatMs = DateTime.now().millisecondsSinceEpoch;

  /// Waktu (epoch ms) ketika role hub diterima dari hub baru (failover).
  int? promotedAtMs;

  final Completer<void> _treeReady = Completer<void>();
  final Map<String, Completer<void>> _assigned = {};

  /// Callback saat hub mengeluarkan pengumuman role hub.
  void Function(String hubAddress)? onHubRole;

  Future<void> connectAll(String pin) async {
    for (final link in links) {
      link.router = (msg) => handleMessage(link, msg);
      await link.open();
      _byAddress[link.address] = link;
      if (!link.server.isHub) {
        _assigned[link.address] = Completer<void>();
        // Kalau PC mati, HP melaporkan ulang kandidat (persis seperti
        // remote Android yang memperbarui daftar PCnya).
        link.onClosed = _scheduleResync;
      }
    }
    await Future.wait([for (final link in links) link.hello(pin)]);
  }

  Timer? _resyncTimer;

  /// Laporkan ulang kandidat PC ke hub (dibatasi 300 ms agar tidak spam).
  void _scheduleResync() {
    _resyncTimer?.cancel();
    _resyncTimer = Timer(const Duration(milliseconds: 300), () {
      for (final link in links) {
        if (link.closed) continue;
        if (link.server.isHub && link.token != null) {
          reportTopology();
          return;
        }
      }
    });
  }

  Future<void> waitTree(Duration timeout) async {
    await _treeReady.future.timeout(timeout);
    await Future.wait([for (final c in _assigned.values) c.future])
        .timeout(const Duration(seconds: 10), onTimeout: () => const <void>[]);
  }

  void reportTopology() {
    final hubLink = links.firstWhere(
      (l) => l.server.isHub && !l.closed && l.token != null,
      orElse: () => links.first,
    );
    if (hubLink.closed || hubLink.token == null) return;
    // PC yang putus tidak boleh dilaporkan lagi — hub memakai daftar ini
    // sebagai kandidat anak tree.
    final peers = [
      for (final l in links)
        if (!l.server.isHub && !l.closed && l.token != null) l.address,
    ];
    hubLink.send({
      'v': 2,
      'type': 'topology_update',
      'id': _nextId(),
      'token': hubLink.token,
      'payload': {
        'hubId': hubLink.address,
        'role': 'none',
        'childIds': peers,
        'tier': 1,
        // Protokol menolak 0; laporan tanpa peer tetap harus dikirim.
        'fanOutMax': peers.isEmpty ? 1 : peers.length,
      },
    });
  }

  /// Hook tambahan (mis. melacak heartbeat).
  void Function(_Client from, Map<String, dynamic> msg)? onMessage;

  /// Teruskan penugasan beralamat ke PC tujuan (seperti `HubSelector._forward`).
  void handleMessage(_Client from, Map<String, dynamic> msg) {
    onMessage?.call(from, msg);
    final type = msg['type'] as String? ?? '';
    final payload = (msg['payload'] as Map?) ?? const <String, dynamic>{};
    final to = payload['to'] as String?;

    switch (type) {
      case 'topology_update':
        if (to != null && to.isNotEmpty) {
          _forward(from, msg, preserveFrom: false);
          forwardedAssignments++;
          final waiter = _assigned[to];
          if (waiter != null && !waiter.isCompleted) waiter.complete();
        } else if (payload['role'] == 'hub') {
          hubId = payload['hubId'] as String?;
          hubChildIds = (payload['childIds'] as List? ?? const [])
              .whereType<String>()
              .toList();
          // Backup bisa diumumkan tanpa field itu di pesan berikutnya —
          // jangan menimpa nilai yang sudah diketahui.
          final announced = payload['backupId'] as String?;
          if (announced != null && announced.isNotEmpty) {
            backupId = announced;
          }
          promotedAtMs = DateTime.now().millisecondsSinceEpoch;
          onHubRole?.call(from.address);
          if (!_treeReady.isCompleted) _treeReady.complete();
        }
      case 'hub_heartbeat':
        hubHeartbeats++;
        lastHeartbeatMs = DateTime.now().millisecondsSinceEpoch;
      default:
        break;
    }
  }

  void _forward(
    _Client from,
    Map<String, dynamic> msg, {
    required bool preserveFrom,
  }) {
    final payload = Map<String, dynamic>.from(msg['payload'] as Map);
    final to = payload['to'] as String? ?? '';
    final target = _byAddress[to];
    if (target == null || target.token == null) {
      droppedForwards++;
      return;
    }
    final outgoing = <String, dynamic>{
      ...payload,
      if (!preserveFrom) 'from': from.address,
      'to': to,
    };
    target.send({
      'v': 2,
      'type': msg['type'],
      'id': _nextId(),
      'token': target.token,
      'payload': outgoing,
    });
  }

  Future<void> close() async {
    for (final link in links) {
      await link.close();
    }
  }
}

int _idSeq = 0;
String _nextId() {
  _idSeq++;
  return 'lt-${DateTime.now().microsecondsSinceEpoch}-$_idSeq';
}

// ---------------------------------------------------------------------------
// Sampling CPU/RSS
// ---------------------------------------------------------------------------

typedef _ProcStat = ({int rssKb, double cpuSeconds});

class _Sampler {
  _Sampler(this.labels);

  /// pid ke label.
  final Map<int, String> labels;
  final List<({DateTime at, Map<int, _ProcStat> stats})> samples = [];
  final List<({String label, int from, int to})> phases = [];
  Timer? _timer;
  bool _busy = false;

  void start() {
    _timer = Timer.periodic(const Duration(milliseconds: 250), (_) => _tick());
  }

  int mark() => samples.length;

  void phase(String label, int from) {
    phases.add((label: label, from: from, to: samples.length));
  }

  Future<void> _tick() async {
    if (_busy || labels.isEmpty) return;
    _busy = true;
    try {
      final result = await Process.run('ps', [
        '-o',
        'pid=,rss=,time=',
        '-p',
        labels.keys.join(','),
      ]);
      final stats = <int, _ProcStat>{};
      for (final line in (result.stdout as String).split('\n')) {
        final parts = line.trim().split(RegExp(r'\s+'));
        if (parts.length < 3) continue;
        final pid = int.tryParse(parts[0]);
        final rss = int.tryParse(parts[1]);
        final cpu = _parseCpuTime(parts.sublist(2).join(' '));
        if (pid == null || rss == null || cpu == null) continue;
        stats[pid] = (rssKb: rss, cpuSeconds: cpu);
      }
      if (stats.isNotEmpty) {
        samples.add((at: DateTime.now(), stats: stats));
      }
    } catch (_) {
      // ps gagal sesaat (proses sudah mati) — abaikan.
    } finally {
      _busy = false;
    }
  }

  static double? _parseCpuTime(String raw) {
    var text = raw.trim();
    if (text.isEmpty) return null;
    var days = 0;
    final dash = text.indexOf('-');
    if (dash >= 0) {
      days = int.tryParse(text.substring(0, dash)) ?? 0;
      text = text.substring(dash + 1);
    }
    final parts = text.split(':').map(double.tryParse).toList();
    if (parts.any((p) => p == null)) return null;
    if (parts.length == 2) return days * 86400 + parts[0]! * 60 + parts[1]!;
    if (parts.length == 3) {
      return days * 86400 + parts[0]! * 3600 + parts[1]! * 60 + parts[2]!;
    }
    return null;
  }

  Future<void> stop() async {
    _timer?.cancel();
    _timer = null;
    await Future<void>.delayed(const Duration(milliseconds: 300));
  }

  /// Ringkasan per fase: RSS maksimum dan CPU maksimum per pid.
  Map<String, Map<String, Object>> summary() {
    final out = <String, Map<String, Object>>{};
    for (final phase in phases) {
      final start = min(phase.from, samples.length);
      final end = min(phase.to, samples.length);
      final rssMax = <int, int>{};
      final cpuMax = <int, double>{};
      for (var i = max(start, 1); i < end; i++) {
        final prev = samples[i - 1];
        final cur = samples[i];
        final wall = cur.at.difference(prev.at).inMicroseconds / 1e6;
        if (wall <= 0) continue;
        cur.stats.forEach((pid, stat) {
          rssMax[pid] = max(rssMax[pid] ?? 0, stat.rssKb);
          final before = prev.stats[pid];
          if (before == null) return;
          final pct = (stat.cpuSeconds - before.cpuSeconds) / wall * 100;
          cpuMax[pid] = max(cpuMax[pid] ?? 0, pct);
        });
      }
      if (start < samples.length) {
        samples[start].stats.forEach((pid, stat) {
          rssMax[pid] = max(rssMax[pid] ?? 0, stat.rssKb);
        });
      }
      final pids = {...rssMax.keys, ...cpuMax.keys}.toList()
        ..sort((a, b) => (labels[a] ?? '').compareTo(labels[b] ?? ''));
      out[phase.label] = {
        for (final pid in pids)
          labels[pid] ?? '$pid': ((rssMax[pid] ?? 0) / 1024).toStringAsFixed(1),
      };
      out['${phase.label}::cpu'] = {
        for (final pid in pids)
          labels[pid] ?? '$pid': (cpuMax[pid] ?? 0).toStringAsFixed(1),
      };
    }
    return out;
  }
}

// ---------------------------------------------------------------------------
// Runner
// ---------------------------------------------------------------------------

class _Runner {
  _Runner(this.opts);

  final LoadTestOptions opts;
  final Map<String, dynamic> results = <String, dynamic>{};
  final HttpClient _http = HttpClient();
  late final Directory workDir;
  int _portCursor = 0;

  /// Semua server yang dijalankan — dibersihkan saat exit, apa pun hasilnya.
  final List<_Server> _started = [];

  int _nextPort() => opts.portBase + (_portCursor++);

  Future<int> execute() async {
    workDir = await Directory.systemTemp.createTemp('nsvc_load_');
    results['startedAt'] = DateTime.now().toIso8601String();
    results['machine'] = _machineInfo();
    results['options'] = {
      'clients': opts.clients,
      'nodes': opts.nodes,
      'mode': opts.mode.name,
      'killNodes': opts.killNodes,
      'outageSeconds': opts.outageSeconds,
      'measureSeconds': opts.measureSeconds.inSeconds,
    };

    try {
      await _assertPortsFree();
      if (opts.mode == LoadTestMode.all ||
          opts.mode == LoadTestMode.signaling) {
        await _runSignaling();
      }
      if (opts.mode == LoadTestMode.all || opts.mode == LoadTestMode.tree) {
        await _runTree();
      }
      if (opts.mode == LoadTestMode.all || opts.mode == LoadTestMode.failover) {
        await _runFailover();
      }
    } catch (e, st) {
      results['error'] = '$e';
      stderr.writeln('GAGAL: $e\n$st');
    } finally {
      // Server yang tertinggal akan memegang port dan pengganggu run berikutnya.
      for (final server in _started.reversed) {
        await server.stop();
      }
    }

    await _writeOutputs();
    if (!opts.keep) {
      try {
        await workDir.delete(recursive: true);
      } catch (_) {
        // Abaikan: folder sementara akan dibersihkan oleh OS.
      }
    }
    return results['error'] == null ? 0 : 1;
  }

  /// Pastikan port yang akan dipakai memang bebas — server yang tertinggal
  /// dari run sebelumnya akan binds ke port berikutnya dan membuat hasil uji
  /// menyesatkan.
  Future<void> _assertPortsFree() async {
    for (final port in opts.ports) {
      try {
        final socket = await ServerSocket.bind(InternetAddress.anyIPv4, port);
        await socket.close();
      } on SocketException catch (error) {
        throw StateError(
          'port $port tidak tersedia: ${error.message}. '
          'Identifikasi proses pemilik port sebelum mengulang uji.',
        );
      }
    }
  }

  /// Start server + catat supaya selalu dibersihkan.
  Future<void> _startServer(_Server server) async {
    await server.start(opts.binary, opts.pin);
    _started.add(server);
    await server.waitReady(opts.timeout);
  }

  String _machineInfo() {
    final cores = Platform.numberOfProcessors;
    return 'macOS ${Platform.operatingSystemVersion} · $cores CPU · '
        '${_totalMemoryMb() ?? '?'} MB RAM';
  }

  /// Total RAM mesin (MB) — dipakai untuk honestly dilaporkan di hasil.
  int? _totalMemoryMb() {
    try {
      final result = Process.runSync('sysctl', ['-n', 'hw.memsize']);
      final bytes = int.tryParse((result.stdout as String).trim());
      if (bytes == null) return null;
      return bytes ~/ (1024 * 1024);
    } catch (_) {
      return null;
    }
  }
  // -- fase signaling -------------------------------------------------------

  Future<void> _runSignaling() async {
    stdout.writeln('\n== Fase signaling: ${opts.clients} klien ke 1 hub ==');
    final hub = _Server(
      label: 'hub-sig',
      port: _nextPort(),
      isHub: true,
      dataDir: Directory('${workDir.path}/hub-sig'),
      logFile: File('${workDir.path}/hub-sig.log'),
      fanout: 200,
      operatorDevices: [for (var i = 0; i < opts.clients; i++) 'lt-client-$i'],
    );
    await _startServer(hub);

    final clients = <_Client>[
      for (var i = 0; i < opts.clients; i++)
        _Client(hub, deviceId: 'lt-client-$i'),
    ];

    final sampler = _Sampler({});
    final hubPid = hub.pid;
    if (hubPid != null) sampler.labels[hubPid] = 'hub';
    sampler.start();
    final mark = sampler.mark();

    final t0 = DateTime.now();
    await Future.wait([
      for (final c in clients)
        (() async {
          await c.open();
          await c.hello(opts.pin);
        })(),
    ]);
    final rampMs = DateTime.now().difference(t0).inMilliseconds;
    stdout.writeln('  ramp koneksi ${opts.clients} klien: $rampMs ms');

    sampler.phase('koneksi', mark);
    final phaseMark = sampler.mark();

    // Ukur latensi signaling selama beberapa detik.
    await Future<void>.delayed(opts.measureSeconds);

    // Fan-out nyata: satu `file_uploaded` (lewat antrean ber-rate limit
    // Stage 6) → semua klien harus menerimanya.
    final uploadAt = DateTime.now().millisecondsSinceEpoch;
    final upload = await _uploadSmall(hub, clients.first);
    final allGot = await _waitUntil(
      () => clients.every((c) => c.fileUploadedAt.isNotEmpty),
      Duration(seconds: 30),
    );
    final fanOut = _fanOutMs(clients, uploadAt);
    final received = clients.where((c) => c.fileUploadedAt.isNotEmpty).length;
    final spread = _spreadMs(clients);
    stdout.writeln(
      '  file_uploaded diterima $received/${clients.length} klien '
      '(spread $spread ms, lengkap: $allGot)',
    );

    // Chaos: Wi-Fi putus pada sebagian klien → waktu reconnect.
    int? outageRecoveryMs;
    var outageVictims = 0;
    if (opts.outageSeconds > 0) {
      final plan = ChaosPlan.from(opts);
      final victims = [
        for (final i in plan.outageIndices)
          if (i < clients.length) clients[i],
      ];
      outageVictims = victims.length;
      for (final v in victims) {
        await v.close();
      }
      await Future<void>.delayed(Duration(seconds: opts.outageSeconds));
      final t = DateTime.now();
      await Future.wait([for (final v in victims) v.reconnect(opts.pin)]);
      outageRecoveryMs = DateTime.now().difference(t).inMilliseconds;
      stdout.writeln(
        '  chaos Wi-Fi: $outageVictims klien putus '
        '${opts.outageSeconds}s → reconnect $outageRecoveryMs ms',
      );
    }

    // Fan-out operator: `stage_command` → `stage_snapshot` ke semua operator.
    final stageAt = DateTime.now().millisecondsSinceEpoch;
    clients.first.send({
      'v': 2,
      'type': 'stage_command',
      'id': _nextId(),
      'token': clients.first.token,
      'payload': {
        'command': 'take',
        'args': {'transition': 'cut'},
      },
    });
    await _waitUntil(
      () => clients.every((c) => c.stageSnapshotAt.isNotEmpty),
      Duration(seconds: 30),
    );
    final stageFanOut = _fanOutMs(clients, stageAt, key: 'stageSnapshotAt');

    sampler.phase('beban', phaseMark);
    await sampler.stop();

    final latencies = [for (final c in clients) ...c.latencySamples]..sort();

    results['signaling'] = {
      'clients': opts.clients,
      'connectRampMs': rampMs,
      'latencyMs': _percentiles(latencies),
      'samples': latencies.length,
      'fileUploadFanOutMs': fanOut,
      'fileUploadReceived': received,
      'fileUploadSpreadMs': spread,
      'fileUploadAllReceived': allGot,
      'fileUploadStatus': upload['status'],
      'fileUploadError': upload['error'],
      'stageSnapshotFanOutMs': stageFanOut,
      'outageClients': outageVictims,
      'outageRecoveryMs': outageRecoveryMs,
      'cpuRss': sampler.summary(),
    };

    stdout.writeln(
      '  latensi signaling (server ke klien): p50=${_p(latencies, 50)} ms '
      'p95=${_p(latencies, 95)} ms p99=${_p(latencies, 99)} ms',
    );
    stdout.writeln('  fan-out file_uploaded (rate limit 50/detik): $fanOut ms');
    stdout.writeln(
      '  fan-out stage_snapshot (broadcast langsung): '
      '$stageFanOut ms',
    );

    for (final c in clients) {
      await c.close();
    }
    await hub.stop();
  }

  /// Rentang waktu penerimaan pesan antar klien (ms).
  int _spreadMs(List<_Client> clients) {
    var minMs = 1 << 62;
    var maxMs = -1;
    for (final c in clients) {
      if (c.fileUploadedAt.isEmpty) continue;
      minMs = min(minMs, c.fileUploadedAt.first);
      maxMs = max(maxMs, c.fileUploadedAt.first);
    }
    if (maxMs < 0) return -1;
    return maxMs - minMs;
  }

  /// Selisih epoch-ms dari [sinceEpochMs] sampai pesan diterima semua klien.
  int _fanOutMs(
    List<_Client> clients,
    int sinceEpochMs, {
    String key = 'fileUploadedAt',
  }) {
    var last = sinceEpochMs;
    var received = 0;
    for (final c in clients) {
      final stamps = key == 'fileUploadedAt'
          ? c.fileUploadedAt
          : c.stageSnapshotAt;
      if (stamps.isEmpty) continue;
      received++;
      last = max(last, stamps.first);
    }
    if (received == 0) return -1;
    return last - sinceEpochMs;
  }

  /// Upload berkas kecil lewat HTTP — memicu broadcast `file_uploaded`.
  Future<Map<String, dynamic>> _uploadSmall(
    _Server server,
    _Client client,
  ) async {
    final boundary = '----nsvcload${DateTime.now().microsecondsSinceEpoch}';
    final uri = Uri.parse('${server.httpBase}/api/upload');
    try {
      final request = await _http.postUrl(uri);
      request.headers.set('authorization', 'Bearer ${client.token}');
      request.headers.set(
        'content-type',
        'multipart/form-data; boundary=$boundary',
      );
      final head = utf8.encode(
        '--$boundary\r\n'
        'Content-Disposition: form-data; name="chain"\r\n\r\n'
        '0\r\n'
        '--$boundary\r\n'
        'Content-Disposition: form-data; name="file"; '
        'filename="load-test.mp4"\r\n'
        'Content-Type: video/mp4\r\n\r\n',
      );
      final body = utf8.encode('load test payload\n');
      final tail = utf8.encode('\r\n--$boundary--\r\n');
      request.contentLength = head.length + body.length + tail.length;
      request.add(head);
      request.add(body);
      request.add(tail);
      final response = await request.close();
      final text = await response.transform(utf8.decoder).join();
      return {'status': response.statusCode, 'body': text.length};
    } catch (e) {
      return {'status': -1, 'error': '$e'};
    }
  }

  // -- fase tree ------------------------------------------------------------

  Future<void> _runTree() async {
    if (opts.nodes <= 0) {
      results['tree'] = {'skipped': 'butuh --nodes > 0'};
      return;
    }
    stdout.writeln('\n== Fase tree: 1 hub + ${opts.nodes} node relay ==');
    final hub = _Server(
      label: 'hub-tree',
      port: _nextPort(),
      isHub: true,
      dataDir: Directory('${workDir.path}/hub-tree'),
      logFile: File('${workDir.path}/hub-tree.log'),
    );
    final nodes = <_Server>[];
    for (var i = 0; i < opts.nodes; i++) {
      nodes.add(
        _Server(
          label: 'node-$i',
          port: _nextPort(),
          isHub: false,
          dataDir: Directory('${workDir.path}/node-$i'),
          logFile: File('${workDir.path}/node-$i.log'),
        ),
      );
    }

    final sampler = _Sampler({});
    await _startServer(hub);
    for (final node in nodes) {
      await _startServer(node);
    }
    final hubPid = hub.pid;
    if (hubPid != null) sampler.labels[hubPid] = 'hub';
    for (final node in nodes) {
      final pid = node.pid;
      if (pid != null) sampler.labels[pid] = node.label;
    }
    sampler.start();

    // HP palsu: satu deviceId untuk semua server (sah — tiap server punya
    // daftar perangkatnya sendiri).
    final links = <_Client>[
      for (final server in [hub, ...nodes])
        _Client(server, deviceId: 'lt-phone'),
    ];
    final phone = _FakePhone(links);
    await phone.connectAll(opts.pin);

    final treeStart = DateTime.now();
    phone.reportTopology();
    await phone.waitTree(opts.timeout);
    final treeMs = DateTime.now().difference(treeStart).inMilliseconds;

    final mark = sampler.mark();
    stdout.writeln(
      '  tree terbentuk dalam $treeMs ms '
      '(anak hub: ${phone.hubChildIds.length}, '
      'heartbeat: ${phone.hubHeartbeats})',
    );

    // Chaos 1: sebagian node dibunuh → hub harus menyusun ulang tree.
    int? recoveryMs;
    var killed = 0;
    if (opts.killNodes > 0) {
      final plan = ChaosPlan.from(opts);
      final victims = [
        for (final i in plan.killIndices)
          if (i < nodes.length) nodes[i],
      ];
      final before = phone.hubChildIds.length;
      final killAt = DateTime.now();
      for (final v in victims) {
        await v.stop();
        killed++;
      }
      final recovered = await _waitUntil(
        () => phone.hubChildIds.length < before,
        Duration(seconds: 30),
      );
      if (recovered) {
        recoveryMs = DateTime.now().difference(killAt).inMilliseconds;
      }
      stdout.writeln(
        '  chaos: $killed node dibunuh → tree diperbarui dalam '
        '${recoveryMs ?? -1} ms',
      );
    }

    sampler.phase('tree', mark);
    await sampler.stop();

    results['tree'] = {
      'nodes': opts.nodes,
      'treeFormedMs': treeMs,
      'hubChildren': phone.hubChildIds.length,
      'forwardedAssignments': phone.forwardedAssignments,
      'droppedForwards': phone.droppedForwards,
      'killedNodes': killed,
      'recoveryAfterKillMs': recoveryMs,
      'cpuRss': sampler.summary(),
    };

    await phone.close();
    for (final node in nodes) {
      await node.stop();
    }
    await hub.stop();
  }

  // -- fase failover --------------------------------------------------------

  Future<void> _runFailover() async {
    stdout.writeln(
      '\n== Fase failover: kill hub utama, backup dipromosikan ==',
    );
    final backup = _Server(
      label: 'hub-b',
      port: _nextPort(),
      isHub: false,
      dataDir: Directory('${workDir.path}/hub-b'),
      logFile: File('${workDir.path}/hub-b.log'),
    );
    // Backup dinyalakan lebih dulu: alamat nyatanya baru diketahui setelah
    // server siap, dan `relayBackupHubId` harus berisi `host:port` asli.
    await _startServer(backup);

    final primary = _Server(
      label: 'hub-a',
      port: _nextPort(),
      isHub: true,
      dataDir: Directory('${workDir.path}/hub-a'),
      logFile: File('${workDir.path}/hub-a.log'),
      backupHubId: backup.id,
    );

    await _startServer(primary);

    final aLink = _Client(primary, deviceId: 'lt-phone');
    final bLink = _Client(backup, deviceId: 'lt-phone');
    final phone = _FakePhone([aLink, bLink]);
    await phone.connectAll(opts.pin);
    phone.reportTopology();
    await phone.waitTree(opts.timeout);

    stdout.writeln('  backupId diumumkan hub: ${phone.backupId}');

    // Watchdog: heartbeat hub berhenti → setelah 1,5 s HP mengirim
    // `hub_failover` ke backup (aturan shared `hub_failover.dart`).
    const heartbeatTimeoutMs = 1500;
    int? failoverSentAtMs;

    final watchdog = Timer.periodic(const Duration(milliseconds: 200), (_) {
      final now = DateTime.now().millisecondsSinceEpoch;
      if (failoverSentAtMs != null) return;
      if (now - phone.lastHeartbeatMs < heartbeatTimeoutMs) return;
      failoverSentAtMs = now;
      bLink.send({
        'v': 2,
        'type': 'hub_failover',
        'id': _nextId(),
        'token': bLink.token,
        'payload': {
          'newHubId': backup.id,
          'newHubHost': backup.address!.split(':').first,
          'newHubPort': backup.port,
          'graceDeadlineMs': 0,
        },
      });
    });

    // Detak jantung sudah dihitung sendiri oleh `_FakePhone`
    // (`lastHeartbeatMs`), jadi tidak perlu hook tambahan di sini.

    final killAt = DateTime.now();
    await primary.stop();
    stdout.writeln('  hub utama dibunuh pada ${killAt.toIso8601String()}');

    // Tunggu backup dipromosikan (menerima role hub).
    final promoted = await _waitUntil(
      () => phone.hubId == backup.id,
      Duration(seconds: 30),
    );
    watchdog.cancel();
    final promotedMs =
        phone.promotedAtMs ?? DateTime.now().millisecondsSinceEpoch;

    final killAtMs = killAt.millisecondsSinceEpoch;
    final failoverMs = failoverSentAtMs == null
        ? null
        : failoverSentAtMs! - killAtMs;
    final recoveryMs = promoted ? promotedMs - killAtMs : null;

    stdout.writeln(
      '  failover dikirim ${failoverMs ?? -1} ms setelah kill; '
      'backup dipromosikan ${recoveryMs ?? -1} ms setelah kill',
    );

    results['failover'] = {
      'backupId': phone.backupId,
      'failoverRequestMs': failoverMs,
      'backupPromotedMs': recoveryMs,
      'promoted': promoted,
    };

    await phone.close();
    await backup.stop();
  }

  // -- util -----------------------------------------------------------------

  /// Tunggu sampai [predicate] benar atau [timeout] habis.
  Future<bool> _waitUntil(bool Function() predicate, Duration timeout) async {
    final deadline = DateTime.now().add(timeout);
    while (DateTime.now().isBefore(deadline)) {
      if (predicate()) return true;
      await Future<void>.delayed(const Duration(milliseconds: 50));
    }
    return predicate();
  }

  static int _p(List<int> sorted, int percentile) =>
      loadTestPercentile(sorted, percentile);

  static Map<String, int> _percentiles(List<int> sorted) =>
      loadTestPercentiles(sorted);

  Future<void> _writeOutputs() async {
    final dir = Directory(opts.outDir);
    await dir.create(recursive: true);
    final stamp = DateTime.now()
        .toIso8601String()
        .replaceAll(':', '-')
        .split('.')
        .first;
    // Nama berkas memuat fase supaya artefak tiap fase bisa dicari
    // terpisah (dipakai `tools/load_test.sh`).
    final tag = opts.mode.name;
    final jsonFile = File('${dir.path}/load-test-$tag-$stamp.json');
    await jsonFile.writeAsString(
      const JsonEncoder.withIndent('  ').convert(results),
    );

    final csvFile = File('${dir.path}/load-test-$tag-$stamp.csv');
    final rows = <String>[_csvHeader];
    for (final phase in const ['signaling', 'tree', 'failover']) {
      final data = results[phase];
      if (data is! Map) continue;
      for (final entry in data.entries) {
        final value = entry.value;
        rows.add(
          [
            phase,
            entry.key.toString(),
            value is Map || value is List ? jsonEncode(value) : '$value',
          ].map(_csvCell).join(','),
        );
      }
    }
    await csvFile.writeAsString('${rows.join('\n')}\n');

    stdout.writeln('\nHasil: ${jsonFile.path}');
    stdout.writeln('       ${csvFile.path}');
  }

  static const _csvHeader = 'fase,metrik,nilai';

  static String _csvCell(String value) {
    if (value.contains(',') || value.contains('"') || value.contains('\n')) {
      return '"${value.replaceAll('"', '""')}"';
    }
    return value;
  }
}
