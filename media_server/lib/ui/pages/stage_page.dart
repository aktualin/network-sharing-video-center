import 'package:fluent_ui/fluent_ui.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/protocol/protocol.dart';
import '../../features/content/content_registry.dart';
import '../../features/output/output_manager.dart';
import '../../features/stage/layout.dart';
import '../../features/stage/scene.dart';
import '../../features/stage/stage_commands.dart';
import '../../features/stage/stage_actions.dart';
import '../../features/stage/stage_controller.dart';
import '../../features/stage/stage_state.dart';
import '../../features/webrtc/live_view.dart';
import '../../features/webrtc/media_source.dart';
import '../theme/app_theme.dart';
import '../theme/responsive.dart';
import '../widgets/widgets.dart';
import '../widgets/stage/audio_mixer_panel.dart';
import '../widgets/stage/stage_canvas.dart';

/// Halaman Stage (B7.3).
///
/// Kiri: daftar sumber yang bisa diseret ke slot Preview.
/// Tengah: kanvas Preview dan Program dengan tombol TAKE.
/// Bawah: pemilih layout dan kontrol slot terpilih.
class StagePage extends ConsumerStatefulWidget {
  const StagePage({super.key});

  @override
  ConsumerState<StagePage> createState() => _StagePageState();
}

class _StagePageState extends ConsumerState<StagePage> {
  /// Slot yang sedang dipilih di bus tertentu.
  int? _previewSlot;
  int? _programSlot;

