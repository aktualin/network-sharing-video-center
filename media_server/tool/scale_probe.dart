// Uji beban Stage 5 (upload berantai) tanpa 100 mesin fisik.
//
// Script ini menyalakan beberapa proses headless server sungguhan:
//
//   [Hub]  <-WS- [HP palsu] -WS->  [Node 1]
//                                 [Node 2] ...
//
// "HP palsu" melakukan hal yang sama seperti remote Android:
//   - hello (PIN) lalu membalas setiap `ping` dengan `pong`
//   - melaporkan kandidat PC ke hub (`topology_update`, role `none`)
//   - meneruskan penugasan `topology_update{to}` dan perintah
//     `file_uploaded{to}` ke PC tujuan (seperti `HubSelector._forward`)
//   - meng-upload berkas lewat `POST /api/upload`
//
// Yang diukur:
//   - waktu upload ke hub (rantai) vs upload berurutan ke semua PC (mesh)
//   - waktu tiap node punya salinan + verifikasi checksum-nya
//   - CPU/RSS setiap proses server selama tiap fase
//   - opsional: biaya signaling saat banyak klien WS menempel di hub
//
// Jalankan dari `media_server/` (binary headless harus sudah di-build):
//
//   flutter build macos --debug -t tool/headless_server.dart
//   dart run tool/scale_probe.dart --children 4 --size-mb 64 --mode both
//
// Opsi lain: --clients 100, --fanout 2, --binary <path>, --port-base 47100,
//            --pin 1234, --timeout-s 300, --keep
//
// Script ini hanya memakai dart:io — tidak mengimpor Flutter.
import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';

const _defaultBinary =
    'build/macos/Build/Products/Debug/media_server.app/Contents/MacOS/'
    'media_server';

Future<void> main(List<String> args) async {
  final opts = _Options.parse(args);
  if (opts == null) {
    _usage();
    exit(64);
  }
  final code = await _Probe(opts).execute();
  exit(code);
}

void _usage() {
  stdout.writeln(
    'usage: dart run tool/scale_probe.dart [options]\n'
    '\n'
    '  --children N      jumlah node headless selain hub (default 4)\n'
    '  --size-mb M       ukuran berkas uji dalam MB (default 64)\n'
    '  --mode M          chain | mesh | both (default both)\n'
    '  --clients C       klien WS tambahan ke hub untuk uji signaling '
    '(default 0)\n'
    '  --binary PATH     binary headless (default: build/macos/...)\n'
    '  --port-base P     port dasar; hub = P, node = P+1.. (default 47100)\n'
    '  --pin PIN         PIN pairing (default 1234)\n'
    '  --timeout-s S     batas tunggu per fase (default 300)\n'
    '  --fanout N        batas anak per node relay (default 200 = rata)\n'
    '  --keep            jangan hapus folder data sementara\n',
  );
}

class _Options {
  const _Options({
    required this.children,
    required this.sizeMb,
    required this.mode,
    required this.clients,
    required this.binary,
    required this.portBase,
    required this.pin,
    required this.timeout,
    required this.keep,
    required this.fanout,
  });

  final int children;
  final int sizeMb;
  final String mode;
  final int clients;
  final String binary;
  final int portBase;
  final String pin;
  final Duration timeout;
  final bool keep;

  /// Batas anak per node di tree relay (`maxRelayLeaves` di hub).
  final int fanout;

