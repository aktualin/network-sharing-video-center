import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:nsvc_shared/nsvc_shared.dart';

import '../../features/signaling/connection_manager.dart';
import '../../features/signaling/connection_state.dart';
import '../theme/app_theme.dart';

/// Ganti nama alias server [serverId] (`host:port`) dari HP.
///
/// Nama disimpan di PC lalu diumumkan ke semua HP, jadi PC harus terhubung.
/// Hasil ditampilkan lewat SnackBar.
Future<void> renameServerWithDialog(
  BuildContext context,
  WidgetRef ref, {
  required String serverId,
  required String host,
  required int port,
  String? currentName,
}) async {
  final messenger = ScaffoldMessenger.of(context);
  void snack(String text) =>
      messenger.showSnackBar(SnackBar(content: Text(text)));

  final phase = ref
      .read(connectionManagerProvider)
      .connections[serverId]
      ?.phase;
  if (phase != ConnectionPhase.connected) {
    snack(
      'Hubungkan ke ${currentName ?? host} dulu — nama server disimpan di '
      'PC supaya sama di semua HP.',
    );
    return;
  }

  final name = await showDialog<String>(
    context: context,
    builder: (_) =>
        RenameServerDialog(currentName: currentName, host: host, port: port),
  );
  if (name == null) return;

  final result = await ref
      .read(connectionManagerProvider.notifier)
      .renameServer(serverId, name);
  snack(switch (result) {
    RenameServerResult.renamed =>
      'Nama server diganti menjadi "${sanitizeServerName(name)}" di PC dan '
          'semua HP.',
    RenameServerResult.invalidName => 'Nama server tidak boleh kosong.',
    RenameServerResult.notConnected =>
      'Koneksi ke PC terputus — nama belum diganti.',
    RenameServerResult.timeout =>
      'PC tidak merespons — nama belum dikonfirmasi.',
  });
}

/// Dialog input nama alias server. Mengembalikan nama yang diketik (`null`
/// bila dibatalkan).
class RenameServerDialog extends StatefulWidget {
  const RenameServerDialog({
    super.key,
    required this.host,
    required this.port,
    this.currentName,
  });

  static const fieldKey = Key('rename-server-field');
  static const saveKey = Key('rename-server-save');

  final String host;
  final int port;
  final String? currentName;

  @override
  State<RenameServerDialog> createState() => _RenameServerDialogState();
}

class _RenameServerDialogState extends State<RenameServerDialog> {
  late final _controller = TextEditingController(text: widget.currentName);
  String? _error;

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  void _submit() {
    if (sanitizeServerName(_controller.text) == null) {
      setState(() => _error = 'Nama tidak boleh kosong');
      return;
    }
    Navigator.of(context).pop(_controller.text);
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: const Text('Ganti nama server'),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            '${widget.host}:${widget.port}',
            style: const TextStyle(
              color: AppColors.textSecondary,
              fontSize: 12,
            ),
          ),
          const SizedBox(height: AppSpacing.sm),
          TextField(
            key: RenameServerDialog.fieldKey,
            controller: _controller,
            autofocus: true,
            maxLength: maxServerNameLength,
            textInputAction: TextInputAction.done,
            decoration: InputDecoration(
              labelText: 'Nama',
              hintText: 'mis. PC-01',
              errorText: _error,
            ),
            onSubmitted: (_) => _submit(),
          ),
          const Text(
            'Nama ini juga berubah di PC dan di semua HP lain.',
            style: TextStyle(color: AppColors.textSecondary, fontSize: 12),
          ),
        ],
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('Batal'),
        ),
        TextButton(
          key: RenameServerDialog.saveKey,
          onPressed: _submit,
          child: const Text('Simpan'),
        ),
      ],
    );
  }
}
