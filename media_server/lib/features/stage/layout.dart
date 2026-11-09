/// Model layout stage: slot memakai rect relatif 0..1 (bukan piksel).
class SlotRect {
  const SlotRect(this.x, this.y, this.w, this.h, {this.z = 0});

  final double x;
  final double y;
  final double w;
  final double h;

  /// Urutan gambar (pip di atas main).
  final int z;
}

class StageLayout {
  const StageLayout({
    required this.id,
    required this.name,
    required this.slots,
    this.cornerRadius = 8,
    this.borderWidth = 0,
  });

  final String id;
  final String name;
  final List<SlotRect> slots;
  final double cornerRadius;
  final double borderWidth;

  int get slotCount => slots.length;
}

/// Layout bawaan (docs/08-stage-design.md).
final builtInLayouts = <String, StageLayout>{
  'single': StageLayout(
    id: 'single',
    name: 'Single',
    slots: [SlotRect(0, 0, 1, 1)],
  ),
  'side_by_side': StageLayout(
    id: 'side_by_side',
    name: 'Side by Side',
    slots: [
      SlotRect(0, 0, 0.5, 1),
      SlotRect(0.5, 0, 0.5, 1),
    ],
  ),
  'grid2x2': StageLayout(
    id: 'grid2x2',
    name: 'Grid 2×2',
    slots: [
      SlotRect(0, 0, 0.5, 0.5),
      SlotRect(0.5, 0, 0.5, 0.5),
      SlotRect(0, 0.5, 0.5, 0.5),
      SlotRect(0.5, 0.5, 0.5, 0.5),
    ],
  ),
  'grid3x3': StageLayout(
    id: 'grid3x3',
    name: 'Grid 3×3',
    slots: _grid3x3(),
  ),
  'pip1': StageLayout(
    id: 'pip1',
    name: 'PIP 1',
    slots: [
      SlotRect(0, 0, 1, 1),
      SlotRect(0.70, 0.70, 0.27, 0.27, z: 1),
    ],
  ),
  'pip3': StageLayout(
    id: 'pip3',
    name: 'PIP 3',
    slots: [
      SlotRect(0, 0, 1, 1),
      SlotRect(0.76, 0.04, 0.22, 0.22, z: 1),
      SlotRect(0.76, 0.30, 0.22, 0.22, z: 1),
      SlotRect(0.76, 0.56, 0.22, 0.22, z: 1),
    ],
  ),
  'spotlight_filmstrip': StageLayout(
    id: 'spotlight_filmstrip',
    name: 'Spotlight + Filmstrip',
    slots: [
      SlotRect(0, 0, 1, 0.78),
      SlotRect(0, 0.80, 0.25, 0.19),
      SlotRect(0.25, 0.80, 0.25, 0.19),
      SlotRect(0.50, 0.80, 0.25, 0.19),
      SlotRect(0.75, 0.80, 0.25, 0.19),
    ],
  ),
};

List<SlotRect> _grid3x3() {
  return [
    for (var row = 0; row < 3; row++)
      for (var col = 0; col < 3; col++)
        SlotRect(col / 3, row / 3, 1 / 3, 1 / 3),
  ];
}

/// Layout default untuk bus baru.
const defaultLayoutId = 'single';

StageLayout? layoutById(String id) => builtInLayouts[id];
