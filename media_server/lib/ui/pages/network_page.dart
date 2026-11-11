import 'package:fluent_ui/fluent_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/config/app_config.dart';
import '../../core/config/config_store.dart';
import '../../core/protocol/protocol.dart';
import '../../features/network/network_settings.dart';
import '../../features/relay/relay_leaf.dart';
import '../../features/relay/relay_manager.dart';
import '../../features/relay/relay_topology.dart';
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

  NetworkDraft get draft =>
      _draft ??= NetworkDraft.fromConfig(ref.read(configValueProvider));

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
    setState(
      () => _status = 'Tersimpan dan dikirim ke $n perangkat (ICE restart).',
    );
  }

  @override
  Widget build(BuildContext context) {
    final d = draft;
    final errors = d.validate();
    final saved = ref.watch(configValueProvider);
    final dirty =
        NetworkDraft.fromConfig(saved).applyTo(saved).toJson().toString() !=
        d.applyTo(saved).toJson().toString();

    return ScaffoldPage.scrollable(
      header: const PageHeader(title: Text('Jaringan')),
      children: [
        if (d.needsTurnWarning)
          const Padding(
            padding: EdgeInsets.only(bottom: AppSpacing.m),
            child: InfoBar(
              title: Text('Mode ini butuh TURN server'),
              content: Text(
                'TCP only / Relay only tanpa TURN hampir pasti gagal tersambung. '
                'Tambahkan TURN (mis. coturn di LAN) atau pakai mode Auto.',
              ),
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
        const SizedBox(height: AppSpacing.m),
        Expander(
          header: const Text('Relay hub (NSVC v3)'),
          content: _RelaySection(draft: d, onChanged: _update),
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
                child: Text(
                  _status!,
                  style: const TextStyle(
                    fontSize: 12,
                    color: AppColors.textSecondary,
                  ),
                ),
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
              onPressed: () => onChanged(
                draft.copyWith(
                  iceServers: [
                    ...draft.iceServers,
                    const IceServerConfig(urls: ['stun:']),
                  ],
                ),
              ),
              child: const Text('+ STUN'),
            ),
            const SizedBox(width: AppSpacing.s),
            Button(
              onPressed: () => onChanged(
                draft.copyWith(
                  iceServers: [
                    ...draft.iceServers,
                    const IceServerConfig(
                      urls: ['turn:'],
                      username: '',
                      credential: '',
                    ),
                  ],
                ),
              ),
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
  late final _pass = TextEditingController(
    text: widget.server.credential ?? '',
  );
  String? _probe;
  bool _probing = false;

  bool get _isTurn =>
      widget.server.isTurn || _url.text.trim().startsWith('turn');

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
    widget.onChanged(
      IceServerConfig(
        urls: urls,
        username: _isTurn ? _user.text : null,
        credential: _isTurn ? _pass.text : null,
      ),
    );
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
      results.add(
        '${r.ok ? '✓' : '✗'} $u: ${r.message}${r.rttMs != null ? ' (${r.rttMs} ms)' : ''}',
      );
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
                  placeholder:
                      'stun:192.168.1.10:3478 atau turn:…?transport=tcp',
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
              child: Text(
                _probe!,
                style: const TextStyle(
                  fontSize: 11,
                  color: AppColors.textSecondary,
                ),
              ),
            ),
        ],
      ),
    );
  }
}

/// Peran relay PC ini (Stage 3: hub dipilih manual, tree dihitung hub;
/// Stage 4: backup hub untuk failover).
class _RelaySection extends ConsumerWidget {
  const _RelaySection({required this.draft, required this.onChanged});