  @override
  Widget build(BuildContext context) {
    final state = ref.watch(stageControllerProvider);
    final controller = ref.read(stageControllerProvider.notifier);
    final canTake = !_sameBus(state.preview, state.program);

    return Focus(
      autofocus: true,
      onKeyEvent: (node, event) {
        if (event is! KeyDownEvent) return KeyEventResult.ignored;
        final keyboard = HardwareKeyboard.instance;
        final key = event.logicalKey;
        // Shortcut halaman Stage (docs/09, FR-82).
        if (key == LogicalKeyboardKey.space) {
          ref.read(stageControllerProvider.notifier).take();
          _ensureOutput();
          return KeyEventResult.handled;
        }
        if (key == LogicalKeyboardKey.f11) {
          ref.read(outputManagerProvider.notifier).toggle();
          return KeyEventResult.handled;
        }
        if (key == LogicalKeyboardKey.keyS &&
            (keyboard.isControlPressed || keyboard.isMetaPressed)) {
          _saveSceneFromPreview();
          return KeyEventResult.handled;
        }
        // 1–9 → scene ke Preview, Shift+1–9 → langsung ke Program. Pakai
        // tombol fisik karena Shift mengubah karakter (mis. Shift+1 = "!").
        final digit = _digitOf(event.physicalKey);
        if (digit == null) return KeyEventResult.ignored;
        final scene = ref.read(sceneRegistryProvider.notifier).byHotkey(digit);
        if (scene == null) return KeyEventResult.ignored;
        _recallScene(
          scene,
          target: keyboard.isShiftPressed
              ? StageBusId.program
              : StageBusId.preview,
        );
        return KeyEventResult.handled;
      },
      child: ScaffoldPage(
        header: PageHeader(
          title: const Text('Stage'),
          commandBar: const _OutputToggle(),
        ),
        padding: const EdgeInsets.all(AppSpacing.l),
        content: LayoutBuilder(
          builder: (context, c) {
            // Lebar area konten menentukan tata letak: di bawah ambang
            // Stage disusun vertikal (bus di atas, sumber + mixer di bawah).
            final stack = c.maxWidth < Responsive.stageStackMax;

            final busRow = Row(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Expanded(
                  child: _BusPanel(
                    title: 'Preview',
                    bus: state.preview,
                    viewKey: 'preview',
                    selectedSlot: _previewSlot,
                    onSelect: (i) => setState(() => _previewSlot = i),
                    onDrop: (index, sourceId) {
                      controller.assignSlot(
                        StageBusId.preview,
                        index,
                        sourceId,
                      );
                      setState(() => _previewSlot = index);
                    },
                    layoutChanged: (layoutId) =>
                        controller.setLayout(StageBusId.preview, layoutId),
                  ),
                ),
                const SizedBox(width: AppSpacing.m),
                _TakeColumn(
                  canTake: canTake,
                  transition: state.transition,
                  onTake: () {
                    controller.take();
                    _ensureOutput();
                  },
                  onTransition: controller.setTransition,
                ),
                const SizedBox(width: AppSpacing.m),
                Expanded(
                  child: _BusPanel(
                    title: 'Program',
                    bus: state.program,
                    viewKey: 'program',
                    isProgram: true,
                    transition: state.transition,
                    selectedSlot: _programSlot,
                    onSelect: (i) => setState(() => _programSlot = i),
                    layoutChanged: (layoutId) =>
                        controller.setLayout(StageBusId.program, layoutId),
                  ),
                ),
              ],
            );

            final mainColumn = Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Expanded(child: busRow),
                const SizedBox(height: AppSpacing.m),
                const _ShowRequestBar(),
                const SizedBox(height: AppSpacing.m),
                _SceneBar(
                  state: state,
                  controller: controller,
                  onRecall: _recallScene,
                ),
                const SizedBox(height: AppSpacing.m),
                _SlotInspector(
                  state: state,
                  previewSlot: _previewSlot,
                  programSlot: _programSlot,
                  controller: controller,
                ),
              ],
            );

            if (stack) {
              return Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Expanded(child: mainColumn),
                  const SizedBox(height: AppSpacing.m),
                  SizedBox(
                    height: 240,
                    child: Row(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        Expanded(child: _SourceList(controller: controller)),
                        const SizedBox(width: AppSpacing.m),
                        const SizedBox(width: 240, child: AudioMixerPanel()),
                      ],
                    ),
                  ),
                ],
              );
            }

            return Row(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                SizedBox(
                  width: 260,
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Expanded(child: _SourceList(controller: controller)),
                      const SizedBox(height: AppSpacing.m),
                      const SizedBox(height: 230, child: AudioMixerPanel()),
                    ],
                  ),
                ),
                const SizedBox(width: AppSpacing.l),
                Expanded(child: mainColumn),
              ],
            );
          },
        ),
      ),
    );
  }

  void _ensureOutput() {
    final output = ref.read(outputManagerProvider);
    final program = ref.read(stageControllerProvider).program;
    if (!output.active && program.slots.any((s) => s.sourceId != null)) {
      ref.read(outputManagerProvider.notifier).enable();
    }
  }

  void _recallScene(Scene scene, {StageBusId target = StageBusId.program}) {
    final controller = ref.read(stageControllerProvider.notifier);
    controller.recallScene(scene, target, _resolveSource);
    ref.read(stageCommandServiceProvider).broadcastSnapshot();
  }

  static const _digitKeys = [
    PhysicalKeyboardKey.digit1,
    PhysicalKeyboardKey.digit2,
    PhysicalKeyboardKey.digit3,
    PhysicalKeyboardKey.digit4,
    PhysicalKeyboardKey.digit5,
    PhysicalKeyboardKey.digit6,
    PhysicalKeyboardKey.digit7,
    PhysicalKeyboardKey.digit8,
    PhysicalKeyboardKey.digit9,
  ];
  static const _numpadKeys = [
    PhysicalKeyboardKey.numpad1,
    PhysicalKeyboardKey.numpad2,
    PhysicalKeyboardKey.numpad3,
    PhysicalKeyboardKey.numpad4,
    PhysicalKeyboardKey.numpad5,
    PhysicalKeyboardKey.numpad6,
    PhysicalKeyboardKey.numpad7,
    PhysicalKeyboardKey.numpad8,
    PhysicalKeyboardKey.numpad9,
  ];

  static int? _digitOf(PhysicalKeyboardKey key) {
    final i = _digitKeys.indexOf(key);
    if (i >= 0) return i + 1;
    final j = _numpadKeys.indexOf(key);
    return j >= 0 ? j + 1 : null;
  }

  /// Ctrl/Cmd+S: simpan isi Preview sebagai scene baru (docs/09).
  void _saveSceneFromPreview() {
    final scenes = ref.read(sceneRegistryProvider);
    final scene = sceneFromState(
      id: 's${DateTime.now().millisecondsSinceEpoch}',
      name: 'Scene ${scenes.length + 1}',
      state: ref.read(stageControllerProvider),
      bus: 'preview',
    );
    ref.read(sceneRegistryProvider.notifier).add(scene);
    ref.read(sceneStoreProvider).schedule(ref.read(sceneRegistryProvider));
    ref.read(stageCommandServiceProvider).broadcastSnapshot();
  }

  String? _resolveSource(String deviceId, StreamKind? kind) {
    final live = ref.read(liveSourcesProvider);
    for (final source in live.values) {
      if (source.deviceId != deviceId) continue;
      if (kind != null && source.kind != kind) continue;
      return source.sourceId;
    }
    return null;
  }

  bool _sameBus(StageBus a, StageBus b) {
    if (a.layoutId != b.layoutId) return false;
    if (a.slots.length != b.slots.length) return false;
    for (var i = 0; i < a.slots.length; i++) {
      if (a.slots[i].sourceId != b.slots[i].sourceId) return false;
    }
    return true;
  }
}

