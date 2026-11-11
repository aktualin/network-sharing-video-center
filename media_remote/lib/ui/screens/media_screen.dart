import 'package:flutter/material.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import 'link_screen.dart';
import 'upload_screen.dart';

/// Tab **Media**: satu tempat untuk berkas (upload) dan link YouTube/Web.
///
/// Sebelumnya keduanya adalah tab terpisah di bottom navigation; sekarang
/// digabung sebagai sub-tab supaya bottom navigation cukup lima tab.
class MediaScreen extends StatelessWidget {
  const MediaScreen({super.key});

  @override
  Widget build(BuildContext context) {
    return DefaultTabController(
      length: 2,
      child: Scaffold(
        appBar: AppBar(
          title: const Text('Media'),
          bottom: const TabBar(
            tabs: [
              Tab(icon: Icon(LucideIcons.folder), text: 'File'),
              Tab(
                icon: Icon(LucideIcons.monitorPlay),
                text: 'YouTube & Web',
              ),
            ],
          ),
        ),
        body: const TabBarView(
          children: [UploadScreen(embedded: true), LinkScreen(embedded: true)],
        ),
      ),
    );
  }
}
