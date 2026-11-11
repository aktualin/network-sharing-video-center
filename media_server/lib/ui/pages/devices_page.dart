import 'package:fluent_ui/fluent_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../../core/protocol/protocol.dart';
import '../../features/devices/connected_device.dart';
import '../../features/devices/device_registry.dart';
import '../theme/app_theme.dart';
import '../theme/responsive.dart';
import '../widgets/widgets.dart';

final selectedDeviceProvider = NotifierProvider<SelectedDevice, String?>(
  SelectedDevice.new,
);

class SelectedDevice extends Notifier<String?> {
  @override
  String? build() => null;
  void select(String? id) => state = id;
}

/// Aksi Stage dari halaman Perangkat; diisi Fase 7. Null = belum tersedia.
final deviceStageActionsProvider = Provider<DeviceStageActions?>((ref) => null);

abstract class DeviceStageActions {
  void showInProgram(String sourceId);
  void sendToPreview(String sourceId);
}

class DevicesPage extends ConsumerWidget {
  const DevicesPage({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final devices = ref.watch(sortedDevicesProvider);
    final selectedId = ref.watch(selectedDeviceProvider);
    final selected = selectedId == null
        ? null
        : ref.watch(deviceRegistryProvider)[selectedId];

    return ScaffoldPage(
      header: PageHeader(
        title: Text('Perangkat (${devices.where((d) => d.online).length})'),
      ),
      padding: const EdgeInsets.fromLTRB(
        AppSpacing.xl,
        0,
        AppSpacing.xl,
        AppSpacing.xl,
      ),
      content: devices.isEmpty
          ? const EmptyState(
              icon: LucideIcons.unplug,
              title: 'Belum ada perangkat',
              message: 'Buka NSVC Remote di HP, pilih server ini, lalu masukkan PIN.',
            )
          : LayoutBuilder(
              builder: (context, c) {
                // Lebar area konten menentukan berapa kolom tabel yang muat
                // dan apakah panel detail tampil di samping tabel atau
                // menggantikannya.
                final fullTable = c.maxWidth >= Responsive.tableCompactMax;
                final sidePanel = c.maxWidth >= Responsive.detailPanelMax;
                final columns = fullTable ? _fullColumns : _compactColumns;

                if (!sidePanel && selected != null) {
                  // Layout sempit: panel detail menggantikan tabel.
                  return _DetailPanel(
                    device: selected,
                    onClose: () =>
                        ref.read(selectedDeviceProvider.notifier).select(null),
                  );
                }

                return Row(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Expanded(
                      child: Column(
                        children: [
                          _TableHeader(columns: columns),
                          const SizedBox(height: AppSpacing.xs),
                          Expanded(
                            child: ListView.separated(
                              itemCount: devices.length,
                              separatorBuilder: (_, _) =>
                                  const SizedBox(height: AppSpacing.xs),
                              itemBuilder: (_, i) => _DeviceRow(
                                id: devices[i].deviceId,
                                selected: devices[i].deviceId == selectedId,
                                columns: columns,
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                    if (sidePanel && selected != null) ...[
                      const SizedBox(width: AppSpacing.l),
                      SizedBox(
                        width: 320,
                        child: _DetailPanel(device: selected),
                      ),
                    ],
                  ],
                );
              },
            ),
    );
  }
}

/// Definisi satu kolom tabel perangkat.
///
/// [width] `0` berarti kolom fleksibel (mengisi sisa ruang).
class _Col {
  const _Col(this.label, this.width, this.cell);

  final String label;
  final double width;
  final Widget Function(BuildContext, ConnectedDevice) cell;
}

/// Gaya angka tabular agar kolom tidak bergeser.
const _mono = TextStyle(
  fontFeatures: [FontFeature.tabularFigures()],
  fontSize: 13,
);

const _fullColumns = <_Col>[
  _Col('PERANGKAT', 0, _deviceCell),
  _Col('IP', 120, _ipCell),
  _Col('SEJAK', 70, _sinceCell),
  _Col('PING WS', 90, _pingCell),
  _Col('RTT RTC', 70, _rttCell),
  _Col('LOSS', 60, _lossCell),
  _Col('BITRATE', 80, _bitrateCell),
  _Col('FPS', 50, _fpsCell),
  _Col('TRANSPORT', 90, _transportCell),
  _Col('STAGE', 104, _stageCell),
  _Col('ROLE', 90, _roleCell),
];

/// Versi tabel untuk area sempit: hanya kolom yang paling penting.
const _compactColumns = <_Col>[
  _Col('PERANGKAT', 0, _deviceCell),
  _Col('IP', 110, _ipCell),
  _Col('PING WS', 80, _pingCell),
  _Col('TRANSPORT', 80, _transportCell),
  _Col('STAGE', 90, _stageCell),
  _Col('ROLE', 80, _roleCell),
];

Widget _deviceCell(BuildContext context, ConnectedDevice d) => Row(
  children: [
    DeviceAvatar(name: d.name, online: d.online, size: 28),
    const SizedBox(width: AppSpacing.s),
    Expanded(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(
            d.name,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: const TextStyle(fontWeight: FontWeight.w600),
          ),
          Text(
            d.model,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: const TextStyle(
              color: AppColors.textSecondary,
              fontSize: 11,
            ),
          ),
        ],
      ),
    ),
  ],
);

Widget _ipCell(BuildContext context, ConnectedDevice d) =>
    Text(d.ip, style: _mono);

Widget _sinceCell(BuildContext context, ConnectedDevice d) =>
    Text(DateFormat.Hm().format(d.connectedAt), style: _mono);

Widget _pingCell(BuildContext context, ConnectedDevice d) =>
    PingBadge(d.online ? d.wsPingMs : null);

Widget _rttCell(BuildContext context, ConnectedDevice d) =>
    Text(d.rtcRttMs == null ? '—' : '${d.rtcRttMs} ms', style: _mono);

Widget _lossCell(BuildContext context, ConnectedDevice d) => Text(
  d.packetLoss == null ? '—' : '${d.packetLoss!.toStringAsFixed(1)}%',
  style: _mono,
);

Widget _bitrateCell(BuildContext context, ConnectedDevice d) =>
    Text(d.bitrateKbps == null ? '—' : '${d.bitrateKbps} k', style: _mono);

Widget _fpsCell(BuildContext context, ConnectedDevice d) =>
    Text(d.fps?.toString() ?? '—', style: _mono);

Widget _transportCell(BuildContext context, ConnectedDevice d) =>
    TransportChip(protocol: d.transport, relay: d.isRelay);

Widget _stageCell(BuildContext context, ConnectedDevice d) =>
    OnAirBadge(d.stageStatus);

Widget _roleCell(BuildContext context, ConnectedDevice d) => RoleBadge(d.role);

class _TableHeader extends StatelessWidget {
  const _TableHeader({required this.columns});

  final List<_Col> columns;

  @override
  Widget build(BuildContext context) {
    const style = TextStyle(
      color: AppColors.textSecondary,
      fontSize: 11,
      fontWeight: FontWeight.w600,
    );
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: AppSpacing.m),
      child: Row(
        children: [
          for (final col in columns)
            col.width == 0
                ? Expanded(child: Text(col.label, style: style))
                : SizedBox(
                    width: col.width,
                    child: Text(col.label, style: style),
                  ),
        ],
      ),
    );
  }
}

/// Baris memakai `select` per perangkat agar hanya baris berubah yang
/// rebuild.
class _DeviceRow extends ConsumerWidget {
  const _DeviceRow({
    required this.id,
    required this.selected,
    required this.columns,
  });
  final String id;
  final bool selected;
  final List<_Col> columns;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final d = ref.watch(deviceRegistryProvider.select((m) => m[id]));
    if (d == null) return const SizedBox.shrink();
    final dim = d.online ? 1.0 : 0.45;

    return Opacity(
      opacity: dim,
      child: HoverCard(
        selected: selected,
        padding: const EdgeInsets.symmetric(
          horizontal: AppSpacing.m,
          vertical: AppSpacing.s,
        ),
        onTap: () => ref
            .read(selectedDeviceProvider.notifier)
            .select(selected ? null : id),
        child: Row(
          children: [
            for (final col in columns)
              col.width == 0
                  ? Expanded(child: col.cell(context, d))
                  : SizedBox(width: col.width, child: col.cell(context, d)),
          ],
        ),
      ),
    );
  }
}

class _DetailPanel extends ConsumerWidget {
  const _DetailPanel({required this.device, this.onClose});
  final ConnectedDevice device;