/// Tombol output fullscreen ke monitor lain (B7.4).
class _OutputToggle extends ConsumerWidget {
  const _OutputToggle();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final output = ref.watch(outputManagerProvider);
    final displays = output.availableDisplays;

    // Nama monitor bisa panjang ("Built-in Retina Display"). Baris ini
    // berada di command bar PageHeader yang lebarnya terbatas, jadi isinya
    // digulir horizontal — bukan meluber (RenderFlex overflow).
    return ConstrainedBox(
      constraints: const BoxConstraints(maxWidth: 320),
      child: SingleChildScrollView(
        scrollDirection: Axis.horizontal,
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            for (final d in displays)
              Padding(
                padding: const EdgeInsets.only(right: AppSpacing.xs),
                child: Tooltip(
                  message: 'Output ke ${d.name}',
                  child: Button(
                    onPressed: () => ref
                        .read(outputManagerProvider.notifier)
                        .enable(displayId: d.id),
                    child: Text(
                      d.name,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(fontSize: 11),
                    ),
                  ),
                ),
              ),
            Button(
              onPressed: () {
                final manager = ref.read(outputManagerProvider.notifier);
                if (displays.isEmpty) {
                  manager.detectDisplays();
                }
                manager.toggle();
              },
              child: Text(
                output.active ? 'Tutup output' : 'Output fullscreen',
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(fontSize: 11),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// Baris permintaan tampil yang menunggu persetujuan operator (B8.3).
class _ShowRequestBar extends ConsumerWidget {
  const _ShowRequestBar();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final requests = ref.watch(showRequestRegistryProvider);
    if (requests.isEmpty) return const SizedBox.shrink();
    final service = ref.read(stageCommandServiceProvider);

    return Container(
      padding: const EdgeInsets.all(AppSpacing.m),
      decoration: BoxDecoration(
        color: AppColors.card,
        borderRadius: BorderRadius.circular(AppRadius.card),
        border: Border.all(color: AppColors.preview),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            'Permintaan tampil (${requests.length})',
            style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w600),
          ),
          const SizedBox(height: AppSpacing.xs),
          for (final r in requests)
            Padding(
              padding: const EdgeInsets.only(bottom: AppSpacing.xs),
              child: Row(
                children: [
                  Expanded(
                    child: Text(
                      '${r.deviceId}'
                      '${_whatOf(r.sourceId, ref)}'
                      '${r.message != null ? ' — ${r.message}' : ''}',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(fontSize: 11),
                    ),
                  ),
                  Button(
                    onPressed: () => service.approve(r.id),
                    child: const Text(
                      'Setujui',
                      style: TextStyle(fontSize: 11),
                    ),
                  ),
                  const SizedBox(width: AppSpacing.xs),
                  Button(
                    onPressed: () => service.reject(r.id),
                    child: const Text('Tolak', style: TextStyle(fontSize: 11)),
                  ),
                ],
              ),
            ),
        ],
      ),
    );
  }
}

/// Keterangan sumber yang diminta: " · berkas: klip.mp4", " · YouTube: …".
String _whatOf(String? sourceId, WidgetRef ref) {
  if (sourceId == null || SourceId.isLive(sourceId)) return '';
  final title = ref.read(contentRegistryProvider)[sourceId]?.title ?? sourceId;
  return SourceId.isYoutube(sourceId)
      ? ' · YouTube: $title'
      : ' · berkas: $title';
}

/// Baris scene: recall scene yang tersimpan, hotkey 1-9, dan simpan scene baru.
class _SceneBar extends ConsumerWidget {
  const _SceneBar({
    required this.state,
    required this.controller,
    required this.onRecall,
  });

