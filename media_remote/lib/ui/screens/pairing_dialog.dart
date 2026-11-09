import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../theme/app_theme.dart';

class PairingResult {
  const PairingResult({required this.pin, required this.name});
  final String pin;
  final String name;
}

/// Dialog pairing: masukkan PIN 4 digit server + nama perangkat yang tampil.
Future<PairingResult?> showPairingDialog(
  BuildContext context, {
  String? initialName,
  String title = 'Pairing dengan Server',
  String subtitle = 'Masukkan PIN 4 digit yang tampil di server.',
}) {
  return showDialog<PairingResult>(
    context: context,
    builder: (context) => _PairingDialog(initialName: initialName, title: title, subtitle: subtitle),
  );
}

class _PairingDialog extends StatefulWidget {
  const _PairingDialog({this.initialName, required this.title, required this.subtitle});

  final String? initialName;
  final String title;
  final String subtitle;

  @override
  State<_PairingDialog> createState() => _PairingDialogState();
}

class _PairingDialogState extends State<_PairingDialog> {
  final _pinController = TextEditingController();
  late final TextEditingController _nameController =
      TextEditingController(text: widget.initialName ?? '');
  String? _error;

  @override
  void dispose() {
    _pinController.dispose();
    _nameController.dispose();
    super.dispose();
  }

  void _submit() {
    final pin = _pinController.text.trim();
    if (pin.length != 4 || int.tryParse(pin) == null) {
      setState(() => _error = 'PIN harus 4 digit angka');
      return;
    }
    Navigator.of(context).pop(PairingResult(
      pin: pin,
      name: _nameController.text.trim(),
    ));
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      backgroundColor: AppColors.surface,
      title: Text(widget.title, style: const TextStyle(color: AppColors.text)),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            widget.subtitle,
            style: const TextStyle(color: AppColors.textSecondary, fontSize: 13),
          ),
          const SizedBox(height: AppSpacing.lg),
          TextField(
            controller: _pinController,
            autofocus: true,
            keyboardType: TextInputType.number,
            maxLength: 4,
            style: const TextStyle(
              fontSize: 28,
              letterSpacing: 12,
              color: AppColors.text,
              fontWeight: FontWeight.w600,
            ),
            textAlign: TextAlign.center,
            inputFormatters: [FilteringTextInputFormatter.digitsOnly],
            decoration: const InputDecoration(
              hintText: '••••',
              counterText: '',
              hintStyle: TextStyle(letterSpacing: 12, color: AppColors.textSecondary),
            ),
            onChanged: (_) {
              if (_error != null) setState(() => _error = null);
            },
            onSubmitted: (_) => _submit(),
          ),
          const SizedBox(height: AppSpacing.md),
          TextField(
            controller: _nameController,
            style: const TextStyle(color: AppColors.text),
            decoration: const InputDecoration(
              labelText: 'Nama perangkat (opsional)',
              hintText: 'mis. Redmi Note 13',
            ),
          ),
          if (_error != null) ...[
            const SizedBox(height: AppSpacing.md),
            Text(_error!, style: const TextStyle(color: AppColors.onAir, fontSize: 13)),
          ],
        ],
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('Batal', style: TextStyle(color: AppColors.textSecondary)),
        ),
        FilledButton(onPressed: _submit, child: const Text('Hubungkan')),
      ],
    );
  }
}
