import 'package:flutter/material.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/protocol/protocol.dart';
import '../../features/signaling/signaling_client.dart';
import '../../features/stage/stage_status.dart';
import '../../features/stage/studio_control.dart';
import '../../features/stage/studio_snapshot.dart';
import '../theme/app_theme.dart';
import '../theme/responsive.dart';

/// Kontrol studio untuk HP operator (B8.4).
///
/// Semua perubahan dikirim ke server sebagai `stage_command`; server yang
/// mengubah state stage dan membalas `stage_snapshot`.
class StudioScreen extends ConsumerWidget {
  const StudioScreen({super.key});

  /// Layout yang bisa dipilih (harus sama dengan server).
  static const layouts = <String, String>{
    'single': 'Single',
    'side_by_side': 'Side by Side',
    'grid2x2': 'Grid 2×2',
    'grid3x3': 'Grid 3×3',
    'pip1': 'PIP 1',
    'pip3': 'PIP 3',
    'spotlight_filmstrip': 'Spotlight',
  };

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final snapshot = ref.watch(studioSnapshotProvider);
    final status = ref.watch(stageSnapshotProvider);
    final connection = ref.watch(signalingClientProvider);
    final control = ref.read(studioControlProvider);

    if (!control.isOperator) {
      return Scaffold(
        appBar: AppBar(title: const Text('Kontrol Studio')),
        body: Center(
          child: Padding(
            padding: const EdgeInsets.all(AppSpacing.lg),
            child: Text(
              'Perangkat ini bukan operator.\n'
              'Minta operator PC memberi role operator.',
              textAlign: TextAlign.center,
              style: const TextStyle(color: AppColors.textSecondary),
            ),
          ),
        ),
      );
    }

    return Scaffold(
      appBar: AppBar(title: const Text('Kontrol Studio')),
      body: Responsive.constrain(
        ListView(
          padding: Responsive.pagePadding(context),
          children: [
            _StatusCard(
              serverName: connection.serverName,
              status: status.status,
              layoutId: snapshot.program.layoutId,
            ),
            const SizedBox(height: AppSpacing.md),
            _TakeCard(
              previewLayout: snapshot.preview.layoutId,
              programLayout: snapshot.program.layoutId,
              control: control,
            ),
            const SizedBox(height: AppSpacing.md),
            _LayoutCard(layoutId: snapshot.program.layoutId, control: control),
            const SizedBox(height: AppSpacing.md),
            _SourcesCard(snapshot: snapshot, control: control),
            if (snapshot.scenes.isNotEmpty) ...[
              const SizedBox(height: AppSpacing.md),
              _ScenesCard(snapshot: snapshot, control: control),
            ],
            const SizedBox(height: AppSpacing.md),
            _MasterCard(snapshot: snapshot, control: control),
          ],
        ),
      ),
    );
  }
}

class _StatusCard extends StatelessWidget {
  const _StatusCard({
    required this.serverName,
    required this.status,
    required this.layoutId,
  });

  final String? serverName;
  final StageStatus status;
  final String layoutId;

