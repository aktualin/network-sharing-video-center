// Konfigurasi uji beban & chaos (Stage 7).
//
// Berkas ini sengaja terpisah dari `load_test_runner.dart` supaya logikanya
// (parsing opsi, rencana chaos) bisa diuji tanpa menjalankan proses server.
// Hanya memakai `dart:core` — tidak ada I/O, jadi bisa diuji tanpa server.
library;

/// Mode uji yang didukung runner.
enum LoadTestMode { signaling, tree, failover, all }

/// Opsi runner uji beban.
class LoadTestOptions {
  const LoadTestOptions({
    required this.clients,
    required this.nodes,
    required this.mode,
    required this.binary,
    required this.portBase,
    required this.pin,
    required this.outDir,
    required this.killNodes,
    required this.outageSeconds,
    required this.measureSeconds,
    required this.timeout,
    required this.keep,
  });

  /// Jumlah klien WebSocket in-process yang connects ke hub.
  final int clients;

  /// Jumlah proses server headless node relay (fase tree).
  final int nodes;

  /// Fase mana yang dijalankan.
  final LoadTestMode mode;

  /// Lokasi binary `headless_server` release.
  final String binary;

  /// Port dasar untuk server uji.
  final int portBase;

  /// PIN pairing untuk server uji.
  final String pin;

  /// Folder keluaran JSON/CSV.
  final String outDir;

  /// Jumlah node yang dibunuh saat fase tree.
  final int killNodes;

  /// Lama socket WS diputus (simulasi Wi-Fi putus), 0 = tidak ada chaos.
  final int outageSeconds;

  /// Lama pengukuran latensi signaling.
  final Duration measureSeconds;

  /// Batas tunggu per fase.
  final Duration timeout;

  /// Jangan hapus folder data sementara.
  final bool keep;

  /// Jumlah server yang akan dijalankan — dipakai preflight port.
  int get serverCount {
    var count = 0;
    if (mode == LoadTestMode.all || mode == LoadTestMode.signaling) count++;
    if (mode == LoadTestMode.all || mode == LoadTestMode.tree) {
      count += nodes + 1;
    }
    if (mode == LoadTestMode.all || mode == LoadTestMode.failover) count += 2;
    return count;
  }

  /// Port yang akan dipakai, berurutan dari [portBase].
  List<int> get ports => [for (var i = 0; i < serverCount; i++) portBase + i];

  /// Parse argumen baris perintah.
  ///
  /// Mengembalikan `null` hanya bila pengguna meminta bantuan (`--help`).
  /// Opsi tidak dikenal atau nilainya tidak valid melempar [FormatException]
  /// dengan pesan yang layak ditampilkan ke pengguna.
  static LoadTestOptions? parse(
    List<String> args, {
    String defaultBinary = defaultLoadTestBinary,
  }) {
    var clients = 100;
    var nodes = 0;
    var mode = 'all';
    var binary = defaultBinary;
    var portBase = 47200;
    var pin = '1234';
    var outDir = 'build/load_test';
    var killNodes = 0;
    var outage = 0;
    var measure = 10;
    var timeout = 120;
    var keep = false;

    for (var i = 0; i < args.length; i++) {
      final arg = args[i];
      String value() {
        if (i + 1 >= args.length) throw const FormatException('nilai kosong');
        return args[++i];
      }

      try {
        switch (arg) {
          case '--clients':
            clients = int.parse(value());
          case '--nodes':
            nodes = int.parse(value());
          case '--mode':
            mode = value();
          case '--binary':
            binary = value();
          case '--port-base':
            portBase = int.parse(value());
          case '--pin':
            pin = value();
          case '--out':
            outDir = value();
          case '--kill-nodes':
            killNodes = int.parse(value());
          case '--outage-s':
            outage = int.parse(value());
          case '--measure-s':
            measure = int.parse(value());
          case '--timeout-s':
            timeout = int.parse(value());
          case '--keep':
            keep = true;
          case '-h':
          case '--help':
            return null;
          default:
            throw FormatException('opsi tidak dikenal: $arg');
        }
      } on FormatException catch (e) {
        throw FormatException('nilai opsi tidak valid: $arg (${e.message})');
      }
    }

    LoadTestMode? parsedMode;
    for (final m in LoadTestMode.values) {
      if (m.name == mode) parsedMode = m;
    }
    if (parsedMode == null) {
      throw FormatException('mode tidak dikenal: $mode');
    }

    if (clients < 0 || nodes < 0 || killNodes < 0) {
      throw const FormatException('nilai jumlah tidak boleh negatif');
    }
    if (outage < 0 || measure < 0 || timeout <= 0) {
      throw const FormatException(
        'durasi tidak boleh negatif dan timeout harus > 0',
      );
    }
    if (portBase <= 0 || portBase > 65535) {
      throw const FormatException('port dasar di luar rentang yang valid');
    }

    return LoadTestOptions(
      clients: clients,
      nodes: nodes,
      mode: parsedMode,
      binary: binary,
      portBase: portBase,
      pin: pin,
      outDir: outDir,
      killNodes: killNodes,
      outageSeconds: outage,
      measureSeconds: Duration(seconds: measure),
      timeout: Duration(seconds: timeout),
      keep: keep,
    );
  }
}

