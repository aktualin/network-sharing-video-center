import 'package:fluent_ui/fluent_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/config/app_config.dart';
import '../../core/config/config_store.dart';
import '../../core/protocol/protocol.dart';
import '../../features/network/network_settings.dart';
import '../theme/app_theme.dart';

/// Halaman Jaringan (B10.1): mode transport, ICE server, kualitas.
///
/// Perubahan disimpan dulu sebagai draf; [Simpan] menulis ke config,
/// [Terapkan ke perangkat aktif] mengirim `config_update` + ICE restart.
class NetworkPage extends ConsumerStatefulWidget {
  const NetworkPage({super.key});

  @override
  ConsumerState<NetworkPage> createState() => _NetworkPageState();
}

class _NetworkPageState extends ConsumerState<NetworkPage> {
  NetworkDraft? _draft;
  bool _saving = false;
  String? _status;

  NetworkDraft get draft => _draft ??= NetworkDraft.fromConfig(ref.read(configValueProvider));

  void _update(NetworkDraft next) => setState(() {
        _draft = next;
        _status = null;
      });

  Future<void> _save() async {
    setState(() => _saving = true);
    try {
      await ref.read(networkSettingsServiceProvider).save(draft);
      setState(() => _status = 'Tersimpan.');
    } on ArgumentError catch (e) {
      setState(() => _status = 'Belum disimpan: ${e.message}');
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  Future<void> _saveAndApply() async {
    await _save();
    if (draft.validate().isNotEmpty) return;
    final n = ref.read(networkSettingsServiceProvider).applyToDevices();
    setState(() => _status = 'Tersimpan dan dikirim ke $n perangkat (ICE restart).');
  }

  @override
  Widget build(BuildContext context) {
    final d = draft;
    final errors = d.validate();
    final saved = ref.watch(configValueProvider);
    final dirty = NetworkDraft.fromConfig(saved).applyTo(saved).toJson().toString() !=
        d.applyTo(saved).toJson().toString();

    return ScaffoldPage.scrollable(
      header: const PageHeader(title: Text('Jaringan')),
      children: [
        if (d.needsTurnWarning)
          const Padding(
            padding: EdgeInsets.only(bottom: AppSpacing.m),
            child: InfoBar(
              title: Text('Mode ini butuh TURN server'),
              content: Text('TCP only / Relay only tanpa TURN hampir pasti gagal tersambung. '
                  'Tambahkan TURN (mis. coturn di LAN) atau pakai mode Auto.'),
              severity: InfoBarSeverity.warning,
              isLong: true,
            ),
          ),
        if (errors.isNotEmpty)
          Padding(
            padding: const EdgeInsets.only(bottom: AppSpacing.m),
            child: InfoBar(
              title: const Text('Periksa isian'),
              content: Text(errors.join('\n')),
              severity: InfoBarSeverity.error,
              isLong: true,
            ),
          ),
        Expander(
          header: const Text('Transport'),
          initiallyExpanded: true,
          content: _TransportSection(draft: d, onChanged: _update),
        ),
        const SizedBox(height: AppSpacing.m),
        Expander(
          header: Text('ICE server (${d.iceServers.length})'),
          initiallyExpanded: true,
          content: _IceServerSection(draft: d, onChanged: _update),
        ),
        const SizedBox(height: AppSpacing.m),
        Expander(
          header: const Text('Kualitas'),
          initiallyExpanded: true,
          content: _QualitySection(draft: d, onChanged: _update),
        ),
        const SizedBox(height: AppSpacing.l),
        Row(
          children: [
            FilledButton(
              onPressed: _saving || errors.isNotEmpty || !dirty ? null : _save,
              child: const Text('Simpan'),
            ),
            const SizedBox(width: AppSpacing.s),
            Button(
              onPressed: _saving || errors.isNotEmpty ? null : _saveAndApply,
              child: const Text('Terapkan ke perangkat aktif'),
            ),
            const SizedBox(width: AppSpacing.s),
            if (dirty)
              Button(
                onPressed: () => _update(NetworkDraft.fromConfig(saved)),
                child: const Text('Batalkan perubahan'),
              ),
            const SizedBox(width: AppSpacing.m),
            if (_status != null)
              Expanded(
                child: Text(_status!,
                    style: const TextStyle(fontSize: 12, color: AppColors.textSecondary)),
              ),
          ],
        ),
      ],
    );
  }
}

class _TransportSection extends StatelessWidget {
  const _TransportSection({required this.draft, required this.onChanged});

  final NetworkDraft draft;
  final ValueChanged<NetworkDraft> onChanged;

  static const _labels = {
    TransportMode.auto: 'Auto (UDP dulu, TCP cadangan)',
    TransportMode.udpOnly: 'UDP only',
    TransportMode.tcpOnly: 'TCP only',
    TransportMode.relayOnly: 'Relay only (TURN)',
  };

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        InfoLabel(
          label: 'Mode transport',
          child: ComboBox<TransportMode>(
            value: draft.transportMode,
            items: [
              for (final e in _labels.entries)
                ComboBoxItem(value: e.key, child: Text(e.value)),
            ],
            onChanged: (m) {
              if (m != null) onChanged(draft.copyWith(transportMode: m));
            },
          ),
        ),
        const SizedBox(height: AppSpacing.s),
        const Text(
          'Di satu LAN, Auto tanpa ICE server sudah cukup (tanpa internet). '
          'Transport aktif tiap HP terlihat di halaman Perangkat.',
          style: TextStyle(fontSize: 12, color: AppColors.textSecondary),
        ),
      ],
    );
  }
}

