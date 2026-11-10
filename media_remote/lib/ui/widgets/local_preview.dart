import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_webrtc/flutter_webrtc.dart';

import '../../features/webrtc/rtc_sender.dart';
import '../theme/app_theme.dart';

/// Preview lokal kamera di HP.
class LocalPreview extends ConsumerWidget {
  const LocalPreview({super.key, this.height = 180});

  final double height;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final sender = ref.watch(rtcSenderProvider);
    final stream = ref.read(rtcSenderProvider.notifier).localStream;
    if (!sender.active || stream == null) return const SizedBox.shrink();

    return ClipRRect(
      borderRadius: BorderRadius.circular(8),
      child: SizedBox(
        height: height,
        width: double.infinity,
        child: _PreviewSurface(key: ValueKey(sender.streamId), stream: stream),
      ),
    );
  }
}

class _PreviewSurface extends StatefulWidget {
  const _PreviewSurface({super.key, required this.stream});
  final MediaStream stream;

  @override
  State<_PreviewSurface> createState() => _PreviewSurfaceState();
}

class _PreviewSurfaceState extends State<_PreviewSurface> {
  final RTCVideoRenderer _renderer = RTCVideoRenderer();
  bool _ready = false;
  bool _disposed = false;

  @override
  void initState() {
    super.initState();
    _init();
  }

  /// `initialize()` bersifat async: `srcObject` baru boleh diisi setelah
  /// texture renderer siap, kalau tidak flutter_webrtc melempar
  /// "Call initialize before setting the stream".
  Future<void> _init() async {
    await _renderer.initialize();
    if (_disposed) {
      await _renderer.dispose();
      return;
    }
    _renderer.srcObject = widget.stream;
    if (mounted) setState(() => _ready = true);
  }

  @override
  void didUpdateWidget(covariant _PreviewSurface oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (_ready && widget.stream != oldWidget.stream) {
      _renderer.srcObject = widget.stream;
    }
  }

  @override
  void dispose() {
    _disposed = true;
    if (_ready) {
      _renderer.srcObject = null;
      _renderer.dispose();
    }
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return ColoredBox(
      color: AppColors.surfaceAlt,
      child: _ready
          ? RTCVideoView(
              _renderer,
              mirror: true,
              objectFit: RTCVideoViewObjectFit.RTCVideoViewObjectFitContain,
            )
          : const Center(
              child: SizedBox(
                width: 24,
                height: 24,
                child: CircularProgressIndicator(strokeWidth: 2),
              ),
            ),
    );
  }
}
