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
  late final RTCVideoRenderer _renderer = RTCVideoRenderer();

  @override
  void initState() {
    super.initState();
    _renderer.initialize();
    _renderer.srcObject = widget.stream;
  }

  @override
  void dispose() {
    _renderer.srcObject = null;
    _renderer.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return ColoredBox(
      color: AppColors.surfaceAlt,
      child: RTCVideoView(
        _renderer,
        mirror: true,
        objectFit: RTCVideoViewObjectFit.RTCVideoViewObjectFitContain,
      ),
    );
  }
}