  final StageState state;
  final StageController controller;
  final void Function(Scene scene) onRecall;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final scenes = ref.watch(sceneRegistryProvider);

    return Row(
      children: [
        const Text(
          'Scene',
          style: TextStyle(fontSize: 12, fontWeight: FontWeight.w600),
        ),
        const SizedBox(width: AppSpacing.m),
        Expanded(
          child: Wrap(
            spacing: AppSpacing.xs,
            runSpacing: AppSpacing.xs,
            children: [
              for (final scene in scenes)
                Button(
                  onPressed: () => onRecall(scene),
                  style: ButtonStyle(
                    padding: WidgetStateProperty.all(
                      const EdgeInsets.symmetric(
                        horizontal: AppSpacing.s,
                        vertical: 2,
                      ),
                    ),
                  ),
                  child: Text(
                    scene.hotkey != null
                        ? '${scene.hotkey}. ${scene.name}'
                        : scene.name,
                    style: const TextStyle(fontSize: 11),
                  ),
                ),
            ],
          ),
        ),
        Button(
          onPressed: () => _saveScene(context, ref),
          child: const Text('Simpan scene', style: TextStyle(fontSize: 11)),
        ),
      ],
    );
  }

  Future<void> _saveScene(BuildContext context, WidgetRef ref) async {
    final controller = TextEditingController(
      text: 'Scene ${DateTime.now().hour}',
    );
    final hotkeyController = TextEditingController();
    final result = await showDialog<(String, int?)>(
      context: context,
      builder: (context) => ContentDialog(
        title: const Text('Simpan scene'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            TextBox(
              controller: controller,
              autofocus: true,
              placeholder: 'Nama scene',
            ),
            const SizedBox(height: AppSpacing.s),
            TextBox(
              controller: hotkeyController,
              placeholder: 'Hotkey (1-9, opsional)',
            ),
          ],
        ),
        actions: [
          Button(
            onPressed: () => Navigator.of(context).pop(),
            child: const Text('Batal'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(context).pop((
              controller.text.trim(),
              int.tryParse(hotkeyController.text.trim()),
            )),
            child: const Text('Simpan'),
          ),
        ],
      ),
    );
    if (result == null || result.$1.isEmpty) return;
    var hotkey = result.$2;
    if (hotkey != null && (hotkey < 1 || hotkey > 9)) hotkey = null;
    final scene = sceneFromState(
      id: 's${DateTime.now().millisecondsSinceEpoch}',
      name: result.$1,
      state: state,
      hotkey: hotkey,
    );
    ref.read(sceneRegistryProvider.notifier).add(scene);
    ref.read(sceneStoreProvider).schedule(ref.read(sceneRegistryProvider));
    ref.read(stageCommandServiceProvider).broadcastSnapshot();
  }
}

/// Panel satu bus (Preview atau Program).
class _BusPanel extends ConsumerWidget {
  const _BusPanel({
    required this.title,
    required this.bus,
    required this.viewKey,
    required this.selectedSlot,
    required this.onSelect,
    required this.layoutChanged,
    this.isProgram = false,
    this.transition = Transition.cut,
    this.onDrop,
  });