class _IceServerSection extends ConsumerWidget {
  const _IceServerSection({required this.draft, required this.onChanged});

  final NetworkDraft draft;
  final ValueChanged<NetworkDraft> onChanged;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (draft.iceServers.isEmpty)
          const Text(
            'Belum ada ICE server — mode LAN murni (host candidate saja).',
            style: TextStyle(fontSize: 12, color: AppColors.textSecondary),
          ),
        for (final (i, s) in draft.iceServers.indexed)
          _IceServerRow(
            key: ValueKey('ice-$i-${s.urls.join(',')}'),
            server: s,
            onChanged: (next) {
              final list = [...draft.iceServers]..[i] = next;
              onChanged(draft.copyWith(iceServers: list));
            },
            onRemove: () {
              final list = [...draft.iceServers]..removeAt(i);
              onChanged(draft.copyWith(iceServers: list));
            },
          ),
        const SizedBox(height: AppSpacing.s),
        Row(
          children: [
            Button(
              onPressed: () => onChanged(draft.copyWith(iceServers: [
                ...draft.iceServers,
                const IceServerConfig(urls: ['stun:']),
              ])),
              child: const Text('+ STUN'),
            ),
            const SizedBox(width: AppSpacing.s),
            Button(
              onPressed: () => onChanged(draft.copyWith(iceServers: [
                ...draft.iceServers,
                const IceServerConfig(urls: ['turn:'], username: '', credential: ''),
              ])),
              child: const Text('+ TURN'),
            ),
          ],
        ),
      ],
    );
  }
}

class _IceServerRow extends ConsumerStatefulWidget {
  const _IceServerRow({
    super.key,
    required this.server,
    required this.onChanged,
    required this.onRemove,
  });

  final IceServerConfig server;
  final ValueChanged<IceServerConfig> onChanged;
  final VoidCallback onRemove;

  @override
  ConsumerState<_IceServerRow> createState() => _IceServerRowState();
}

class _IceServerRowState extends ConsumerState<_IceServerRow> {
  late final _url = TextEditingController(text: widget.server.urls.join(', '));
  late final _user = TextEditingController(text: widget.server.username ?? '');
  late final _pass = TextEditingController(text: widget.server.credential ?? '');
  String? _probe;
  bool _probing = false;

  bool get _isTurn => widget.server.isTurn || _url.text.trim().startsWith('turn');

  @override
  void dispose() {
    _url.dispose();
    _user.dispose();
    _pass.dispose();
    super.dispose();
  }

  void _emit() {
    final urls = _url.text
        .split(',')
        .map((e) => e.trim())
        .where((e) => e.isNotEmpty)
        .toList();
    widget.onChanged(IceServerConfig(
      urls: urls,
      username: _isTurn ? _user.text : null,
      credential: _isTurn ? _pass.text : null,
    ));
  }