  @override
  Widget build(BuildContext context) {
    final color = switch (status) {
      StageStatus.onAir => AppColors.onAir,
      StageStatus.preview => AppColors.preview,
      StageStatus.standby => AppColors.textSecondary,
    };
    return Card(
      color: AppColors.surface,
      child: Padding(
        padding: const EdgeInsets.all(AppSpacing.md),
        child: Row(
          children: [
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    'Server: ${serverName ?? '-'}',
                    style: const TextStyle(
                      color: AppColors.textSecondary,
                      fontSize: 12,
                    ),
                  ),
                  const SizedBox(height: AppSpacing.xs),
                  Text(
                    'Layout program: $layoutId',
                    style: const TextStyle(
                      color: AppColors.textSecondary,
                      fontSize: 12,
                    ),
                  ),
                ],
              ),
            ),
            Container(
              padding: const EdgeInsets.symmetric(
                horizontal: AppSpacing.sm,
                vertical: 4,
              ),
              decoration: BoxDecoration(
                color: color.withValues(alpha: 0.2),
                borderRadius: BorderRadius.circular(4),
              ),
              child: Text(
                status.wire,
                style: TextStyle(
                  color: color,
                  fontSize: 12,
                  fontWeight: FontWeight.w700,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _TakeCard extends StatelessWidget {
  const _TakeCard({
    required this.previewLayout,
    required this.programLayout,
    required this.control,
  });

  final String previewLayout;
  final String programLayout;
  final StudioControl control;

  @override
  Widget build(BuildContext context) {
    final different = previewLayout != programLayout;
    return Card(
      color: AppColors.surface,
      child: Padding(
        padding: const EdgeInsets.all(AppSpacing.md),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            FilledButton(
              style: FilledButton.styleFrom(
                backgroundColor: AppColors.onAir,
                padding: const EdgeInsets.symmetric(vertical: AppSpacing.lg),
              ),
              onPressed: () => control.take(),
              child: const Text(
                'TAKE',
                style: TextStyle(fontSize: 18, fontWeight: FontWeight.w800),
              ),
            ),
            const SizedBox(height: AppSpacing.sm),
            Row(
              children: [
                Expanded(
                  child: OutlinedButton(
                    onPressed: () => control.take(transition: Transition.cut),
                    child: const Text('Cut'),
                  ),
                ),
                const SizedBox(width: AppSpacing.sm),
                Expanded(
                  child: OutlinedButton(
                    onPressed: () => control.take(transition: Transition.fade),
                    child: const Text('Fade'),
                  ),
                ),
              ],
            ),
            if (different)
              const Padding(
                padding: EdgeInsets.only(top: AppSpacing.sm),
                child: Text(
                  'Preview berbeda dari Program.',
                  style: TextStyle(
                    color: AppColors.textSecondary,
                    fontSize: 11,
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }
}

class _LayoutCard extends StatelessWidget {
  const _LayoutCard({required this.layoutId, required this.control});

  final String layoutId;
  final StudioControl control;

  @override
  Widget build(BuildContext context) {
    return Card(
      color: AppColors.surface,
      child: Padding(
        padding: const EdgeInsets.all(AppSpacing.md),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text(
              'Layout program',
              style: TextStyle(color: AppColors.text, fontSize: 13),
            ),
            const SizedBox(height: AppSpacing.sm),
            Wrap(
              spacing: AppSpacing.sm,
              runSpacing: AppSpacing.sm,
              children: [
                for (final entry in StudioScreen.layouts.entries)
                  ChoiceChip(
                    label: Text(
                      entry.value,
                      style: const TextStyle(fontSize: 12),
                    ),
                    selected: entry.key == layoutId,
                    onSelected: (_) => control.setLayout('program', entry.key),
                  ),
              ],
            ),
            const SizedBox(height: AppSpacing.sm),
            TextButton(
              onPressed: () => control.setLayout('preview', layoutId),
              child: const Text(
                'Terapkan juga ke Preview',
                style: TextStyle(fontSize: 12),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _SourcesCard extends StatelessWidget {
  const _SourcesCard({required this.snapshot, required this.control});

  final StudioSnapshot snapshot;
  final StudioControl control;

  @override
  Widget build(BuildContext context) {
    final usedSlots = snapshot.program.slots
        .map((s) => s.sourceId)
        .whereType<String>()
        .toSet();

    return Card(
      color: AppColors.surface,
      child: Padding(
        padding: const EdgeInsets.all(AppSpacing.md),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text(
              'Sumber',
              style: TextStyle(color: AppColors.text, fontSize: 13),
            ),
            const SizedBox(height: AppSpacing.sm),
            if (snapshot.sources.isEmpty)
              const Text(
                'Belum ada sumber.',
                style: TextStyle(color: AppColors.textSecondary, fontSize: 12),
              ),
            for (final source in snapshot.sources)
              ListTile(
                dense: true,
                contentPadding: EdgeInsets.zero,
                title: Text(
                  source.deviceName,
                  style: const TextStyle(color: AppColors.text, fontSize: 13),
                ),
                subtitle: Text(
                  '${source.type}${usedSlots.contains(source.sourceId) ? ' · di program' : ''}',
                  style: const TextStyle(
                    color: AppColors.textSecondary,
                    fontSize: 11,
                  ),
                ),
                trailing: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    IconButton(
                      tooltip: 'Preview',
                      icon: const Icon(LucideIcons.eye, size: 18),
                      onPressed: () => control.assignSlot(
                        'preview',
                        _firstFreeSlot(snapshot.preview),
                        source.sourceId,
                      ),
                    ),
                    IconButton(
                      tooltip: 'Program',
                      icon: const Icon(LucideIcons.play, size: 18),
                      onPressed: () => control.showSingle(source.sourceId),
                    ),
                  ],
                ),
              ),
          ],
        ),
      ),
    );
  }

  int _firstFreeSlot(StudioBusSnapshot bus) {
    final used = bus.slots
        .where((s) => s.sourceId != null)
        .map((s) => s.index)
        .toSet();
    var i = 0;
    while (used.contains(i)) {
      i++;
    }
    return i;
  }
}

class _ScenesCard extends StatelessWidget {
  const _ScenesCard({required this.snapshot, required this.control});

  final StudioSnapshot snapshot;
  final StudioControl control;

  @override
  Widget build(BuildContext context) {
    return Card(
      color: AppColors.surface,
      child: Padding(
        padding: const EdgeInsets.all(AppSpacing.md),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text(
              'Scene',
              style: TextStyle(color: AppColors.text, fontSize: 13),
            ),
            const SizedBox(height: AppSpacing.sm),
            Wrap(
              spacing: AppSpacing.sm,
              children: [
                for (final scene in snapshot.scenes)
                  ActionChip(
                    label: Text(
                      scene.hotkey != null
                          ? '${scene.hotkey}. ${scene.name}'
                          : scene.name,
                      style: const TextStyle(fontSize: 12),
                    ),
                    onPressed: () => control.recallScene(scene.id),
                  ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

class _MasterCard extends StatelessWidget {
  const _MasterCard({required this.snapshot, required this.control});

  final StudioSnapshot snapshot;
  final StudioControl control;

  @override
  Widget build(BuildContext context) {
    return Card(
      color: AppColors.surface,
      child: Padding(
        padding: const EdgeInsets.all(AppSpacing.md),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                const Text(
                  'Volume master',
                  style: TextStyle(color: AppColors.text, fontSize: 13),
                ),
                const Spacer(),
                Text(
                  '${(snapshot.master * 100).round()}%',
                  style: const TextStyle(
                    color: AppColors.textSecondary,
                    fontSize: 12,
                  ),
                ),
              ],
            ),
            Slider(
              value: snapshot.master.clamp(0.0, 1.0),
              onChanged: (v) => control.setMasterVolume(v),
            ),
          ],
        ),
      ),
    );
  }
}