  final String title;
  final StageBus bus;
  final String viewKey;
  final bool isProgram;
  final Transition transition;
  final int? selectedSlot;
  final ValueChanged<int> onSelect;
  final ValueChanged<String> layoutChanged;
  final void Function(int index, String sourceId)? onDrop;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final canvas = AspectRatio(
      aspectRatio: 16 / 9,
      child: StageCanvas(
        bus: bus,
        viewKey: viewKey,
        isProgram: isProgram,
        onSlotTap: onSelect,
        onSlotDrop: onDrop,
      ),
    );

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          children: [
            Expanded(
              child: Text(
                title,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(
                  fontSize: 13,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ),
            const SizedBox(width: AppSpacing.xs),
            if (isProgram)
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
                decoration: BoxDecoration(
                  color: AppColors.onAir,
                  borderRadius: BorderRadius.circular(AppRadius.chip),
                ),
                child: const Text(
                  'ON AIR',
                  style: TextStyle(
                    fontSize: 11,
                    fontWeight: FontWeight.w700,
                    color: Colors.white,
                  ),
                ),
              ),
          ],
        ),
        const SizedBox(height: AppSpacing.xs),
        Expanded(
          child: Center(
            child: isProgram
                ? AnimatedSwitcher(
                    // Transisi cut = instan, fade = 300 ms (docs/08).
                    duration: transition == Transition.fade
                        ? const Duration(milliseconds: 300)
                        : Duration.zero,
                    switchInCurve: Curves.easeOut,
                    transitionBuilder: (child, animation) =>
                        FadeTransition(opacity: animation, child: child),
                    child: KeyedSubtree(
                      key: ValueKey('program-${_programKey(bus)}'),
                      child: canvas,
                    ),
                  )
                : canvas,
          ),
        ),
        const SizedBox(height: AppSpacing.s),
        _LayoutPicker(current: bus.layoutId, onChanged: layoutChanged),
      ],
    );
  }

  String _programKey(StageBus bus) =>
      '${bus.layoutId}|${bus.slots.map((s) => s.sourceId ?? '-').join(',')}';
}

/// Kolom tengah: tombol TAKE dan pilihan transisi.
class _TakeColumn extends StatelessWidget {
  const _TakeColumn({
    required this.canTake,
    required this.transition,
    required this.onTake,
    required this.onTransition,
  });

  final bool canTake;
  final Transition transition;
  final VoidCallback onTake;
  final ValueChanged<Transition> onTransition;

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      width: 150,
      // Kolom ini bisa terjepit di layout sempit (tinggi bus panel kecil),
      // jadi isinya boleh digulir, bukan memaksa overflow.
      child: SingleChildScrollView(
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            FilledButton(
              onPressed: canTake ? onTake : null,
              style: ButtonStyle(
                padding: WidgetStateProperty.all(
                  const EdgeInsets.symmetric(vertical: AppSpacing.xl),
                ),
                backgroundColor: WidgetStateProperty.all(AppColors.onAir),
                foregroundColor: WidgetStateProperty.all(Colors.white),
              ),
              child: const Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(LucideIcons.play, size: 22),
                  SizedBox(height: 4),
                  Text(
                    'TAKE',
                    style: TextStyle(fontSize: 18, fontWeight: FontWeight.w800),
                  ),
                ],
              ),
            ),
            const SizedBox(height: AppSpacing.m),
            Row(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                ToggleButton(
                  checked: transition == Transition.cut,
                  onChanged: (_) => onTransition(Transition.cut),
                  child: const Text('Cut', style: TextStyle(fontSize: 11)),
                ),
                const SizedBox(width: AppSpacing.xs),
                ToggleButton(
                  checked: transition == Transition.fade,
                  onChanged: (_) => onTransition(Transition.fade),
                  child: const Text('Fade', style: TextStyle(fontSize: 11)),
                ),
              ],
            ),
            const SizedBox(height: AppSpacing.m),
            const Text(
              'Preview dipindahkan ke Program saat TAKE.',
              textAlign: TextAlign.center,
              style: TextStyle(fontSize: 11, color: AppColors.textSecondary),
            ),
          ],
        ),
      ),
    );
  }
}

/// Pemilih layout di bawah kanvas.
class _LayoutPicker extends StatelessWidget {
  const _LayoutPicker({required this.current, required this.onChanged});

  final String current;
  final ValueChanged<String> onChanged;

