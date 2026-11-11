import 'package:flutter/material.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/protocol/protocol.dart';
import '../../features/signaling/connection_manager.dart';
import '../../features/youtube/youtube_url.dart';
import '../theme/app_theme.dart';
import '../theme/responsive.dart';

/// Entri link yang sudah dikirim dari HP ini.
class _OpenedLink {
  const _OpenedLink({
    required this.label,
    required this.isYoutube,
    required this.value,
  });

  final String label;
  final bool isYoutube;

  /// videoId untuk YouTube, URL untuk web.
  final String value;
}

/// Kirim link YouTube atau halaman web ke semua PC terhubung. Link langsung
/// tampil di Program + output (auto-show), tanpa menunggu operator.
class LinkScreen extends ConsumerStatefulWidget {
  const LinkScreen({super.key, this.embedded = false});

  /// True saat dipakai di dalam tab (tanpa Scaffold/AppBar sendiri).
  final bool embedded;

  @override
  ConsumerState<LinkScreen> createState() => _LinkScreenState();
}

class _LinkScreenState extends ConsumerState<LinkScreen> {
  final _url = TextEditingController();
  final _title = TextEditingController();
  final List<_OpenedLink> _opened = [];
  String? _error;

  @override
  void dispose() {
    _url.dispose();
    _title.dispose();
    super.dispose();
  }

  void _open() {
    final raw = _url.text.trim();
    if (raw.isEmpty) {
      setState(() => _error = 'Masukkan link dulu');
      return;
    }
    final manager = ref.read(connectionManagerProvider.notifier);
    if (!ref.read(connectionManagerProvider).hasConnected) {
      setState(() => _error = 'Belum terhubung ke server');
      return;
    }

    final title = _title.text.trim();
    final videoId = parseYoutubeVideoId(raw);
    final _OpenedLink entry;
    if (videoId != null) {
      manager.broadcast(
        SignalMessage.youtubeOpen(
          videoId: videoId,
          title: title.isEmpty ? null : title,
        ),
      );
      entry = _OpenedLink(
        label: title.isEmpty ? 'YouTube $videoId' : title,
        isYoutube: true,
        value: videoId,
      );
    } else {
      // Tanpa skema → anggap https.
      final url = raw.contains('://') ? raw : 'https://$raw';
      final uri = Uri.tryParse(url);
      if (uri == null ||
          !(uri.scheme == 'http' || uri.scheme == 'https') ||
          uri.host.isEmpty ||
          !uri.host.contains('.')) {
        setState(() => _error = 'Link tidak dikenali');
        return;
      }
      manager.broadcast(
        SignalMessage.webOpen(url: url, title: title.isEmpty ? null : title),
      );
      entry = _OpenedLink(
        label: title.isEmpty ? uri.host : title,
        isYoutube: false,
        value: url,
      );
    }

    setState(() {
      _error = null;
      _opened.removeWhere((e) => e.value == entry.value);
      _opened.insert(0, entry);
    });
    _url.clear();
    _title.clear();
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(content: Text('Dikirim — langsung tampil di PC')),
    );
  }

  void _close(_OpenedLink link) {
    final manager = ref.read(connectionManagerProvider.notifier);
    manager.broadcast(
      link.isYoutube
          ? SignalMessage.youtubeClose(videoId: link.value)
          : SignalMessage.webClose(url: link.value),
    );
    setState(() => _opened.remove(link));
  }

  @override
  Widget build(BuildContext context) {
    final report = ref.watch(connectionManagerProvider).lastBroadcast;
    final body = ListView(
      padding: Responsive.pagePadding(context),
      children: [
        TextField(
          controller: _url,
          decoration: InputDecoration(
            labelText: 'Link YouTube atau halaman web',
            hintText: 'https://…',
            errorText: _error,
          ),
          keyboardType: TextInputType.url,
          onSubmitted: (_) => _open(),
        ),
        const SizedBox(height: AppSpacing.sm),
        TextField(
          controller: _title,
          decoration: const InputDecoration(labelText: 'Judul (opsional)'),
        ),
        const SizedBox(height: AppSpacing.md),
        FilledButton.icon(
          icon: const Icon(LucideIcons.play),
          label: const Text('Tampilkan di PC'),
          onPressed: _open,
        ),
        const SizedBox(height: AppSpacing.sm),
        const Text(
          'Link YouTube diputar lewat pemutar resmi; link lain dibuka sebagai '
          'halaman web (butuh internet di PC). Langsung tampil di semua PC '
          'yang terhubung. Maksimal 2 per jenis.',
          style: TextStyle(color: AppColors.textSecondary, fontSize: 12),
        ),
        if (report.targets > 0) ...[
          const SizedBox(height: AppSpacing.sm),
          Text(
            'Broadcast terakhir: ${report.summary}',
            style: TextStyle(
              color: report.allOk ? AppColors.textSecondary : AppColors.onAir,
              fontSize: 12,
            ),
          ),
        ],
        if (_opened.isNotEmpty) ...[
          const SizedBox(height: AppSpacing.lg),
          const Text(
            'Dikirim dari HP ini',
            style: TextStyle(fontWeight: FontWeight.w600),
          ),
          for (final link in _opened)
            ListTile(
              contentPadding: EdgeInsets.zero,
              leading: Icon(
                link.isYoutube ? LucideIcons.monitorPlay : LucideIcons.globe,
              ),
              title: Text(
                link.label,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),
              subtitle: link.isYoutube
                  ? null
                  : Text(
                      link.value,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
              trailing: TextButton(
                onPressed: () => _close(link),
                child: const Text('Tutup'),
              ),
            ),
        ],
      ],
    );

    if (widget.embedded) return body;
    final constrained = Responsive.constrain(body);

    return Scaffold(
      appBar: AppBar(title: const Text('YouTube & Web')),
      body: constrained,
    );
  }
}