  static _Options? parse(List<String> args) {
    var children = 4;
    var sizeMb = 64;
    var mode = 'both';
    var clients = 0;
    var binary = _defaultBinary;
    var portBase = 47100;
    var pin = '1234';
    var timeout = 300;
    var keep = false;
    var fanout = 200;

    for (var i = 0; i < args.length; i++) {
      final arg = args[i];
      String value() {
        if (i + 1 >= args.length) throw const FormatException('nilai kosong');
        return args[++i];
      }

      try {
        switch (arg) {
          case '--children':
            children = int.parse(value());
          case '--size-mb':
            sizeMb = int.parse(value());
          case '--mode':
            mode = value();
          case '--clients':
            clients = int.parse(value());
          case '--binary':
            binary = value();
          case '--port-base':
            portBase = int.parse(value());
          case '--pin':
            pin = value();
          case '--timeout-s':
            timeout = int.parse(value());
          case '--keep':
            keep = true;
          case '--fanout':
            fanout = int.parse(value());
          case '--help' || '-h':
            return null;
          default:
            stderr.writeln('opsi tidak dikenal: $arg');
            return null;
        }
      } on FormatException catch (e) {
        stderr.writeln('nilai tidak valid untuk $arg: ${e.message}');
        return null;
      }
    }

    if (children < 1 || children > 200) {
      stderr.writeln('--children harus 1..200');
      return null;
    }
    if (sizeMb < 1 || sizeMb > 2048) {
      stderr.writeln('--size-mb harus 1..2048');
      return null;
    }
    if (mode != 'chain' && mode != 'mesh' && mode != 'both') {
      stderr.writeln('--mode harus chain | mesh | both');
      return null;
    }
    if (clients < 0) {
      stderr.writeln('--clients tidak boleh negatif');
      return null;
    }
    if (!RegExp(r'^\d{4}$').hasMatch(pin)) {
      stderr.writeln('--pin harus 4 digit');
      return null;
    }
    if (fanout < 1 || fanout > 200) {
      stderr.writeln('--fanout harus 1..200');
      return null;
    }
    return _Options(
      children: children,
      sizeMb: sizeMb,
      mode: mode,
      clients: clients,
      binary: binary,
      portBase: portBase,
      pin: pin,
      timeout: Duration(seconds: timeout),
      keep: keep,
      fanout: fanout,
    );
  }
}

// ---------------------------------------------------------------------------
// Server headless
// ---------------------------------------------------------------------------

class _Server {
  _Server({
    required this.label,
    required this.port,
    required this.isHub,
    required this.dataDir,
    required this.logFile,
    this.fanout = 200,
  });

  final String label;
  final int port;
  final bool isHub;
  final Directory dataDir;
  final File logFile;
  final int fanout;

  Process? process;
  String? address;

  String get httpBase => 'http://$address';
  String get wsUrl => 'ws://$address/ws';

  Future<void> start(String binary, String pin) async {
    await dataDir.create(recursive: true);
    File('${dataDir.path}/config.json').writeAsStringSync(
      jsonEncode({
        'serverName': label,
        'port': port,
        'relayHubEnabled': isHub,
        // Fan-out tree relay. Nilai besar = hub → semua node (rata);
        // nilai kecil = sub-relay bertingkat (rantai tarik antar-PC).
        if (isHub) 'maxRelayLeaves': fanout,
      }),
    );
    final sink = logFile.openWrite();
    process = await Process.start(
      File(binary).absolute.path,
      const [],
      workingDirectory: File(binary).absolute.parent.path,
      environment: {
        'NSVC_PORT': '$port',
        'NSVC_NAME': label,
        'NSVC_DATA_DIR': dataDir.absolute.path,
        'NSVC_PIN': pin,
      },
    );
    process!.stdout.listen(sink.add);
    process!.stderr.listen(sink.add);
    unawaited(process!.exitCode.then((_) => sink.close()));
  }

  Future<void> waitReady(Duration timeout) async {
    final deadline = DateTime.now().add(timeout);
    while (DateTime.now().isBefore(deadline)) {
      // Alamat LAN diambil dari log: "alamat  : 192.168.x.x:port".
      final text = logFile.existsSync() ? logFile.readAsStringSync() : '';
      final match = RegExp(r'alamat\s*:\s*([^\s:]+):\d+').firstMatch(text);
      if (match != null && text.contains('headless server siap')) {
        address = '${match.group(1)}:$port';
        return;
      }
      await Future<void>.delayed(const Duration(milliseconds: 150));
    }
    final tail = logFile.existsSync()
        ? _tail(logFile.readAsStringSync(), 12)
        : '(log kosong)';
    throw StateError('$label tidak siap dalam ${timeout.inSeconds}s\n$tail');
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
}

String _tail(String text, int lines) {
  final parts = text.trimRight().split('\n');
  return parts.sublist(max(0, parts.length - lines)).join('\n');
}

// ---------------------------------------------------------------------------
// HP palsu
// ---------------------------------------------------------------------------

class _Link {
  _Link(this.server);

  final _Server server;
  WebSocket? socket;
  bool closed = false;
  String? token;
  late String deviceId;
  final Completer<void> authed = Completer<void>();
  final Map<String, int> received = {};
  final Map<String, int> forwarded = {};
  int pings = 0;
  void Function(Map<String, dynamic> msg)? router;

  String get address => server.address!;

  void send(Map<String, dynamic> msg) {
    final ws = socket;
    if (closed || ws == null || ws.readyState != WebSocket.open) return;
    ws.add(jsonEncode(msg));
  }

