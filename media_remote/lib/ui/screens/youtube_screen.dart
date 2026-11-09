import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/protocol/protocol.dart';
import '../../features/signaling/signaling_client.dart';
import '../../features/stage/stage_status.dart';
import '../../features/youtube/youtube_url.dart';
import '../theme/app_theme.dart';

/// Kirim video YouTube ke server (B9.4). Server memutarnya lewat embed
/// resmi; HP hanya mengirim videoId.
class YoutubeScreen extends ConsumerStatefulWidget {
  const YoutubeScreen({super.key});

  @override
  ConsumerState<YoutubeScreen> createState() => _YoutubeScreenState();
}

class _YoutubeScreenState extends ConsumerState<YoutubeScreen> {
  final _url = TextEditingController();
  final _title = TextEditingController();
  final List<String> _opened = [];
  String? _error;

  @override
  void dispose() {
    _url.dispose();
    _title.dispose();
    super.dispose();
  }

  void _open() {
    final videoId = parseYoutubeVideoId(_url.text);
    if (videoId == null) {
      setState(() => _error = 'Link YouTube tidak dikenali');
      return;
    }
    final title = _title.text.trim();
    final sent = ref.read(signalingClientProvider.notifier).send(
          SignalMessage.youtubeOpen(videoId: videoId, title: title.isEmpty ? null : title),
        );
    setState(() {
      _error = sent ? null : 'Belum terhubung ke server';
      if (sent && !_opened.contains(videoId)) _opened.insert(0, videoId);
    });
    if (sent) {
      _url.clear();
      _title.clear();
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Dikirim ke server. Operator memilih slot tampilnya.')),
      );
    }
  }

  void _requestShow(String videoId) {
    final sent = ref
        .read(showRequestProvider.notifier)
        .send(sourceId: SourceId.youtube(videoId), message: 'YouTube $videoId');
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(
      content: Text(sent ? 'Permintaan tampil dikirim ke operator' : 'Belum terhubung ke server'),
    ));
  }

  void _close(String videoId) {
    ref.read(signalingClientProvider.notifier).send(SignalMessage.youtubeClose(videoId: videoId));
    setState(() => _opened.remove(videoId));
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('YouTube')),
      body: ListView(
        padding: const EdgeInsets.all(AppSpacing.lg),
        children: [
          TextField(
            controller: _url,
            decoration: InputDecoration(
              labelText: 'Link YouTube',
              hintText: 'https://youtu.be/…',
              errorText: _error,
            ),
            keyboardType: TextInputType.url,
          ),
          const SizedBox(height: AppSpacing.sm),
          TextField(
            controller: _title,
            decoration: const InputDecoration(labelText: 'Judul (opsional)'),
          ),
          const SizedBox(height: AppSpacing.md),
          FilledButton.icon(
            icon: const Icon(Icons.send),
            label: const Text('Kirim ke server'),
            onPressed: _open,
          ),
          const SizedBox(height: AppSpacing.sm),
          const Text(
            'Diputar di PC lewat pemutar YouTube resmi (butuh internet di PC). '
            'Maksimal 2 video aktif.',
            style: TextStyle(color: AppColors.textSecondary, fontSize: 12),
          ),
          if (_opened.isNotEmpty) ...[
            const SizedBox(height: AppSpacing.lg),
            const Text('Dikirim dari HP ini', style: TextStyle(fontWeight: FontWeight.w600)),
            for (final id in _opened)
              ListTile(
                contentPadding: EdgeInsets.zero,
                leading: const Icon(Icons.smart_display_outlined),
                title: Text(id),
                trailing: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    TextButton(
                      onPressed: () => _requestShow(id),
                      child: const Text('Minta tampil'),
                    ),
                    TextButton(
                      onPressed: () => _close(id),
                      child: const Text('Tutup'),
                    ),
                  ],
                ),
              ),
          ],
        ],
      ),
    );
  }
}
