import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_webrtc/flutter_webrtc.dart';

import '../audio/audio_mixer.dart';
import 'media_source.dart';
import 'renderer_pool.dart';

/// Menampilkan satu `MediaStream` remote di UI server.
///
/// Renderer dipakai bersama lewat pool (B5.3): tiap tampilan mengambil
/// renderer dari pool dengan `viewKey` sendiri dan melepaskannya saat widget
/// dibuang.
class LiveView extends StatefulWidget {
  const LiveView({
    super.key,
    required this.stream,
    this.mirror = false,
    this.objectFit = RTCVideoViewObjectFit.RTCVideoViewObjectFitContain,
  });

  final MediaStream stream;
  final bool mirror;
  final RTCVideoViewObjectFit objectFit;

  @override
  State<LiveView> createState() => _LiveViewState();
}

class _LiveViewState extends State<LiveView> {
  final RTCVideoRenderer _renderer = RTCVideoRenderer();

  @override
  void initState() {
    super.initState();
    _renderer.initialize();
    _renderer.srcObject = widget.stream;
  }

  @override
  void didUpdateWidget(covariant LiveView oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!identical(oldWidget.stream, widget.stream)) {
      _renderer.srcObject = widget.stream;
    }
  }

  @override
  void dispose() {
    _renderer.srcObject = null;
    _renderer.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return RTCVideoView(
      _renderer,
      mirror: widget.mirror,
      objectFit: widget.objectFit,
    );
  }
}

/// Versi yang memakai [RendererPool] (satu renderer per `viewKey`).
class PooledLiveView extends ConsumerStatefulWidget {
  const PooledLiveView({
    super.key,
    required this.sourceId,
    required this.viewKey,
    this.mirror = false,
    this.objectFit = RTCVideoViewObjectFit.RTCVideoViewObjectFitContain,
  });

  final String sourceId;
  final String viewKey;
  final bool mirror;
  final RTCVideoViewObjectFit objectFit;

  @override
  ConsumerState<PooledLiveView> createState() => _PooledLiveViewState();
}

class _PooledLiveViewState extends ConsumerState<PooledLiveView> {
  RTCVideoRenderer? _renderer;

  /// Disimpan di field: `ref` tidak boleh dipakai di `dispose()`.
  late final RendererPool _pool;

  @override
  void initState() {
    super.initState();
    _pool = ref.read(rendererPoolProvider.notifier);
    // Jangan ambil renderer saat build: `acquire()` bisa menulis log (provider)
    // dan Riverpod menolak perubahan state saat widget tree dibangun.
    WidgetsBinding.instance.addPostFrameCallback((_) => _acquire());
  }

  @override
  void dispose() {
    _pool.release(widget.viewKey);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    // Sumber bisa muncul belakangan (stream masuk setelah kartu dirender).
    //onton subscribe supaya preview langsung terisi begitu sumber ada.
    final ready = ref.watch(
      liveSourcesProvider.select((s) => s.containsKey(widget.sourceId)),
    );
    if (ready && _renderer == null) {
      WidgetsBinding.instance.addPostFrameCallback((_) => _acquire());
    }

    final renderer = _renderer;
    if (renderer == null) {
      return const ColoredBox(
        color: Color(0xFF101010),
        child: Center(
          child: Text('Menyiapkan video…',
              style: TextStyle(color: Color(0xFFA0A0A0), fontSize: 12)),
        ),
      );
    }
    return RTCVideoView(
      renderer,
      mirror: widget.mirror,
      objectFit: widget.objectFit,
    );
  }

  Future<void> _acquire() async {
    if (!mounted || _renderer != null) return;
    final renderer = await ref.read(rendererPoolProvider.notifier).acquire(
          sourceId: widget.sourceId,
          viewKey: widget.viewKey,
        );
    if (!mounted) {
      if (renderer != null) {
        ref.read(rendererPoolProvider.notifier).release(widget.viewKey);
      }
      return;
    }
    if (renderer == null) return;
    setState(() => _renderer = renderer);
    // Terapkan volume mixer ke renderer yang baru dibuat.
    ref.read(audioMixerProvider.notifier).apply(widget.sourceId);
  }
}