  Future<void> open() async {
    final ws = await WebSocket.connect(server.wsUrl)
        .timeout(const Duration(seconds: 10));
    socket = ws;
    ws.listen(
      _onData,
      onError: (Object e) => stderr.writeln('WS ${server.label} error: $e'),
      onDone: () {
        if (!authed.isCompleted) {
          authed.completeError(
            StateError('koneksi ${server.label} ditutup sebelum hello_ack'),
          );
        }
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
        'name': 'Probe Phone',
        'model': 'scale_probe',
        'osVersion': 'probe',
        'appVersion': '0.0.1',
        'capabilities': {'video': true, 'audio': false, 'files': true},
      },
    });
    await authed.future.timeout(const Duration(seconds: 10));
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
    received[type] = (received[type] ?? 0) + 1;
    final payload = (msg['payload'] as Map?) ?? const <String, dynamic>{};

    switch (type) {
      case 'hello_ack':
        token = payload['sessionToken'] as String?;
        if (!authed.isCompleted) authed.complete();
      case 'ping':
        pings++;
        send({
          'v': 2,
          'type': 'pong',
          'id': _nextId(),
          'token': token,
          'payload': {
            't': payload['t'] ?? DateTime.now().millisecondsSinceEpoch,
            'replyTo': msg['id'],
          },
        });
      default:
        break;
    }
    router?.call(msg);
  }
}

class _FakePhone {
  _FakePhone(this.links, {this.log});

  final List<_Link> links;
  final void Function(String line)? log;
  final Map<String, _Link> _byAddress = {};
  final List<_Link> extras = [];

  String? hubId;
  List<String> hubChildIds = const [];
  bool chainReady = false;
  int hubHeartbeats = 0;
  int forwardedAssignments = 0;
  int forwardedUploads = 0;
  int droppedForwards = 0;

  final Completer<void> _treeReady = Completer<void>();
  final Map<String, Completer<void>> _assigned = {};

  Future<void> connectAll(String pin) async {
    for (final link in links) {
      // Satu deviceId untuk semua PC: `childOwners` yang dikirim hub berisi
      // deviceId HP ini, dan sub-relay memakai id itu untuk mengirim ke HP.
      // Remote Android juga memakai satu deviceId stabil.
      link.deviceId = 'probe-phone';
      await link.open();
      link.router = (msg) => _route(link, msg);
      _byAddress[link.address] = link;
      // Hub tidak menerima penugasan; jangan ditunggu.
      if (!link.server.isHub) _assigned[link.address] = Completer<void>();
    }
    await Future.wait([for (final link in links) link.hello(pin)]);
  }

  Future<void> waitTree(Duration timeout) async {
    await _treeReady.future.timeout(timeout);
    await Future.wait([for (final c in _assigned.values) c.future])
        .timeout(const Duration(seconds: 10), onTimeout: () => const <void>[]);
  }

  void reportTopology() {
    final hubLink = links.firstWhere((l) => l.server.isHub);
    final peers = [
      for (final l in links)
        if (!l.server.isHub) l.address,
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
        // Protokol menolak 0; laporan tanpa peer tetap harus terkirim.
        'fanOutMax': peers.isEmpty ? 1 : peers.length,
      },
    });
  }

  /// Tambah klien WS "kosong" (tanpa topologi) untuk uji beban signaling.
  Future<void> addIdleClients(_Server hub, int count, String pin) async {
    final created = <_Link>[];
    for (var i = 0; i < count; i++) {
      final link = _Link(hub)..deviceId = 'probe-idle-$i';
      link.socket = await WebSocket.connect(hub.wsUrl);
      link.socket!.listen(
        (data) => _onIdleData(link, data),
        onError: (_) {},
        onDone: () {},
      );
      link.send({
        'v': 2,
        'type': 'hello',
        'id': _nextId(),
        'payload': {
          'pin': pin,
          'deviceId': link.deviceId,
          'name': 'Idle $i',
          'capabilities': const <String, bool>{},
        },
      });
      created.add(link);
    }
    extras.addAll(created);
    await Future.wait([for (final link in created) link.authed.future])
        .timeout(const Duration(seconds: 30));
  }

  void _onIdleData(_Link link, dynamic data) {
    if (data is! String) return;
    final msg = _decode(data);
    if (msg == null) return;
    final type = msg['type'] as String? ?? '';
    final payload = (msg['payload'] as Map?) ?? const <String, dynamic>{};
    if (type == 'ping') {
      link.send({
        'v': 2,
        'type': 'pong',
        'id': _nextId(),
        'token': link.token,
        'payload': {'t': payload['t'] ?? 0, 'replyTo': msg['id']},
      });
    } else if (type == 'hello_ack') {
      link.token = payload['sessionToken'] as String?;
      if (!link.authed.isCompleted) link.authed.complete();
    }
  }

  void _route(_Link from, Map<String, dynamic> msg) {
    final type = msg['type'] as String? ?? '';
    final payload = (msg['payload'] as Map?) ?? const <String, dynamic>{};
    final to = payload['to'] as String?;

    switch (type) {
      case 'topology_update':
        log?.call(
          'terima topology_update dari ${from.server.label} '
          'to=${to ?? '-'} role=${payload['role']} '
          'chain=${payload['chainUpload']}',
        );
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
          final ready = payload['chainUpload'] == true;
          chainReady = ready;
          if (!_treeReady.isCompleted) _treeReady.complete();
        }
      case 'file_uploaded':
        if (to != null && to.isNotEmpty) {
          log?.call('terima file_uploaded{to: $to} dari ${from.server.label}');
          _forward(from, msg, preserveFrom: true);
          forwardedUploads++;
        }
      case 'hub_heartbeat':
        hubHeartbeats++;
      default:
        break;
    }
  }

  void _forward(
    _Link from,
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
    final key = msg['type'] as String? ?? '';
    target.forwarded[key] = (target.forwarded[key] ?? 0) + 1;
  }

  Map<String, dynamic>? _decode(String data) {
    try {
      return Map<String, dynamic>.from(jsonDecode(data) as Map);
    } catch (_) {
      return null;
    }
  }

  Future<void> close() async {
    for (final link in [...links, ...extras]) {
      link.closed = true;
      await link.socket?.close();
    }
  }
}

