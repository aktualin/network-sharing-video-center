import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/config/app_config.dart';
import '../../core/config/config_store.dart';
import '../../core/logger/app_logger.dart';
import '../../core/network/signaling_hub.dart';
import '../../core/protocol/protocol.dart';
import '../relay/hub_election.dart';
import '../relay/relay_manager.dart';
import 'ice_server_probe.dart';

/// Draf pengaturan halaman Jaringan sebelum disimpan (B10.1).
class NetworkDraft {
  const NetworkDraft({
    required this.transportMode,
    required this.iceServers,
    required this.defaultProfile,
    required this.budgetKbps,
    required this.maxStreams,
    required this.relayHubEnabled,
    required this.maxRelayLeaves,
    this.relayBackupHubId = '',
  });

  factory NetworkDraft.fromConfig(AppConfig c) => NetworkDraft(
    transportMode: c.transportMode,
    iceServers: c.iceServers,
    defaultProfile: c.defaultProfile,
    budgetKbps: c.budgetKbps,
    maxStreams: c.maxStreams,
    relayHubEnabled: c.relayHubEnabled,
    maxRelayLeaves: c.maxRelayLeaves,
    relayBackupHubId: c.relayBackupHubId ?? '',
  );

  final TransportMode transportMode;
  final List<IceServerConfig> iceServers;
  final QualityProfile defaultProfile;
  final int budgetKbps;
  final int maxStreams;

  /// PC ini menjadi hub relay (Stage 2: dipilih manual oleh operator).
  final bool relayHubEnabled;

  /// Batas anak langsung per node relay (fan-out). Terpisah dari [maxStreams].
  final int maxRelayLeaves;

  /// `host:port` PC cadangan untuk failover hub (Stage 4). Kosong = tanpa
  /// backup.
  final String relayBackupHubId;

  /// Batas yang ditampilkan UI (docs/09: budget 5–100 Mbps, stream 1–16).
  static const minBudgetKbps = 5000;
  static const maxBudgetKbps = 100000;
  static const minStreams = 1;
  static const maxStreamsLimit = 16;
  static const minRelayLeaves = 1;
  static const maxRelayLeavesLimit = 25;

  bool get hasTurn => iceServers.any((s) => s.isTurn);

  /// Mode TCP only / Relay only tanpa TURN hampir pasti gagal (docs/07).
  bool get needsTurnWarning =>
      (transportMode == TransportMode.tcpOnly ||
          transportMode == TransportMode.relayOnly) &&
      !hasTurn;

  /// Daftar kesalahan validasi; kosong berarti boleh disimpan.
  List<String> validate() {
    final errors = <String>[];
    for (final s in iceServers) {
      if (s.urls.isEmpty) errors.add('ICE server tanpa URL');
      for (final u in s.urls) {
        final parsed = IceUrl.parse(u);
        if (parsed == null) {
          errors.add('URL tidak valid: $u');
        } else if (parsed.isTurn &&
            ((s.username ?? '').isEmpty || (s.credential ?? '').isEmpty)) {
          errors.add('TURN butuh username dan password: $u');
        }
      }
    }
    if (budgetKbps < minBudgetKbps || budgetKbps > maxBudgetKbps) {
      errors.add('budget bitrate harus 5–100 Mbps');
    }
    if (maxStreams < minStreams || maxStreams > maxStreamsLimit) {
      errors.add('maks stream harus 1–16');
    }
    if (maxRelayLeaves < minRelayLeaves ||
        maxRelayLeaves > maxRelayLeavesLimit) {
      errors.add('fan-out relay harus 1–25');
    }
    final backup = relayBackupHubId.trim();
    if (backup.isNotEmpty && HubEndpoint.parse(backup) == null) {
      errors.add('backup hub harus host:port (mis. 192.168.1.20:45678)');
    }
    return errors;
  }

  NetworkDraft copyWith({
    TransportMode? transportMode,
    List<IceServerConfig>? iceServers,
    QualityProfile? defaultProfile,
    int? budgetKbps,
    int? maxStreams,
    bool? relayHubEnabled,
    int? maxRelayLeaves,
    String? relayBackupHubId,
  }) => NetworkDraft(
    transportMode: transportMode ?? this.transportMode,
    iceServers: iceServers ?? this.iceServers,
    defaultProfile: defaultProfile ?? this.defaultProfile,
    budgetKbps: budgetKbps ?? this.budgetKbps,
    maxStreams: maxStreams ?? this.maxStreams,
    relayHubEnabled: relayHubEnabled ?? this.relayHubEnabled,
    maxRelayLeaves: maxRelayLeaves ?? this.maxRelayLeaves,
    relayBackupHubId: relayBackupHubId ?? this.relayBackupHubId,
  );

  AppConfig applyTo(AppConfig c) {
    final backup = relayBackupHubId.trim();
    return c.copyWith(
      transportMode: transportMode,
      iceServers: iceServers,
      defaultProfile: defaultProfile,
      budgetKbps: budgetKbps,
      maxStreams: maxStreams,
      relayHubEnabled: relayHubEnabled,
      maxRelayLeaves: maxRelayLeaves,
      relayBackupHubId: backup.isEmpty ? null : backup,
      clearRelayBackupHub: backup.isEmpty,
    );
  }
}

/// Simpan pengaturan jaringan dan sebarkan ke perangkat aktif.
class NetworkSettingsService {
  NetworkSettingsService(this.ref);

  final Ref ref;

  AppLogger get _log => ref.read(loggerProvider.notifier);

  /// Simpan draf ke config. Melempar [ArgumentError] bila tidak valid.
  Future<void> save(NetworkDraft draft) async {
    final errors = draft.validate();
    if (errors.isNotEmpty) throw ArgumentError(errors.join('; '));
    await ref.read(configProvider.notifier).mutate(draft.applyTo);
    // Peran hub / batas leaf berlaku segera (tanpa restart server).
    await ref.read(relayManagerProvider).onConfigChanged();
    // Kredensial TURN tidak ditulis ke log.
    _log.info(
      LogSource.server,
      'pengaturan jaringan disimpan: mode ${draft.transportMode.wire}, '
      '${draft.iceServers.length} ICE server',
    );
  }

  /// Kirim `config_update` (dengan ICE restart) ke semua perangkat terhubung.
  /// Mengembalikan jumlah perangkat yang dikirimi.
  ///
  /// Pengiriman lewat antrean ber-rate-limit (Stage 6): 100 PC tidak dikirimi
  /// 100 frame dalam satu putaran event loop.
  int applyToDevices() {
    final cfg = ref.read(configValueProvider);
    final hub = ref.read(signalingHubProvider);
    final msg = SignalMessage.configUpdate(
      transportMode: cfg.transportMode,
      iceServers: cfg.iceServers.map((e) => e.toJson()).toList(),
      defaultProfile: cfg.defaultProfile,
      iceRestart: true,
    );
    unawaited(hub.broadcastLimited(msg));
    final count = hub.connectedCount;
    _log.info(LogSource.server, 'config_update dikirim ke $count perangkat');
    return count;
  }
}

final networkSettingsServiceProvider = Provider<NetworkSettingsService>(
  (ref) => NetworkSettingsService(ref),
);

final iceServerProbeProvider = Provider<IceServerProbe>(
  (ref) => const IceServerProbe(),
);
