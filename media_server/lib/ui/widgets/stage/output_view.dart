import 'package:fluent_ui/fluent_ui.dart';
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

    return ColoredBox(
      color: Colors.black,
      child: Stack(
        children: [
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
          // Kontrol keluar disembunyikan sampai kursor bergerak.
          Positioned(
            right: AppSpacing.l,
            bottom: AppSpacing.l,
            child: _ExitOutputButton(),
          ),
        ],
      ),
    );
  }
}

class _ExitOutputButton extends ConsumerStatefulWidget {
  @override
  ConsumerState<_ExitOutputButton> createState() => _ExitOutputButtonState();
}

class _ExitOutputButtonState extends ConsumerState<_ExitOutputButton> {
  bool _visible = false;

  @override
  Widget build(BuildContext context) {
    final output = ref.watch(outputManagerProvider);
    return MouseRegion(
      onEnter: (_) => setState(() => _visible = true),
      onExit: (_) => setState(() => _visible = false),
      child: AnimatedOpacity(
        opacity: _visible ? 1 : 0,
        duration: const Duration(milliseconds: 200),
        child: Button(
          onPressed: () => ref.read(outputManagerProvider.notifier).disable(),
          child: Text(
            'Keluar output${output.displayName != null ? ' (${output.displayName})' : ''}',
            style: const TextStyle(fontSize: 11),
          ),
        ),
      ),
    );
  }
}