int _idSeq = 0;
String _nextId() {
  _idSeq++;
  return 'pr-${DateTime.now().microsecondsSinceEpoch}-$_idSeq';
}

// ---------------------------------------------------------------------------
// Sampel CPU/RSS
// ---------------------------------------------------------------------------

typedef _ProcStat = ({int rssKb, double cpuSeconds});

class _Sampler {
  _Sampler(this.labels);

  /// pid → label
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
    if (_busy) return;
    _busy = true;
    try {
      if (labels.isEmpty) return;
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

  /// `mm:ss.ss`, `hh:mm:ss.ss`, atau `dd-hh:mm:ss.ss`.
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
    if (parts.length == 2) {
      return days * 86400 + parts[0]! * 60 + parts[1]!;
    }
    if (parts.length == 3) {
      return days * 86400 + parts[0]! * 3600 + parts[1]! * 60 + parts[2]!;
    }
    return null;
  }

  Future<void> stop() async {
    _timer?.cancel();
    _timer = null;
    await Future<void>.delayed(const Duration(milliseconds: 300));
    if (phases.isNotEmpty) {
      final last = phases.last;
      phases[phases.length - 1] = (
        label: last.label,
        from: last.from,
        to: samples.length,
      );
    }
  }

  void report() {
    if (phases.isEmpty) return;
    stdout.writeln(
      '\n  CPU/RSS per fase (CPU dari selisih waktu CPU `ps`, sampel 250 ms):',
    );
    for (final phase in phases) {
      final start = min(phase.from, samples.length);
      final end = min(phase.to, samples.length);
      if (end <= start) {
        stdout.writeln('    ${phase.label}: (tidak ada sampel)');
        continue;
      }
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
      // RSS juga dari sampel pertama fase.
      if (start < samples.length) {
        samples[start].stats.forEach((pid, stat) {
          rssMax[pid] = max(rssMax[pid] ?? 0, stat.rssKb);
        });
      }
      final pids = {...rssMax.keys, ...cpuMax.keys}.toList()
        ..sort((a, b) => (labels[a] ?? '').compareTo(labels[b] ?? ''));
      final parts = [
        for (final pid in pids)
          '${labels[pid]}: ${((rssMax[pid] ?? 0) / 1024).toStringAsFixed(1)} MB'
              ' / ${(cpuMax[pid] ?? 0).toStringAsFixed(0)}%',
      ];
      stdout.writeln('    ${phase.label}: ${parts.join(' | ')}');
    }
  }
}

// ---------------------------------------------------------------------------
// HTTP
// ---------------------------------------------------------------------------

class _UploadResult {
  _UploadResult({
    required this.label,
    required this.duration,
    required this.bytes,
    required this.statusCode,
    required this.body,
  });

  final String label;
  final Duration duration;
  final int bytes;
  final int statusCode;
  final Map<String, dynamic> body;

  double get seconds => duration.inMicroseconds / 1e6;