  @override
  Widget build(BuildContext context) {
    final accent = FluentTheme.of(context).accentColor;
    return Wrap(
      spacing: AppSpacing.xs,
      runSpacing: AppSpacing.xs,
      children: [
        for (final layout in builtInLayouts.values)
          Button(
            onPressed: () => onChanged(layout.id),
            style: ButtonStyle(
              padding: WidgetStateProperty.all(
                const EdgeInsets.symmetric(
                  horizontal: AppSpacing.s,
                  vertical: 2,
                ),
              ),
              backgroundColor: WidgetStateProperty.all(
                layout.id == current ? accent : AppColors.card,
              ),
            ),
            child: Text(layout.name, style: const TextStyle(fontSize: 11)),
          ),
      ],
    );
  }
}

/// Panel kiri: daftar sumber yang bisa diseret ke slot.
class _SourceList extends ConsumerWidget {
  const _SourceList({required this.controller});

  final StageController controller;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final items = ref.watch(stageSourceItemsProvider);

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const Text(
          'Sumber',
          style: TextStyle(fontSize: 13, fontWeight: FontWeight.w600),
        ),
        const SizedBox(height: AppSpacing.s),
        Expanded(
          child: items.isEmpty
              ? const EmptyState(
                  icon: LucideIcons.video,
                  title: 'Tidak ada sumber',
                  message: 'Bagikan layar atau kamera dari HP.',
                )
              : ListView.builder(
                  itemCount: items.length,
                  itemBuilder: (context, index) {
                    final item = items[index];
                    return _SourceTile(item: item, controller: controller);
                  },
                ),
        ),
      ],
    );
  }
}

class _SourceTile extends ConsumerWidget {
  const _SourceTile({required this.item, required this.controller});

  final StageSourceItem item;
  final StageController controller;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final tile = Container(
      margin: const EdgeInsets.only(bottom: AppSpacing.s),
      decoration: BoxDecoration(
        color: AppColors.card,
        borderRadius: BorderRadius.circular(AppRadius.card),
        border: Border.all(color: AppColors.border),
      ),
      clipBehavior: Clip.antiAlias,
      child: Row(
        children: [
          SizedBox(
            width: 78,
            height: 48,
            child: item.isLive
                ? PooledLiveView(
                    sourceId: item.sourceId,
                    viewKey: 'srclist:${item.sourceId}',
                  )
                : Container(
                    color: AppColors.bg,
                    alignment: Alignment.center,
                    child: Icon(
                      item.type == ContentType.youtube
                          ? LucideIcons.play
                          : LucideIcons.fileText,
                      size: 18,
                      color: AppColors.textSecondary,
                    ),
                  ),
          ),
          Expanded(
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: AppSpacing.s),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  Text(
                    item.title,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(fontSize: 12, color: AppColors.text),
                  ),
                  Text(
                    item.subtitle,
                    style: const TextStyle(
                      fontSize: 10,
                      color: AppColors.textSecondary,
                    ),
                  ),
                ],
              ),
            ),
          ),
          Tooltip(
            message: 'Kirim ke Preview',
            child: IconButton(
              icon: const Icon(LucideIcons.eye, size: 14),
              onPressed: () => controller.sendToPreview(item.sourceId),
            ),
          ),
          Tooltip(
            message: 'Tampilkan langsung di Program',
            child: IconButton(
              icon: const Icon(LucideIcons.play, size: 14),
              onPressed: () {
                controller.showSingleNow(item.sourceId);
                final output = ref.read(outputManagerProvider);
                if (!output.active) {
                  ref.read(outputManagerProvider.notifier).enable();
                }
              },
            ),
          ),
        ],
      ),
    );

    return Draggable<String>(
      data: item.sourceId,
      feedback: SizedBox(width: 200, height: 44, child: _dragFeedback(item)),
      childWhenDragging: Opacity(opacity: 0.4, child: tile),
      child: tile,
    );
  }

  Widget _dragFeedback(StageSourceItem item) {
    return Container(
      padding: const EdgeInsets.all(AppSpacing.s),
      decoration: BoxDecoration(
        color: AppColors.cardHover,
        borderRadius: BorderRadius.circular(AppRadius.chip),
        border: Border.all(color: AppColors.preview),
      ),
      child: Text(
        item.title,
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        style: const TextStyle(fontSize: 12, color: AppColors.text),
      ),
    );
  }
}

