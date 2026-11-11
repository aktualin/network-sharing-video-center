import 'package:flutter/scheduler.dart';
import 'package:flutter_webrtc/flutter_webrtc.dart';
import 'package:media_server/core/logger/app_logger.dart';
import 'package:media_server/features/webrtc/media_source.dart';
import 'package:media_server/features/webrtc/renderer_pool.dart';

/// Track palsu untuk widget test (butuh `kind` untuk logika audio).
class FakeMediaStreamTrack extends MediaStreamTrack {
  FakeMediaStreamTrack(this.id, this.kind);

  @override
  final String? id;

  @override
  final String? kind;

  @override
  final String? label = 'fake';

  @override
  bool get enabled => true;

  @override
  set enabled(bool b) {}

  @override
  bool? get muted => false;

  @override
  Future<void> stop() async {}

  @Deprecated('use stop() instead')
  @override
  Future<void> dispose() async {}
}

/// `MediaStream` palsu untuk widget test.
///
/// `flutter_webrtc` adalah plugin native sehingga tidak bisa dipakai di
/// widget test. Yang dibutuhkan hanya objek stream tanpa track.
///
/// Track bisa disisipkan lewat [tracks] supaya logika berbasis track
/// (mis. `MediaSource.hasAudio`) bisa diuji.
class FakeMediaStream extends MediaStream {
  FakeMediaStream([String id = 'stream-1', List<MediaStreamTrack>? tracks])
    : _tracks = List.of(tracks ?? const []),
      super(id, 'remote');

  final List<MediaStreamTrack> _tracks;

  @override
  bool? get active => false;

  @override
  Future<void> getMediaTracks() async {}

  @override
  Future<void> addTrack(
    MediaStreamTrack track, {
    bool addToNative = true,
  }) async {
    _tracks.add(track);
  }

  @override
  Future<void> removeTrack(
    MediaStreamTrack track, {
    bool removeFromNative = true,
  }) async {
    _tracks.remove(track);
  }

  @override
  List<MediaStreamTrack> getTracks() => List.unmodifiable(_tracks);

  @override
  List<MediaStreamTrack> getAudioTracks() =>
      _tracks.where((t) => t.kind == 'audio').toList();

  @override
  List<MediaStreamTrack> getVideoTracks() =>
      _tracks.where((t) => t.kind == 'video').toList();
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
      ref
          .read(loggerProvider.notifier)
          .warn(
            LogSource.webrtc,
            'sumber "$sourceId" tidak ada, renderer tidak dibuat',
          );
      return null;
    }
    return RTCVideoRenderer();
  }
}
