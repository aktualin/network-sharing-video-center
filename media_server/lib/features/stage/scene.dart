import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:path_provider/path_provider.dart';

import '../../core/logger/app_logger.dart';
import '../../core/protocol/protocol.dart';
import 'stage_state.dart';

/// Slot dalam scene: menyimpan `deviceId` + `kind` supaya tetap cocok saat HP
/// reconnect dengan `streamId` baru (docs/08).
class SceneSlot {
  const SceneSlot({
    required this.index,
    this.deviceId,
    this.kind,
    this.sourceId,
  });

  final int index;
  final String? deviceId;
  final StreamKind? kind;

  /// Untuk file/YouTube, `sourceId` disimpan langsung.
  final String? sourceId;

  Map<String, dynamic> toJson() => {
        'index': index,
        if (deviceId != null) 'deviceId': deviceId,
        if (kind != null) 'kind': kind!.name,
        if (sourceId != null) 'sourceId': sourceId,
      };

  static SceneSlot fromJson(Map<String, dynamic> json) => SceneSlot(
        index: json['index'] is int ? json['index'] as int : 0,
        deviceId: json['deviceId'] is String ? json['deviceId'] as String : null,
        kind: StreamKind.fromWire(json['kind'] as String?),
        sourceId: json['sourceId'] is String ? json['sourceId'] as String : null,
      );
}

/// Preset susunan stage.
class Scene {
  const Scene({
    required this.id,
    required this.name,
    required this.layoutId,
    this.slots = const [],
    this.hotkey,
  });

  final String id;
  final String name;
  final String layoutId;
  final List<SceneSlot> slots;

  /// Hotkey 1–9.
  final int? hotkey;

  Scene copyWith({
    String? name,
    String? layoutId,
    List<SceneSlot>? slots,
    int? hotkey,
  }) =>
      Scene(
        id: id,
        name: name ?? this.name,
        layoutId: layoutId ?? this.layoutId,
        slots: slots ?? this.slots,
        hotkey: hotkey ?? this.hotkey,
      );

  Map<String, dynamic> toJson() => {
        'id': id,
        'name': name,
        'layoutId': layoutId,
        'hotkey': ?hotkey,
        'slots': slots.map((s) => s.toJson()).toList(),
      };

  static Scene fromJson(Map<String, dynamic> json) => Scene(
        id: json['id'] is String ? json['id'] as String : '',
        name: json['name'] is String ? json['name'] as String : 'Scene',
        layoutId: json['layoutId'] is String ? json['layoutId'] as String : 'single',
        hotkey: json['hotkey'] is int ? json['hotkey'] as int : null,
        slots: [
          for (final s in (json['slots'] as List? ?? const []))
            if (s is Map) SceneSlot.fromJson(Map<String, dynamic>.from(s)),
        ],
      );
}

/// Daftar scene; disimpan di `scenes.json`.
class SceneRegistry extends Notifier<List<Scene>> {
  @override
  List<Scene> build() {
    ref.keepAlive();
    return const [];
  }

  void setAll(List<Scene> scenes) => state = scenes;

  void add(Scene scene) {
    final next = [...state];
    final i = next.indexWhere((s) => s.id == scene.id);
    if (i >= 0) {
      next[i] = scene;
    } else {
      next.add(scene);
    }
    state = next;
  }

  void remove(String id) => state = state.where((s) => s.id != id).toList();

  void rename(String id, String name) {
    state = [
      for (final s in state) if (s.id == id) s.copyWith(name: name) else s,
    ];
  }

  /// Scene dengan hotkey tertentu (1–9).
  Scene? byHotkey(int key) {
    for (final s in state) {
      if (s.hotkey == key) return s;
    }
    return null;
  }

  Scene? byId(String id) {
    for (final s in state) {
      if (s.id == id) return s;
    }
    return null;
  }
}

final sceneRegistryProvider =
    NotifierProvider<SceneRegistry, List<Scene>>(SceneRegistry.new);

/// Penyimpan `scenes.json` (debounce 500 ms, sama seperti stage.json).
class SceneStore {
  SceneStore(this.ref);

  final Ref ref;
  Timer? _debounce;
  static const fileName = 'scenes.json';
  static const debounce = Duration(milliseconds: 500);

  void schedule(List<Scene> scenes) {
    _debounce?.cancel();
    _debounce = Timer(debounce, () => _write(scenes));
  }

  Future<void> _write(List<Scene> scenes) async {
    try {
      final dir = await getApplicationSupportDirectory();
      final file = File('${dir.path}${Platform.pathSeparator}$fileName');
      await file.writeAsString(
        jsonEncode({'scenes': scenes.map((s) => s.toJson()).toList()}),
        flush: true,
      );
    } catch (e) {
      ref.read(loggerProvider.notifier).error(LogSource.stage, 'Gagal menyimpan scenes.json: $e');
    }
  }

  Future<List<Scene>> load() async {
    try {
      final dir = await getApplicationSupportDirectory();
      final file = File('${dir.path}${Platform.pathSeparator}$fileName');
      if (!file.existsSync()) return const [];
      final raw = jsonDecode(await file.readAsString());
      if (raw is! Map) return const [];
      final items = raw['scenes'];
      if (items is! List) return const [];
      return [
        for (final s in items)
          if (s is Map) Scene.fromJson(Map<String, dynamic>.from(s)),
      ];
    } catch (e) {
      ref.read(loggerProvider.notifier).error(LogSource.stage, 'Gagal membaca scenes.json: $e');
      return const [];
    }
  }
}

final sceneStoreProvider = Provider<SceneStore>((ref) {
  final store = SceneStore(ref);
  ref.onDispose(() => store._debounce?.cancel());
  return store;
});

/// Scene dibuat dari state stage saat ini.
Scene sceneFromState({
  required String id,
  required String name,
  required StageState state,
  String bus = 'program',
  int? hotkey,
}) {
  final busState = bus == 'preview' ? state.preview : state.program;
  return Scene(
    id: id,
    name: name,
    layoutId: busState.layoutId,
    hotkey: hotkey,
    slots: [
      for (final slot in busState.slots)
        if (slot.sourceId != null)
          SceneSlot(
            index: slot.index,
            deviceId: SourceId.deviceOf(slot.sourceId!),
            kind: null,
            sourceId: SourceId.isLive(slot.sourceId!) ? null : slot.sourceId,
          ),
    ],
  );
}