  double get mbPerSecond => seconds == 0 ? 0 : bytes / 1e6 / seconds;

  String? get checksum => body['checksum'] as String?;

  int get childCount => (body['childCount'] as num?)?.toInt() ?? 0;

  bool get chain => body['chain'] == true;
}

// ---------------------------------------------------------------------------
// Probe
// ---------------------------------------------------------------------------

class _Probe {
  _Probe(this.opts);

  final _Options opts;
  final HttpClient _http = HttpClient()
    ..connectionTimeout = const Duration(seconds: 10);
  final Map<String, _Link> _tokens = {};
  final List<_Server> _servers = [];
  final Stopwatch _clock = Stopwatch()..start();
  late final Directory _root;
  _FakePhone? _phone;
  _Sampler? _sampler;
  int _exit = 0;

  void _say(String line) {
    final ms = _clock.elapsedMilliseconds;
    stdout.writeln('[${(ms / 1000).toStringAsFixed(2)}s] $line');
  }

  Future<int> execute() async {
    final binary = File(opts.binary);
    if (!binary.existsSync()) {
      stderr.writeln(
        'binary headless tidak ada: ${opts.binary}\n'
        'build dulu: flutter build macos --debug -t tool/headless_server.dart',
      );
      return 2;
    }

    _root = Directory.systemTemp.createTempSync('nsvc_scale_');
    stdout.writeln('NSVC scale probe');
    stdout.writeln('  data  : ${_root.path}');
    stdout.writeln(
      '  topologi: 1 hub + ${opts.children} node, berkas ${opts.sizeMb} MB, '
      'mode ${opts.mode}',
    );

    // Deteksi event loop yang tertahan (mis. handler WS lambat).
    var lastTick = DateTime.now();
    final lagWatch = Timer.periodic(const Duration(milliseconds: 200), (_) {
      final now = DateTime.now();
      final lag = now.difference(lastTick).inMilliseconds - 200;
      if (lag > 500) _say('event loop tertahan ${lag}ms');
      lastTick = now;
    });

    try {
      await _startServers(binary.absolute.path);
      await _connectPhone();
      if (opts.mode == 'chain' || opts.mode == 'both') {
        await _runChain();
      }
      if (opts.mode == 'mesh' || opts.mode == 'both') {
        await _runMesh();
      }
      if (opts.clients > 0) {
        await _runSignalingLoad();
      }
      _phoneSummary();
    } catch (e, st) {
      _exit = 1;
      stderr.writeln('\nPROBE GAGAL: $e');
      stderr.writeln(st);
      _dumpLogs();
    } finally {
      lagWatch.cancel();
      await _sampler?.stop();
      await _phone?.close();
      for (final server in _servers) {
        await server.stop();
      }
      _http.close(force: true);
      if (opts.keep) {
        stdout.writeln('\nFolder data disimpan: ${_root.path}');
      } else {
        try {
          _root.deleteSync(recursive: true);
        } catch (_) {}
      }
    }
    _sampler?.report();
    stdout.writeln('\nselesai.');
    return _exit;
  }

  // -- startup --------------------------------------------------------------

  Future<void> _startServers(String binary) async {
    await _assertPortsFree();
    final hub = _Server(
      label: 'probe-hub',
      port: opts.portBase,
      isHub: true,
      dataDir: Directory('${_root.path}/hub'),
      logFile: File('${_root.path}/hub.log'),
      fanout: opts.fanout,
    );
    _servers.add(hub);
    await hub.start(binary, opts.pin);
    await hub.waitReady(const Duration(seconds: 45));
    stdout.writeln('  hub   : ${hub.address}');

    final children = [
      for (var i = 0; i < opts.children; i++)
        _Server(
          label: 'probe-pc${i + 1}',
          port: opts.portBase + 1 + i,
          isHub: false,
          dataDir: Directory('${_root.path}/pc${i + 1}'),
          logFile: File('${_root.path}/pc${i + 1}.log'),
        ),
    ];
    _servers.addAll(children);
    await Future.wait([for (final c in children) c.start(binary, opts.pin)]);
    await Future.wait([
      for (final c in children) c.waitReady(const Duration(seconds: 45)),
    ]);
    stdout.writeln('  node  : ${children.map((c) => c.address).join(', ')}');

    _sampler = _Sampler({
      for (final s in _servers) s.process!.pid: s.label,
      pid: 'probe',
    })..start();
  }