/// Kontrol untuk slot yang dipilih.
class _SlotInspector extends StatelessWidget {
  const _SlotInspector({
    required this.state,
    required this.previewSlot,
    required this.programSlot,
    required this.controller,
  });

  final StageState state;
  final int? previewSlot;
  final int? programSlot;
  final StageController controller;

  @override
  Widget build(BuildContext context) {
    final busId = previewSlot != null
        ? StageBusId.preview
        : programSlot != null
        ? StageBusId.program
        : null;
    final index = previewSlot ?? programSlot;
    if (busId == null || index == null) {
      return const Text(
        'Pilih slot untuk mengubah fit, bisukan, label, atau menukarnya.',
        style: TextStyle(fontSize: 11, color: AppColors.textSecondary),
      );
    }

    final bus = busId == StageBusId.preview ? state.preview : state.program;
    if (index >= bus.slots.length) {
      return const SizedBox.shrink();
    }
    final slot = bus.slots[index];

    return Container(
      padding: const EdgeInsets.all(AppSpacing.m),
      decoration: BoxDecoration(
        color: AppColors.card,
        borderRadius: BorderRadius.circular(AppRadius.card),
        border: Border.all(color: AppColors.border),
      ),
      child: Row(
        children: [
          Text(
            '${busId == StageBusId.preview ? 'Preview' : 'Program'} · Slot $index',
            style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w600),
          ),
          const SizedBox(width: AppSpacing.l),
          _InspectorButton(
            label: slot.fit == SlotFit.cover ? 'Cover' : 'Contain',
            icon: LucideIcons.maximize,
            onPressed: () => controller.setSlotFit(
              busId,
              index,
              slot.fit == SlotFit.cover ? SlotFit.contain : SlotFit.cover,
            ),
          ),
          const SizedBox(width: AppSpacing.s),
          _InspectorButton(
            label: slot.muted ? 'Bisukan' : 'Aktifkan suara',
            icon: slot.muted ? LucideIcons.volumeX : LucideIcons.volume2,
            onPressed: () => controller.setSlotMuted(busId, index, !slot.muted),
          ),
          const SizedBox(width: AppSpacing.s),
          _InspectorButton(
            label: 'Kosongkan',
            icon: LucideIcons.eraser,
            onPressed: () => controller.clearSlot(busId, index),
          ),
          const SizedBox(width: AppSpacing.s),
          _SwapButton(
            busId: busId,
            index: index,
            bus: bus,
            controller: controller,
          ),
        ],
      ),
    );
  }
}

class _SwapButton extends StatelessWidget {
  const _SwapButton({
    required this.busId,
    required this.index,
    required this.bus,
    required this.controller,
  });

  final StageBusId busId;
  final int index;
  final StageBus bus;
  final StageController controller;

  @override
  Widget build(BuildContext context) {
    final others = [
      for (var i = 0; i < bus.slots.length; i++)
        if (i != index) i,
    ];
    if (others.isEmpty) return const SizedBox.shrink();
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        const Text(
          'Tukar:',
          style: TextStyle(fontSize: 11, color: AppColors.textSecondary),
        ),
        const SizedBox(width: AppSpacing.xs),
        for (final target in others)
          Padding(
            padding: const EdgeInsets.only(right: AppSpacing.xs),
            child: _InspectorButton(
              label: '$target',
              icon: LucideIcons.refreshCw,
              onPressed: () => controller.swapSlots(busId, index, target),
            ),
          ),
      ],
    );
  }
}

class _InspectorButton extends StatelessWidget {
  const _InspectorButton({
    required this.label,
    required this.icon,
    required this.onPressed,
  });

  final String label;
  final IconData icon;
  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) {
    return Button(
      onPressed: onPressed,
      style: ButtonStyle(
        padding: WidgetStateProperty.all(
          const EdgeInsets.symmetric(horizontal: AppSpacing.s, vertical: 2),
        ),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icon, size: 12),
          const SizedBox(width: 4),
          Text(label, style: const TextStyle(fontSize: 11)),
        ],
      ),
    );
  }
}