  /// Aksi menutup panel (dipakai saat panel menggantikan tabel di layout
  /// sempit). Null = tutup lewat provider.
  final VoidCallback? onClose;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final d = device;
    final reg = ref.read(deviceRegistryProvider.notifier);
    final stage = ref.watch(deviceStageActionsProvider);

    return HoverCard(
      padding: const EdgeInsets.all(AppSpacing.l),
      child: SingleChildScrollView(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                DeviceAvatar(name: d.name, online: d.online, size: 40),
                const SizedBox(width: AppSpacing.m),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        d.name,
                        style: const TextStyle(
                          fontSize: 16,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                      Text(
                        '${d.model} · ${d.osVersion}',
                        style: const TextStyle(
                          color: AppColors.textSecondary,
                          fontSize: 12,
                        ),
                      ),
                    ],
                  ),
                ),
                IconButton(
                  icon: const Icon(LucideIcons.x, size: 12),
                  onPressed: () {
                    if (onClose != null) {
                      onClose!();
                      return;
                    }
                    ref.read(selectedDeviceProvider.notifier).select(null);
                  },
                ),
              ],
            ),
            const SizedBox(height: AppSpacing.l),
            Row(
              children: [
                OnAirBadge(d.stageStatus),
                const SizedBox(width: AppSpacing.s),
                RoleBadge(d.role),
                const SizedBox(width: AppSpacing.s),
                TransportChip(protocol: d.transport, relay: d.isRelay),
              ],
            ),
            const SizedBox(height: AppSpacing.l),
            Row(
              children: [
                const Text(
                  'Ping WS 60 detik',
                  style: TextStyle(
                    color: AppColors.textSecondary,
                    fontSize: 12,
                  ),
                ),
                const Spacer(),
                PingBadge(d.online ? d.wsPingMs : null),
              ],
            ),
            const SizedBox(height: AppSpacing.xs),
            Sparkline(
              values: d.pingHistory.map((e) => e.toDouble()).toList(),
              maxValue: 200,
              threshold: 150,
              height: 56,
              color: PingBadge.colorFor(d.wsPingMs),
            ),
            const SizedBox(height: AppSpacing.l),
            _kv('IP', d.ip),
            _kv('Terhubung', DateFormat('HH:mm:ss').format(d.connectedAt)),
            _kv('Aplikasi', 'v${d.appVersion}'),
            _kv('RTT WebRTC', d.rtcRttMs == null ? '—' : '${d.rtcRttMs} ms'),
            _kv(
              'Packet loss',
              d.packetLoss == null
                  ? '—'
                  : '${d.packetLoss!.toStringAsFixed(1)} %',
            ),
            _kv('Resolusi', d.resolution ?? '—'),
            const SizedBox(height: AppSpacing.l),
            const Text(
              'Stream aktif',
              style: TextStyle(fontWeight: FontWeight.w600),
            ),
            const SizedBox(height: AppSpacing.s),
            if (d.activeStreams.isEmpty)
              const Text(
                'Tidak ada',
                style: TextStyle(color: AppColors.textSecondary, fontSize: 12),
              )
            else
              for (final s in d.activeStreams)
                Padding(
                  padding: const EdgeInsets.only(bottom: AppSpacing.s),
                  child: Row(
                    children: [
                      Icon(switch (s.kind) {
                        StreamKind.screen => LucideIcons.screenShare,
                        StreamKind.camera => LucideIcons.camera,
                      }, size: 14),
                      const SizedBox(width: AppSpacing.s),
                      Expanded(
                        child: Text(
                          '${s.label} ${s.resolution}',
                          style: const TextStyle(fontSize: 12),
                        ),
                      ),
                      Tooltip(
                        message: stage == null
                            ? 'Tersedia di Fase 7'
                            : 'Tampilkan di Program',
                        child: IconButton(
                          icon: const Icon(LucideIcons.monitor, size: 14),
                          onPressed: stage == null
                              ? null
                              : () => stage.showInProgram(
                                  SourceId.live(d.deviceId, s.streamId),
                                ),
                        ),
                      ),
                      Tooltip(
                        message: stage == null
                            ? 'Tersedia di Fase 7'
                            : 'Kirim ke Preview',
                        child: IconButton(
                          icon: const Icon(LucideIcons.eye, size: 14),
                          onPressed: stage == null
                              ? null
                              : () => stage.sendToPreview(
                                  SourceId.live(d.deviceId, s.streamId),
                                ),
                        ),
                      ),
                    ],
                  ),
                ),
            const SizedBox(height: AppSpacing.l),
            const Divider(),
            const SizedBox(height: AppSpacing.m),
            Wrap(
              spacing: AppSpacing.s,
              runSpacing: AppSpacing.s,
              children: [
                Button(
                  onPressed: d.online ? () => reg.kick(d.deviceId) : null,
                  child: const Text('Putus'),
                ),
                Button(
                  onPressed: () => _confirm(
                    context,
                    'Blokir ${d.name}?',
                    'Perangkat ini tidak bisa terhubung lagi sampai blokir dicabut di Pengaturan.',
                    () => reg.block(d.deviceId),
                  ),
                  child: const Text('Blokir'),
                ),
                Button(
                  onPressed: () => _renameDialog(context, d, reg),
                  child: const Text('Ganti nama'),
                ),
                d.role == Role.operator
                    ? Button(
                        onPressed: () => reg.setRole(d.deviceId, Role.source),
                        child: const Text('Cabut operator'),
                      )
                    : FilledButton(
                        onPressed: () => reg.setRole(d.deviceId, Role.operator),
                        child: const Text('Jadikan operator'),
                      ),
              ],
            ),
          ],
        ),
      ),
    );
  }

  Widget _kv(String k, String v) => Padding(
    padding: const EdgeInsets.only(bottom: AppSpacing.xs),
    child: Row(
      children: [
        SizedBox(
          width: 110,
          child: Text(
            k,
            style: const TextStyle(
              color: AppColors.textSecondary,
              fontSize: 12,
            ),
          ),
        ),
        Expanded(child: Text(v, style: const TextStyle(fontSize: 12))),
      ],
    ),
  );

  Future<void> _confirm(
    BuildContext context,
    String title,
    String body,
    VoidCallback onYes,
  ) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => ContentDialog(
        title: Text(title),
        content: Text(body),
        actions: [
          Button(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('Batal'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('Ya'),
          ),
        ],
      ),
    );
    if (ok == true) onYes();
  }

  Future<void> _renameDialog(
    BuildContext context,
    ConnectedDevice d,
    DeviceRegistry reg,
  ) async {
    final ctl = TextEditingController(text: d.name);
    final name = await showDialog<String>(
      context: context,
      builder: (ctx) => ContentDialog(
        title: const Text('Ganti nama perangkat'),
        content: TextBox(
          controller: ctl,
          autofocus: true,
          onSubmitted: (v) => Navigator.pop(ctx, v),
        ),
        actions: [
          Button(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('Batal'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, ctl.text),
            child: const Text('Simpan'),
          ),
        ],
      ),
    );
    if (name != null) await reg.rename(d.deviceId, name);
  }
}