/// Lokasi default binary `headless_server` release di macOS.
const defaultLoadTestBinary =
    'build/macos/Build/Products/Release/media_server.app/Contents/MacOS/'
    'media_server';

/// Rencana chaos: node mana yang dibunuh, klien mana yang memutus socket.
class ChaosPlan {
  const ChaosPlan({required this.killIndices, required this.outageIndices});

  /// Indeks node (0-based) yang dibunuh pada fase tree.
  final List<int> killIndices;

  /// Indeks klien (0-based) yang memutus socket saat simulasi Wi-Fi putus.
  final List<int> outageIndices;

  /// Rencana kosong (tidak ada chaos).
  static const ChaosPlan none = ChaosPlan(killIndices: [], outageIndices: []);

  /// Susun rencana dari opsi runner.
  ///
  /// * Node dibunuh: dibagi rata di sepanjang daftar node agar tidak selalu
  ///   node di awal yang tumbang, dan tidak lebih dari jumlah node.
  /// * Klien yang memutus socket: 10 % dari klien (minimal 1 bila ada klien
  ///   dan chaos diaktifkan), juga tersebar rata.
  factory ChaosPlan.from(LoadTestOptions options) {
    final kill = <int>[];
    if (options.killNodes > 0 && options.nodes > 0) {
      final count = options.killNodes > options.nodes
          ? options.nodes
          : options.killNodes;
      for (var i = 0; i < count; i++) {
        final index = ((i + 1) * options.nodes) ~/ (count + 1);
        kill.add(index.clamp(0, options.nodes - 1));
      }
    }

    final outage = <int>[];
    if (options.outageSeconds > 0 && options.clients > 0) {
      final count = (options.clients * 0.1).floor();
      final victims = count < 1 ? 1 : count;
      for (var i = 0; i < victims; i++) {
        final index = ((i + 1) * options.clients) ~/ (victims + 1);
        outage.add(index.clamp(0, options.clients - 1));
      }
    }

    return ChaosPlan(
      killIndices: kill.toSet().toList()..sort(),
      outageIndices: outage.toSet().toList()..sort(),
    );
  }
}

/// Percentile (interpolasi linear) dari daftar yang sudah diurutkan.
int loadTestPercentile(List<int> sorted, int percentile) {
  if (sorted.isEmpty) return -1;
  if (sorted.length == 1) return sorted.first;
  final rank = (percentile / 100) * (sorted.length - 1);
  final lo = rank.floor();
  final hi = rank.ceil();
  if (lo == hi) return sorted[lo];
  return (sorted[lo] + (sorted[hi] - sorted[lo]) * (rank - lo)).round();
}

/// Ringkasan percentile untuk daftar latensi.
Map<String, int> loadTestPercentiles(List<int> sorted) => {
  'p50': loadTestPercentile(sorted, 50),
  'p95': loadTestPercentile(sorted, 95),
  'p99': loadTestPercentile(sorted, 99),
  'max': sorted.isEmpty ? -1 : sorted.last,
};