  Future<void> _test() async {
    setState(() {
      _probing = true;
      _probe = null;
    });
    final probe = ref.read(iceServerProbeProvider);
    final results = <String>[];
    for (final u in widget.server.urls) {
      final r = await probe.probe(u);
      results.add('${r.ok ? '✓' : '✗'} $u: ${r.message}${r.rttMs != null ? ' (${r.rttMs} ms)' : ''}');
    }
    if (!mounted) return;
    setState(() {
      _probing = false;
      _probe = results.join('\n');
    });
  }

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(bottom: AppSpacing.s),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Expanded(
                flex: 3,
                child: TextBox(
                  controller: _url,
                  placeholder: 'stun:192.168.1.10:3478 atau turn:…?transport=tcp',
                  onChanged: (_) => _emit(),
                ),
              ),
              if (_isTurn) ...[
                const SizedBox(width: AppSpacing.s),
                Expanded(
                  child: TextBox(
                    controller: _user,
                    placeholder: 'username',
                    onChanged: (_) => _emit(),
                  ),
                ),
                const SizedBox(width: AppSpacing.s),
                Expanded(
                  child: PasswordBox(
                    controller: _pass,
                    placeholder: 'password',
                    onChanged: (_) => _emit(),
                  ),
                ),
              ],
              const SizedBox(width: AppSpacing.s),
              Button(
                onPressed: _probing ? null : _test,
                child: Text(_probing ? 'Menguji…' : 'Tes'),
              ),
              const SizedBox(width: AppSpacing.xs),
              Tooltip(
                message: 'Hapus',
                child: IconButton(
                  icon: const Icon(FluentIcons.delete),
                  onPressed: widget.onRemove,
                ),
              ),
            ],
          ),
          if (_probe != null)
            Padding(
              padding: const EdgeInsets.only(top: AppSpacing.xs),
              child: Text(_probe!,
                  style: const TextStyle(fontSize: 11, color: AppColors.textSecondary)),
            ),
        ],
      ),
    );
  }
}

class _QualitySection extends StatelessWidget {
  const _QualitySection({required this.draft, required this.onChanged});

  final NetworkDraft draft;
  final ValueChanged<NetworkDraft> onChanged;

  @override
  Widget build(BuildContext context) {
    final mbps = (draft.budgetKbps / 1000).round();
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        InfoLabel(
          label: 'Profil default HP',
          child: ComboBox<QualityProfile>(
            value: draft.defaultProfile,
            items: [
              for (final p in QualityProfile.values)
                ComboBoxItem(
                  value: p,
                  child: Text('${p.name} — ${_describe(defaultProfiles[p]!)}'),
                ),
            ],
            onChanged: (p) {
              if (p != null) onChanged(draft.copyWith(defaultProfile: p));
            },
          ),
        ),
        const SizedBox(height: AppSpacing.m),
        Text('Budget bitrate total: $mbps Mbps', style: const TextStyle(fontSize: 12)),
        Slider(
          value: mbps.toDouble().clamp(5, 100),
          min: 5,
          max: 100,
          divisions: 95,
          label: '$mbps Mbps',
          onChanged: (v) => onChanged(draft.copyWith(budgetKbps: v.round() * 1000)),
        ),
        const SizedBox(height: AppSpacing.s),
        Text('Maks stream sekaligus: ${draft.maxStreams}', style: const TextStyle(fontSize: 12)),
        Slider(
          value: draft.maxStreams.toDouble().clamp(1, 16),
          min: 1,
          max: 16,
          divisions: 15,
          label: '${draft.maxStreams}',
          onChanged: (v) => onChanged(draft.copyWith(maxStreams: v.round())),
        ),
        const Text(
          'Batas aman jumlah stream ditentukan uji performa B11.3.',
          style: TextStyle(fontSize: 11, color: AppColors.textSecondary),
        ),
      ],
    );
  }

  static String _describe(QualityProfileSpec s) => '${s.height}p ${s.fps} fps ${s.kbps} kbps';
}
