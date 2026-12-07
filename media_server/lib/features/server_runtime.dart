import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../core/config/config_store.dart';
import '../core/logger/app_logger.dart';
import '../core/network/server_service.dart';
import '../core/network/server_identity.dart';
import 'activity/activity_feed.dart';
import 'devices/device_registry.dart';
import 'discovery/mdns_broadcaster.dart';
import 'pairing/pin_controller.dart';
import 'player/media_control_service.dart';
import 'relay/relay_leaf.dart';
import 'relay/relay_manager.dart';
import 'stage/stage_commands.dart';
import 'stage/stage_sync.dart';
import 'upload/upload_chain.dart';
import 'webrtc/peer_manager.dart';
import 'webrtc/quality_manager.dart';
import 'webrtc/resolution_requests.dart';
import 'wallpaper/wallpaper_service.dart';
import 'window/window_command_handler.dart';
import 'web/web_service.dart';
import 'youtube/youtube_service.dart';

/// Menyalakan semua layanan server saat aplikasi mulai, dan restart saat
/// port/nama berubah.
class ServerRuntime {
  ServerRuntime(this.ref);
  final Ref ref;
  bool _started = false;

  Future<void> start() async {
    if (_started) return;
    _started = true;
    final log = ref.read(loggerProvider.notifier);
    final cfg = await ref.read(configProvider.future);

    log.info(LogSource.server, 'NSVC Server mulai (v$appVersion)');
    ref.read(pinProvider); // generate PIN
    ref.read(lanAddressProvider);
    // Baca MAC address sekali di muka supaya `server_info` tidak perlu
    // menjalankan proses OS di tengah handshake.
    await ref.read(serverIdentityProvider).warmUp();
    ref.read(deviceRegistryProvider.notifier).startPingLoop();
    // Handler WebRTC (offer/answer/ice) didaftarkan ke hub.
    ref.read(peerManagerProvider).attach();
    // Relay: hub (fan-out ke PC lain) dan leaf (terima dari hub).
    // Handler didaftarkan sebelum listen supaya pesan awal tidak terlewat.
    ref.read(relayManagerProvider).attach();
    ref.read(relayLeafProvider).attach();
    // Upload berantai (Stage 5): handler `file_uploaded` beralamat harus
    // terdaftar sebelum server menerima pesan dari HP.
    ref.read(uploadChainProvider).attach();
    // Sinkronisasi status stage ke perangkat + persistensi stage.json.
    ref.read(stageSyncProvider).start();
    // Handler show_request & stage_command dari HP.
    ref.read(stageCommandServiceProvider).attach();
    // Handler youtube_open/close dan wallpaper_set.
    ref.read(youtubeServiceProvider).attach();
    ref.read(webServiceProvider).attach();
    ref.read(wallpaperServiceProvider).attach();
    // Handler window_command dari HP operator (minimize/restore/query).
    ref.read(windowCommandHandlerProvider);
    // Handler control dari HP operator (play/pause/seek/volume berkas).
    ref.read(mediaControlServiceProvider).attach();
    // quality_request mengikuti posisi stage, budget, dan kondisi jaringan.
    ref.read(qualityManagerProvider).start();
    // resolution_request dari HP membatasi profil kualitas per perangkat.
    ref.read(resolutionRequestsProvider);

    try {
      await ref.read(serverServiceProvider).start(cfg.port);
    } catch (_) {
      // status error sudah dicatat ServerService
    }
    // Umumkan port yang BENAR-BENAR dipakai: bisa berbeda dari cfg.port bila
    // port pilihan sedang dipakai dan ServerService memilih port berikutnya.
    final activePort = ref.read(serverServiceProvider).boundPort ?? cfg.port;
    // Identitas relay (`ip:port`) baru pasti setelah port terikat.
    await ref.read(relayManagerProvider).start();
    await ref
        .read(mdnsProvider.notifier)
        .start(serverName: effectiveServerName(cfg), port: activePort);
    ref
        .read(activityFeedProvider.notifier)
        .add('Server dimulai di port $activePort', ActivityKind.system);

    // Port berubah → restart server (semua HP tersambung ulang).
    // Nama berubah → cukup umumkan ulang mDNS; koneksi HP tetap hidup dan
    // `SignalingHub.renameServer` sudah mengirim `server_info` ke semua HP.
    var lastPort = cfg.port;
    var lastName = cfg.serverName;
    ref.listen(configValueProvider, (prev, next) async {
      final portChanged = next.port != lastPort;
      final nameChanged = next.serverName != lastName;
      if (!portChanged && !nameChanged) return;
      lastPort = next.port;
      lastName = next.serverName;
      if (portChanged) {
        log.info(LogSource.server, 'port berubah → restart server & mDNS');
        try {
          await ref.read(serverServiceProvider).start(next.port);
        } catch (_) {}
        // Port bisa berubah → identitas relay ikut berubah.
        await ref.read(relayManagerProvider).start();
      } else {
        log.info(LogSource.server, 'nama server berubah → mDNS diperbarui');
      }
      final port = ref.read(serverServiceProvider).boundPort ?? next.port;
      await ref
          .read(mdnsProvider.notifier)
          .start(serverName: effectiveServerName(next), port: port);
    });
  }

  Future<void> stop() async {
    // Idempoten: `onDispose` memanggil stop lagi setelah stop eksplisit, dan
    // `ref.read` di dalam lifecycle dilarang Riverpod.
    if (!_started) return;
    _started = false;
    await ref.read(mdnsProvider.notifier).stop();
    await ref.read(serverServiceProvider).stop();
  }
}

final serverRuntimeProvider = Provider<ServerRuntime>((ref) {
  ref.keepAlive();
  final r = ServerRuntime(ref);
  ref.onDispose(r.stop);
  return r;
});