  final NetworkDraft draft;
  final ValueChanged<NetworkDraft> onChanged;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final hub = ref.watch(relayManagerProvider);
    final leaf = ref.watch(relayLeafProvider);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        ToggleSwitch(
          checked: draft.relayHubEnabled,
          onChanged: (v) => onChanged(draft.copyWith(relayHubEnabled: v)),
          content: const Text('Jadikan PC ini hub relay'),
        ),
        if (draft.relayHubEnabled) ...[
          const SizedBox(height: AppSpacing.s),
          _BackupHubField(
            value: draft.relayBackupHubId,
            onChanged: (v) => onChanged(draft.copyWith(relayBackupHubId: v)),
          ),
          const Text(
            'PC cadangan yang dipromosikan HP bila hub ini berhenti mengirim '
            'heartbeat (3×500 ms). Kosong = HP kembali ke mesh. Backup juga '
            'harus PC kedua yang menyala dan terhubung ke HP.',
            style: TextStyle(fontSize: 11, color: AppColors.textSecondary),
          ),
        ],
        const SizedBox(height: AppSpacing.s),
        Text(
          'Fan-out maksimum per node: ${draft.maxRelayLeaves} PC',
          style: const TextStyle(fontSize: 12),
        ),
        Slider(
          value: draft.maxRelayLeaves
              .clamp(
                NetworkDraft.minRelayLeaves,
                NetworkDraft.maxRelayLeavesLimit,
              )
              .toDouble(),
          min: NetworkDraft.minRelayLeaves.toDouble(),
          max: NetworkDraft.maxRelayLeavesLimit.toDouble(),
          divisions:
              NetworkDraft.maxRelayLeavesLimit - NetworkDraft.minRelayLeaves,
          label: '${draft.maxRelayLeaves} anak',
          onChanged: draft.relayHubEnabled
              ? (v) => onChanged(draft.copyWith(maxRelayLeaves: v.round()))
              : null,
        ),
        const Text(
          'Hub menerima 1 stream dari HP lalu menyusun tree ke PC lain, jadi HP '
          'hanya perlu 1 encoder. PC non-hub meneruskan ke anaknya sesuai '
          'penugasan hub; PC tidak pernah menghubungi PC lain langsung. '
          'Simpan dulu untuk menerapkan peran baru. Default mati: mesh biasa.',
          style: TextStyle(fontSize: 11, color: AppColors.textSecondary),
        ),
        const SizedBox(height: AppSpacing.s),
        ..._status(ref, hub, leaf),
      ],
    );
  }

  List<Widget> _status(WidgetRef ref, RelayManager hub, RelayLeaf leaf) {
    // Bandingkan toggle dengan peran **config**, bukan `isHub`: hub hasil
    // promosi failover (Stage 4) tidak boleh dilaporkan sebagai "perlu Simpan".
    if (draft.relayHubEnabled != hub.isConfigHub) {
      return const [
        Text(
          'Peran berubah setelah Simpan.',
          style: TextStyle(fontSize: 11, color: AppColors.textSecondary),
        ),
      ];
    }
    if (hub.isSuppressedHub) {
      return const [
        Text(
          'Berhenti menjadi hub: PC lain menang konflik topologi. '
          'Ubah toggle lalu Simpan untuk mencoba lagi.',
          style: TextStyle(fontSize: 11, color: AppColors.textSecondary),
        ),
      ];
    }
    if (hub.isHub) {
      final tree = hub.topology;
      final children = hub.childIds;
      return [
        Text(
          tree == null
              ? 'Hub aktif${hub.isPromotedHub ? ' (hasil failover)' : ''} — '
                    'menunggu laporan HP.'
              : 'Hub aktif${hub.isPromotedHub ? ' (hasil failover)' : ''} — '
                    '${tree.pcCount} PC, kedalaman ${tree.depth}, '
                    '${hub.linkCount} link, '
                    '${hub.pendingCandidates.length} kandidat menunggu.',
          style: const TextStyle(fontSize: 12),
        ),
        if (children.isNotEmpty)
          Text(
            'Anak langsung: ${children.join(', ')}',
            style: const TextStyle(
              fontSize: 11,
              color: AppColors.textSecondary,
            ),
          ),
        if (hub.backupHubId != null)
          Text(
            'Backup hub: ${hub.backupHubId}',
            style: const TextStyle(
              fontSize: 11,
              color: AppColors.textSecondary,
            ),
          ),
        if (hub.source == null)
          const Text(
            'Belum ada sumber: minta HP mulai share.',
            style: TextStyle(fontSize: 11, color: AppColors.textSecondary),
          ),
      ];
    }
    final assignment = ref.watch(relayTopologyProvider);
    if (assignment.hasAssignment) {
      final self = assignment.self!;
      final role = self.isSubRelay ? 'Sub-relay' : 'Leaf';
      return [
        Text(
          '$role tier ${self.tier} — induk ${self.parentId}, '
          '${self.childIds.length} anak, ${leaf.linkCount} stream masuk.',
          style: const TextStyle(fontSize: 12),
        ),
        if (self.childIds.isNotEmpty)
          Text(
            'Anak: ${self.childIds.join(', ')}',
            style: const TextStyle(
              fontSize: 11,
              color: AppColors.textSecondary,
            ),
          ),
      ];
    }
    if (leaf.linkCount > 0) {
      return [
        Text(
          'Leaf dari hub ${leaf.hubIds.join(', ')} — '
          '${leaf.linkCount} stream relay masuk.',
          style: const TextStyle(fontSize: 12),
        ),
      ];
    }
    return const [
      Text(
        'Relay tidak aktif — HP mengirim ke semua PC (mesh).',
        style: TextStyle(fontSize: 11, color: AppColors.textSecondary),
      ),
    ];
  }
}

/// Input `host:port` backup hub (Stage 4).
///
/// Controller dimiliki widget ini supaya kursor tidak melompat saat halaman
/// induk rebuild setiap kali draft berubah.
class _BackupHubField extends StatefulWidget {
  const _BackupHubField({required this.value, required this.onChanged});

  final String value;
  final ValueChanged<String> onChanged;

  @override
  State<_BackupHubField> createState() => _BackupHubFieldState();
}

class _BackupHubFieldState extends State<_BackupHubField> {
  late final _ctl = TextEditingController(text: widget.value);

  @override
  void didUpdateWidget(covariant _BackupHubField oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.value != _ctl.text) _ctl.text = widget.value;
  }

  @override
  void dispose() {
    _ctl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => InfoLabel(
    label: 'Backup hub (failover)',
    child: TextBox(
      controller: _ctl,
      placeholder: '192.168.1.20:45678',
      onChanged: widget.onChanged,
    ),
  );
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
        Text(
          'Budget bitrate total: $mbps Mbps',
          style: const TextStyle(fontSize: 12),
        ),
        Slider(
          value: mbps.toDouble().clamp(5, 100),
          min: 5,
          max: 100,
          divisions: 95,
          label: '$mbps Mbps',
          onChanged: (v) =>
              onChanged(draft.copyWith(budgetKbps: v.round() * 1000)),
        ),
        const SizedBox(height: AppSpacing.s),
        Text(
          'Maks stream sekaligus: ${draft.maxStreams}',
          style: const TextStyle(fontSize: 12),
        ),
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

  static String _describe(QualityProfileSpec s) =>
      '${s.height}p ${s.fps} fps ${s.kbps} kbps';
}
