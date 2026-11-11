import 'package:fluent_ui/fluent_ui.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/config/config_store.dart';
import '../../../features/output/output_manager.dart';
import '../../../features/stage/stage_controller.dart';
import '../../theme/app_theme.dart';
import 'stage_canvas.dart';

/// Tampilan output program tanpa chrome, untuk TV/monitor (B7.4).
class OutputView extends ConsumerWidget {
  const OutputView({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final state = ref.watch(stageControllerProvider);
    final cfg = ref.watch(configValueProvider);
    final empty = state.program.filledCount == 0;

    return ColoredBox(
      color: Colors.black,
      child: Stack(
        children: [
          if (empty)
            // Program belum berisi apa pun: tampilkan petunjuk, bukan layar
            // hitam tanpa konteks sama sekali.
            const Center(child: _EmptyProgramHint())
          else
            Center(
              child: AspectRatio(
                aspectRatio: 16 / 9,
                child: StageCanvas(
                  bus: state.program,
                  viewKey: 'output',
                  isProgram: true,
                  showBorder: false,
                  showLabels: cfg.labelsOnOutput,
                ),
              ),
            ),
          // Kontrol keluar + petunjuk kembali ke dashboard.
          Positioned(
            right: AppSpacing.l,
            bottom: AppSpacing.l,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.end,
              mainAxisSize: MainAxisSize.min,
              children: [
                const Text(
                  'Esc untuk kembali ke dashboard',
                  style: TextStyle(color: Color(0xFFA0A0A0), fontSize: 11),
                ),
                const SizedBox(height: AppSpacing.xs),
                const _ExitOutputButton(),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _EmptyProgramHint extends StatelessWidget {
  const _EmptyProgramHint();

  @override
  Widget build(BuildContext context) {
    return Column(
      mainAxisAlignment: MainAxisAlignment.center,
      children: [
        Icon(LucideIcons.monitor, size: 48, color: Color(0xFF3A3A3A)),
        const SizedBox(height: AppSpacing.m),
        Text(
          'Program kosong',
          style: TextStyle(color: Color(0xFFA0A0A0), fontSize: 20),
        ),
        const SizedBox(height: AppSpacing.xs),
        Text(
          'Belum ada sumber di layar ini',
          style: TextStyle(color: Color(0xFF6E6E6E), fontSize: 13),
        ),
      ],
    );
  }
}

class _ExitOutputButton extends ConsumerStatefulWidget {
  const _ExitOutputButton();

  @override
  ConsumerState<_ExitOutputButton> createState() => _ExitOutputButtonState();
}

class _ExitOutputButtonState extends ConsumerState<_ExitOutputButton> {
  @override
  Widget build(BuildContext context) {
    final output = ref.watch(outputManagerProvider);
    // Selalu terlihat: operator harus bisa kembali ke dashboard tanpa
    // mencari tombol yang muncul hanya saat kursor lewat.
    return Button(
      onPressed: () => ref.read(outputManagerProvider.notifier).disable(),
      child: Text(
        'Keluar output${output.displayName != null ? ' (${output.displayName})' : ''}',
        style: const TextStyle(fontSize: 11),
      ),
    );
  }
}
