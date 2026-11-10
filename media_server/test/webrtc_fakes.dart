import 'package:flutter/scheduler.dart';
import 'package:flutter_webrtc/flutter_webrtc.dart';
import 'package:media_server/core/logger/app_logger.dart';
import 'package:media_server/features/webrtc/media_source.dart';
import 'package:media_server/features/webrtc/renderer_pool.dart';

/// `MediaStream` palsu untuk widget test.
///
/// `flutter_webrtc` adalah plugin native sehingga tidak bisa dipakai di
/// widget test. Yang dibutuhkan hanya objek stream tanpa track.
class FakeMediaStream extends MediaStream {
  FakeMediaStream([String id = 'stream-1']) : super(id, 'remote');

  @override
  bool? get active => false;

  @override
  Future<void> getMediaTracks() async {}

  @override
  Future<void> addTrack(MediaStreamTrack track, {bool addToNative = true}) async {}

  @override
  Future<void> removeTrack(MediaStreamTrack track,
      {bool removeFromNative = true}) async {}

  @override
  List<MediaStreamTrack> getTracks() => const [];

  @override
  List<MediaStreamTrack> getAudioTracks() => const [];

  @override
  List<MediaStreamTrack> getVideoTracks() => const [];
}

/// Pool renderer palsu untuk widget test.
///
/// Meniru pool asli: kalau sumber belum ada → tulis log dan kembalikan null;
/// kalau ada → kembalikan renderer tanpa `initialize()` (butuh plugin native).
/// Semua pemanggilan dicatat beserta fase scheduler saat itu, supaya test bisa
/// memastikan `acquire()` tidak dipanggil saat widget tree dibangun.
class FakeRendererPool extends RendererPool {
  final List<String> calls = [];
  final List<SchedulerPhase> phases = [];

  @override
  Future<RTCVideoRenderer?> acquire({
    required String sourceId,
    required String viewKey,
  }) async {
    calls.add('$sourceId|$viewKey');
    phases.add(SchedulerBinding.instance.schedulerPhase);

    final source = ref.read(liveSourcesProvider)[sourceId];
    if (source == null) {
      ref.read(loggerProvider.notifier).warn(
            LogSource.webrtc,
            'sumber "$sourceId" tidak ada, renderer tidak dibuat',
          );
      return null;
    }
    return RTCVideoRenderer();
  }
}
