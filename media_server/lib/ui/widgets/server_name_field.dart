import 'package:fluent_ui/fluent_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:nsvc_shared/nsvc_shared.dart' show maxServerNameLength;

import '../../core/config/config_store.dart';
import '../../core/network/signaling_hub.dart';
import '../theme/app_theme.dart';

/// Field nama alias server di Settings.
///
/// Menyimpan lewat [SignalingHub.renameServer] supaya nama baru langsung
/// tampil di semua HP. Bila nama diganti dari HP, isi field ikut berubah
/// selama user tidak sedang mengetik.
class ServerNameField extends ConsumerStatefulWidget {
  const ServerNameField({super.key});

  static const fieldKey = Key('settings-server-name');
  static const saveKey = Key('settings-server-name-save');

  @override
  ConsumerState<ServerNameField> createState() => _ServerNameFieldState();
}

class _ServerNameFieldState extends ConsumerState<ServerNameField> {
  final _controller = TextEditingController();
  final _focus = FocusNode();
  String? _status;

  @override
  void initState() {
    super.initState();
    _controller.text = ref.read(signalingHubProvider).serverName;
  }

  @override
  void dispose() {
    _controller.dispose();
    _focus.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    final saved = await ref
        .read(signalingHubProvider)
        .renameServer(_controller.text);
    if (!mounted) return;
    setState(() {
      if (saved == null) {
        _status = 'Nama tidak boleh kosong.';
      } else {
        _controller.text = saved;
        _status = 'Tersimpan — tampil di semua HP sebagai "$saved".';
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    ref.listen(configValueProvider.select(effectiveServerName), (_, next) {
      if (!_focus.hasFocus && _controller.text != next) {
        _controller.text = next;
      }
    });

    return InfoLabel(
      label: 'Nama server (alias, tampil di semua HP)',
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(
                child: TextBox(
                  key: ServerNameField.fieldKey,
                  controller: _controller,
                  focusNode: _focus,
                  maxLength: maxServerNameLength,
                  placeholder: defaultServerName(),
                  onSubmitted: (_) => _save(),
                ),
              ),
              const SizedBox(width: AppSpacing.s),
              Button(
                key: ServerNameField.saveKey,
                onPressed: _save,
                child: const Text('Simpan'),
              ),
            ],
          ),
          const SizedBox(height: AppSpacing.xs),
          Text(
            _status ??
                'Default: username PC. Nama yang diganti dari HP juga '
                    'berubah di sini dan di semua HP lain.',
            style: const TextStyle(
              color: AppColors.textSecondary,
              fontSize: 11,
            ),
          ),
        ],
      ),
    );
  }
}