  /// Gagal cepat bila port masih dipakai proses lain (mis. run sebelumnya
  /// yang gagal berhenti). Tanpa ini server diam-diam pindah port dan
  /// topologi yang dilaporkan tidak cocok dengan proses yang sebenarnya.
  Future<void> _assertPortsFree() async {
    final busy = <int>[];
    for (var i = 0; i <= opts.children; i++) {
      final port = opts.portBase + i;
      try {
        final socket = await ServerSocket.bind(
          InternetAddress.loopbackIPv4,
          port,
        );
        await socket.close();
      } on SocketException {
        busy.add(port);
      }
    }
    if (busy.isNotEmpty) {
      throw StateError(
        'port masih dipakai: ${busy.join(', ')} — hentikan proses headless '
        'lama dulu (pkill -f media_server.app/Contents/MacOS/media_server)',
      );
    }
  }

  Future<void> _connectPhone() async {
    final links = [_Link(_servers.first)];
    for (final child in _servers.skip(1)) {
      links.add(_Link(child));
    }
    final phone = _FakePhone(links, log: _say);
    _phone = phone;
    await phone.connectAll(opts.pin);
    _say('hello_ack dari ${links.length} server');
    for (final link in links) {
      _tokens[link.address] = link;
    }
    // Tunggu role hub pertama (bisa datang sebelum listener terpasang).
    await _settle(const Duration(milliseconds: 400));
    phone.reportTopology();
    stdout.writeln('  lapor topologi, menunggu tree siap…');
    await phone.waitTree(const Duration(seconds: 30));
    _say('tree + penugasan diterima');
    // Penugasan diproses PC secara async (selfNodeIds membaca interface).
    await _settle(const Duration(milliseconds: 500));
    _say(
      'tree siap: chainUpload=${phone.chainReady}, '
      'childIds=${phone.hubChildIds.length}',
    );
    if (!phone.chainReady) {
      throw StateError(
        'hub mengumumkan chainUpload=false walau semua node dilaporkan — '
        'tree tidak lengkap (childIds: ${phone.hubChildIds})',
      );
    }
  }

  Future<void> _settle(Duration d) => Future<void>.delayed(d);

  // -- uji rantai -----------------------------------------------------------

  Future<void> _runChain() async {
    final name = _fileName('chain');
    final make = Stopwatch()..start();
    final file = await _makeFile(name);
    stdout.writeln(
      '  berkas uji dibuat: ${make.elapsedMilliseconds} ms '
      '(${file.lengthSync()} byte)',
    );
    final hub = _servers.first;
    final link = _tokens[hub.address]!;
    final from = _sampler!.mark();
    final t0 = DateTime.now();
    _say('mulai upload ke hub…');
    final result = await _upload(
      server: hub,
      token: link.token!,
      file: file,
      chain: true,
    );
    final tHub = DateTime.now();
    _say('hub membalas HTTP ${result.statusCode}');
    _sampler!.phase('chain: upload ke hub', from);

    if (result.statusCode != 200) {
      throw StateError(
        'upload ke hub gagal HTTP ${result.statusCode}: ${result.body}',
      );
    }
    final checksum = result.checksum;
    stdout.writeln(
      '\n[chain] upload ${opts.sizeMb} MB ke hub: '
      '${result.seconds.toStringAsFixed(2)}s '
      '(${result.mbPerSecond.toStringAsFixed(1)} MB/s), '
      'chain=${result.chain}, childCount=${result.childCount}',
    );
    if (!result.chain || result.childCount == 0) {
      _exit = 1;
      stderr.writeln(
        'PERINGATAN: hub tidak menyebarkan berantai '
        '(chain=${result.chain}, childCount=${result.childCount})',
      );
    }

    final watch = _sampler!.mark();
    final arrivals = <String, double>{};
    final checksums = <String, String?>{};
    final deadline = DateTime.now().add(opts.timeout);
    while (DateTime.now().isBefore(deadline)) {
      for (final server in _servers.skip(1)) {
        if (arrivals.containsKey(server.label)) continue;
        final files = await _listFiles(server);
        final hit = files.where((f) => f['name'] == name).toList();
        if (hit.isEmpty) continue;
        arrivals[server.label] =
            DateTime.now().difference(t0).inMicroseconds / 1e6;
        checksums[server.label] = hit.first['checksum'] as String?;
      }
      if (arrivals.length == _servers.length - 1) break;
      await _settle(const Duration(milliseconds: 200));
    }
    _sampler!.phase('chain: sebar ke node', watch);
    final secondsAfterHub =
        DateTime.now().difference(tHub).inMicroseconds / 1e6;

    stdout.writeln('  tiap node punya berkas (dari mulai upload):');
    final sorted = arrivals.entries.toList()
      ..sort((a, b) => a.value.compareTo(b.value));
    for (final e in sorted) {
      final match = checksums[e.key] == checksum;
      stdout.writeln(
        '    ${e.key.padRight(10)} ${e.value.toStringAsFixed(2)}s '
        '(checksum ${match ? 'cocok' : 'BEDA'})',
      );
      if (!match) {
        _exit = 1;
        stderr.writeln(
          'PERINGATAN: checksum ${e.key} tidak sama dengan hub '
          '(${checksums[e.key]} != $checksum)',
        );
      }
    }
    final missing = _servers.length - 1 - arrivals.length;
    if (missing > 0) {
      _exit = 1;
      stderr.writeln('PERINGATAN: $missing node belum menerima berkas');
    }
    final last = sorted.isEmpty ? null : sorted.last.value;
    if (last != null) {
      stdout.writeln(
        '  total rantai (upload+sebar): ${last.toStringAsFixed(2)}s, '
        'sebar setelah hub balas ~${secondsAfterHub.toStringAsFixed(2)}s',
      );
      stdout.writeln(
        '  throughput efektif: '
        '${(opts.sizeMb / last).toStringAsFixed(1)} MB/s '
        '(satu salinan untuk ${_servers.length} PC)',
      );
    }
  }

