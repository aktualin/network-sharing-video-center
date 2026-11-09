import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_webrtc/flutter_webrtc.dart';

import '../audio/audio_mixer.dart';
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

  @override
  void initState() {
    super.initState();
    _acquire();
  }

  Future<void> _acquire() async {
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
    setState(() => _renderer = renderer);
    // Terapkan volume mixer ke renderer yang baru dibuat.
    ref.read(audioMixerProvider.notifier).apply(widget.sourceId);
  }

  @override
  void dispose() {
    ref.read(rendererPoolProvider.notifier).release(widget.viewKey);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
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
}
