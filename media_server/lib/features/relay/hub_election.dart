import 'package:nsvc_shared/nsvc_shared.dart';

export 'package:nsvc_shared/src/hub_failover.dart'
    show
        HubEndpoint,
        HubHeartbeatMonitor,
        failoverTarget,
        hubConflict,
        kHubFailoverGraceMs,
        kHubHeartbeatInterval,
        kHubHeartbeatTimeout,
        kHubMissedHeartbeats,
        kHubWatchdogInterval,
        resolveHubConflict;

/// Apakah [id] adalah salah satu alamat PC ini sendiri?
///
/// Dibandingkan dalam bentuk normal (`HubEndpoint.normalize`) karena HP bisa
/// menyebut PC ini lewat IP atau hostname mDNS.
bool isSelfHubId(String id, Iterable<String> selfIds) {
  final needle = HubEndpoint.normalize(id);
  return selfIds.any((self) => HubEndpoint.normalize(self) == needle);
}

/// `host:port` backup yang boleh diumumkan hub lewat
/// `topology_update.backupId`.
///
/// Null bila operator belum mengisi, nilainya tidak valid, atau justru
/// menunjuk PC ini sendiri (backup diri sendiri tidak ada artinya dan akan
/// membuat HP mempromosikan hub yang sama).
String? announcedBackupId({
  required String? pinned,
  required Iterable<String> selfIds,
}) {
  final parsed = HubEndpoint.parse(pinned);
  if (parsed == null) return null;
  if (isSelfHubId(parsed.id, selfIds)) return null;
  return parsed.id;
}