  // -- uji mesh -------------------------------------------------------------

  Future<void> _runMesh() async {
    final name = _fileName('mesh');
    final file = await _makeFile(name);
    final from = _sampler!.mark();
    final t0 = DateTime.now();
    final results = <_UploadResult>[];
    // Remote melakukan mesh secara berurutan (pending.removeAt(0)); tiru itu
    // supaya perbandingan apple-to-apple.
    for (final server in _servers) {
      final link = _tokens[server.address]!;
      results.add(
        await _upload(
          server: server,
          token: link.token!,
          file: file,
          chain: false,
        ),
      );
    }
    final elapsed = DateTime.now().difference(t0);
    _sampler!.phase('mesh: upload ke ${_servers.length} PC', from);

    final seconds = elapsed.inMicroseconds / 1e6;
    stdout.writeln(
      '\n[mesh] upload berurutan ${opts.sizeMb} MB ke ${_servers.length} PC: '
      '${seconds.toStringAsFixed(2)}s '
      '(${(opts.sizeMb * _servers.length / seconds).toStringAsFixed(1)} MB/s '
      'total)',
    );
    String? expected;
    for (final r in results) {
      expected ??= r.checksum;
      stdout.writeln(
        '    ${r.label.padRight(10)} ${r.seconds.toStringAsFixed(2)}s '
        '(${r.mbPerSecond.toStringAsFixed(1)} MB/s) '
        'HTTP ${r.statusCode}',
      );
    }
    final bad = results.where((r) => r.statusCode != 200).length;
    if (bad > 0) {
      _exit = 1;
      stderr.writeln('PERINGATAN: $bad upload mesh gagal');
    }
    final mismatch = results.where((r) {
      final sum = r.checksum;
      return expected != null && sum != null && sum != expected;
    }).length;
    if (mismatch > 0) {
      _exit = 1;
      stderr.writeln('PERINGATAN: $mismatch salinan mesh checksum-nya beda');
    }
  }

  // -- uji signaling --------------------------------------------------------

  Future<void> _runSignalingLoad() async {
    final hub = _servers.first;
    final phone = _phone!;
    stdout.writeln('\n[signaling] menambah ${opts.clients} klien WS ke hub…');
    final from = _sampler!.mark();
    final t0 = DateTime.now();
    try {
      await phone.addIdleClients(hub, opts.clients, opts.pin);
    } on Object catch (e) {
      _exit = 1;
      stderr.writeln('PERINGATAN: klien WS gagal: $e');
    }
    final connectTime = DateTime.now().difference(t0);
    _sampler!.phase('signaling: ${opts.clients} klien', from);
    stdout.writeln(
      '  ${opts.clients} klien hello selesai dalam '
      '${connectTime.inMilliseconds} ms',
    );

    final before = phone.hubHeartbeats;
    final idleFrom = _sampler!.mark();
    await _settle(const Duration(seconds: 5));
    _sampler!.phase('signaling: idle 5s', idleFrom);
    final heartbeats = phone.hubHeartbeats - before;
    stdout.writeln(
      '  selama 5 s: $heartbeats hub_heartbeat diterima '
      '(${(heartbeats / 5).toStringAsFixed(1)}/s)',
    );

    for (final link in phone.extras) {
      await link.socket?.close();
    }
    await _settle(const Duration(milliseconds: 300));
  }

