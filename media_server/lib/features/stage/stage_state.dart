import '../../core/protocol/protocol.dart';
import 'layout.dart';

enum SlotFit { contain, cover }

/// Satu slot di bus stage.
class Slot {
  const Slot({
    required this.index,
    this.sourceId,
    this.fit = SlotFit.contain,
    this.muted = false,
    this.showLabel = true,
    this.label,
  });

  final int index;
  final String? sourceId;
  final SlotFit fit;
  final bool muted;
  final bool showLabel;
  final String? label;

  bool get isEmpty => sourceId == null;

  Map<String, dynamic> toJson() => {
        'index': index,
        if (sourceId != null) 'sourceId': sourceId,
        'fit': fit.name,
        'muted': muted,
        'showLabel': showLabel,
        if (label != null) 'label': label,
      };

  static Slot fromJson(Map<String, dynamic> json) => Slot(
        index: json['index'] is int ? json['index'] as int : 0,
        sourceId: json['sourceId'] is String ? json['sourceId'] as String : null,
        fit: json['fit'] == 'cover' ? SlotFit.cover : SlotFit.contain,
        muted: json['muted'] == true,
        showLabel: json['showLabel'] != false,
        label: json['label'] is String ? json['label'] as String : null,
      );

  Slot copyWith({
    int? index,
    String? sourceId,
    SlotFit? fit,
    bool? muted,
    bool? showLabel,
    String? label,
    bool clearSource = false,
  }) =>
      Slot(
        index: index ?? this.index,
        sourceId: clearSource ? null : (sourceId ?? this.sourceId),
        fit: fit ?? this.fit,
        muted: muted ?? this.muted,
        showLabel: showLabel ?? this.showLabel,
        label: label ?? this.label,
      );
}

/// Bus stage: Preview atau Program.
class StageBus {
  const StageBus({this.layoutId = defaultLayoutId, this.slots = const []});

  final String layoutId;
  final List<Slot> slots;

  static StageBus empty() => StageBus(slots: _emptySlots(defaultLayoutId));

  List<String> get sourceIds =>
      slots.where((s) => s.sourceId != null).map((s) => s.sourceId!).toList();

  int get filledCount => slots.where((s) => s.sourceId != null).length;

  StageBus copyWith({String? layoutId, List<Slot>? slots}) => StageBus(
        layoutId: layoutId ?? this.layoutId,
        slots: slots ?? this.slots,
      );

  /// Slot dengan sourceId tertentu.
  List<Slot> slotsOf(String sourceId) =>
      slots.where((s) => s.sourceId == sourceId).toList();

  /// Slot kosong pertama; null bila semua terisi.
  int? firstEmptyIndex() {
    for (final s in slots) {
      if (s.isEmpty) return s.index;
    }
    return null;
  }
}

/// Keadaan stage lengkap.
class StageState {
  const StageState({
    this.preview = const StageBus(),
    this.program = const StageBus(),
    this.transition = Transition.cut,
    this.lostSince = const {},
    this.autoFill = false,
    this.lostGraceSec = 10,
  });

  final StageBus preview;
  final StageBus program;
  final Transition transition;

  /// sourceId → waktu sinyal hilang.
  final Map<String, DateTime> lostSince;

  final bool autoFill;
  final int lostGraceSec;

  bool isLost(String sourceId) => lostSince.containsKey(sourceId);

  StageState copyWith({
    StageBus? preview,
    StageBus? program,
    Transition? transition,
    Map<String, DateTime>? lostSince,
    bool? autoFill,
    int? lostGraceSec,
  }) =>
      StageState(
        preview: preview ?? this.preview,
        program: program ?? this.program,
        transition: transition ?? this.transition,
        lostSince: lostSince ?? this.lostSince,
        autoFill: autoFill ?? this.autoFill,
        lostGraceSec: lostGraceSec ?? this.lostGraceSec,
      );

  Map<String, dynamic> toJson() => {
        'preview': {
          'layoutId': preview.layoutId,
          'slots': preview.slots.map((s) => s.toJson()).toList(),
        },
        'program': {
          'layoutId': program.layoutId,
          'slots': program.slots.map((s) => s.toJson()).toList(),
        },
        'transition': transition.name,
        'lostSince': lostSince.map((k, v) => MapEntry(k, v.millisecondsSinceEpoch)),
        'autoFill': autoFill,
        'lostGraceSec': lostGraceSec,
      };

  factory StageState.fromJson(Map<String, dynamic> json) {
    StageBus bus(String key) {
      final raw = json[key];
      if (raw is! Map) return StageBus.empty();
      final layoutId = raw['layoutId'] is String ? raw['layoutId'] as String : defaultLayoutId;
      final slots = <Slot>[];
      final list = raw['slots'];
      if (list is List) {
        for (final item in list) {
          if (item is Map) slots.add(Slot.fromJson(Map<String, dynamic>.from(item)));
        }
      }
      final layout = layoutById(layoutId);
      final expected = layout?.slotCount ?? slots.length;
      // Samakan jumlah slot dengan layout.
      while (slots.length < expected) {
        slots.add(Slot(index: slots.length));
      }
      return StageBus(layoutId: layoutId, slots: slots.take(expected).toList());
    }

    final lost = <String, DateTime>{};
    final lostRaw = json['lostSince'];
    if (lostRaw is Map) {
      lostRaw.forEach((k, v) {
        if (k is String && v is int) {
          lost[k] = DateTime.fromMillisecondsSinceEpoch(v);
        }
      });
    }

    return StageState(
      preview: bus('preview'),
      program: bus('program'),
      transition: Transition.fromWire(json['transition'] as String?),
      lostSince: lost,
      autoFill: json['autoFill'] == true,
      lostGraceSec: json['lostGraceSec'] is int ? json['lostGraceSec'] as int : 10,
    );
  }
}

/// Slot kosong untuk sebuah layout.
List<Slot> _emptySlots(String layoutId) {
  final layout = layoutById(layoutId);
  final count = layout?.slotCount ?? 1;
  return [for (var i = 0; i < count; i++) Slot(index: i)];
}

/// Slot kosong untuk sebuah layout (publik).
List<Slot> emptySlotsFor(String layoutId) => _emptySlots(layoutId);