  // -- HTTP -----------------------------------------------------------------

  Future<_UploadResult> _upload({
    required _Server server,
    required String token,
    required File file,
    required bool chain,
  }) async {
    final boundary = '----nsvcprobe${DateTime.now().microsecondsSinceEpoch}';
    final uri = Uri.parse('${server.httpBase}/api/upload');
    final t0 = DateTime.now();
    final request = await _http.postUrl(uri);
    request.headers.set('authorization', 'Bearer $token');
    request.headers.set(
      'content-type',
      'multipart/form-data; boundary=$boundary',
    );

    final head = utf8.encode(
      '--$boundary\r\n'
      'Content-Disposition: form-data; name="chain"\r\n\r\n'
      '${chain ? '1' : '0'}\r\n'
      '--$boundary\r\n'
      'Content-Disposition: form-data; name="file"; '
      'filename="${file.uri.pathSegments.last}"\r\n'
      'Content-Type: video/mp4\r\n\r\n',
    );
    final tail = utf8.encode('\r\n--$boundary--\r\n');
    final size = await file.length();
    request.contentLength = head.length + size + tail.length;
    request.add(head);
    await request.addStream(file.openRead());
    request.add(tail);

    final response = await request.close();
    final body = await response.transform(utf8.decoder).join();
    Map<String, dynamic> json = const {};
    try {
      json = Map<String, dynamic>.from(jsonDecode(body) as Map);
    } catch (_) {
      json = {'raw': body};
    }
    return _UploadResult(
      label: server.label,
      duration: DateTime.now().difference(t0),
      bytes: size,
      statusCode: response.statusCode,
      body: json,
    );
  }

  Future<List<Map<String, dynamic>>> _listFiles(_Server server) async {
    final link = _tokens[server.address];
    if (link?.token == null) return const [];
    final request = await _http.getUrl(
      Uri.parse('${server.httpBase}/api/files'),
    );
    request.headers.set('authorization', 'Bearer ${link!.token}');
    final response = await request.close();
    final body = await response.transform(utf8.decoder).join();
    if (response.statusCode != 200) return const [];
    final json = jsonDecode(body) as Map;
    final files = json['files'] as List? ?? const [];
    return files.whereType<Map>().map(Map<String, dynamic>.from).toList();
  }

  // -- util -----------------------------------------------------------------

  String _fileName(String mode) {
    final stamp = DateTime.now().millisecondsSinceEpoch;
    return 'probe-$mode-$stamp.mp4';
  }

  Future<File> _makeFile(String name) async {
    final file = File('${_root.path}/$name');
    final size = opts.sizeMb * 1024 * 1024;
    // Satu blok acak 1 MB diulang: isi tidak berpengaruh ke hash/waktu baca.
    final rng = Random(42);
    final block = List<int>.generate(1024 * 1024, (_) => rng.nextInt(256));
    final sink = file.openWrite();
    var written = 0;
    while (written < size) {
      final n = min(block.length, size - written);
      sink.add(n == block.length ? block : block.sublist(0, n));
      written += n;
    }
    await sink.close();
    return file;
  }

  void _phoneSummary() {
    final phone = _phone;
    if (phone == null) return;
    stdout.writeln('\n  ringkasan HP palsu:');
    for (final link in phone.links) {
      final inbox = link.received.entries.toList()
        ..sort((a, b) => a.key.compareTo(b.key));
      final fwd = link.forwarded.entries.toList()
        ..sort((a, b) => a.key.compareTo(b.key));
      stdout.writeln(
        '    ${link.server.label.padRight(10)} masuk: '
        '${inbox.map((e) => '${e.key}=${e.value}').join(', ')}'
        '${fwd.isEmpty ? '' : ' | diteruskan: ${fwd.map((e) => '${e.key}=${e.value}').join(', ')}'}',
      );
    }
    if (phone.droppedForwards > 0) {
      stdout.writeln(
        '    pesan beralamat yang tidak bisa diteruskan: '
        '${phone.droppedForwards}',
      );
    }
    stdout.writeln('    hub_heartbeat diterima: ${phone.hubHeartbeats}');
  }

  void _dumpLogs() {
    for (final server in _servers) {
      if (!server.logFile.existsSync()) continue;
      stderr.writeln('\n--- ${server.label} (tail) ---');
      stderr.writeln(_tail(server.logFile.readAsStringSync(), 25));
    }
  }
}
