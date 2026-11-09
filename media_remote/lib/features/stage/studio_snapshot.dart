import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/protocol/protocol.dart';

/// Snapshot penuh stage yang dikirim server ke operator (`stage_snapshot`).
class StudioBusSnapshot {
  const StudioBusSnapshot({this.layoutId = 'single', this.slots = const []});

  final String layoutId;
  final List<StudioSlot> slots;

  static StudioBusSnapshot fromJson(Map<String, dynamic>? json) {
    if (json == null) return const StudioBusSnapshot();
    final slots = <StudioSlot>[];
    for (final raw in json['slots'] as List? ?? const []) {
      if (raw is Map) slots.add(StudioSlot.fromJson(Map<String, dynamic>.from(raw)));
    }
    return StudioBusSnapshot(
      layoutId: json['layoutId'] is String ? json['layoutId'] as String : 'single',
      slots: slots,
    );
  }
}

class StudioSlot {
  const StudioSlot({required this.index, this.sourceId, this.label, this.muted = false});

  final int index;
  final String? sourceId;
  final String? label;
  final bool muted;

  static StudioSlot fromJson(Map<String, dynamic> json) => StudioSlot(
        index: json['index'] is int ? json['index'] as int : 0,
        sourceId: json['sourceId'] is String ? json['sourceId'] as String : null,
        label: json['label'] is String ? json['label'] as String : null,
        muted: json['muted'] == true,
      );
}

class StudioSource {
  const StudioSource({
    required this.sourceId,
    required this.type,
    required this.deviceName,
    required this.isLive,
  });

  final String sourceId;
  final String type;
  final String deviceName;
  final bool isLive;

  static StudioSource fromJson(Map<String, dynamic> json) => StudioSource(
        sourceId: json['sourceId'] is String ? json['sourceId'] as String : '',
        type: json['type'] is String ? json['type'] as String : '',
        deviceName: json['deviceName'] is String ? json['deviceName'] as String : '',
        isLive: json['isLive'] == true,
      );
}

class StudioScene {
  const StudioScene({required this.id, required this.name, this.hotkey});

  final String id;
  final String name;
  final int? hotkey;

  static StudioScene fromJson(Map<String, dynamic> json) => StudioScene(
        id: json['id'] is String ? json['id'] as String : '',
        name: json['name'] is String ? json['name'] as String : '',
        hotkey: json['hotkey'] is int ? json['hotkey'] as int : null,
      );
}

class StudioSnapshot {
  const StudioSnapshot({
    this.preview = const StudioBusSnapshot(),
    this.program = const StudioBusSnapshot(),
    this.sources = const [],
    this.scenes = const [],
    this.master = 1.0,
    this.audioMode = 'main_slot',
  });

  final StudioBusSnapshot preview;
  final StudioBusSnapshot program;
  final List<StudioSource> sources;
  final List<StudioScene> scenes;
  final double master;
  final String audioMode;

  /// Parse payload `stage_snapshot`.
  static StudioSnapshot fromMessage(SignalMessage msg) {
    final payload = msg.payload;
    // Server mengirim snapshot langsung di payload (bukan di bawah "snapshot").
    final body = payload['snapshot'] is Map
        ? Map<String, dynamic>.from(payload['snapshot'] as Map)
        : payload;
    final audio = body['audio'];
    final audioMap = audio is Map ? Map<String, dynamic>.from(audio) : const <String, dynamic>{};
    return StudioSnapshot(
      preview: StudioBusSnapshot.fromJson(
          body['preview'] is Map ? Map<String, dynamic>.from(body['preview'] as Map) : null),
      program: StudioBusSnapshot.fromJson(
          body['program'] is Map ? Map<String, dynamic>.from(body['program'] as Map) : null),
      sources: [
        for (final raw in body['sources'] as List? ?? const [])
          if (raw is Map) StudioSource.fromJson(Map<String, dynamic>.from(raw)),
      ],
      scenes: [
        for (final raw in body['scenes'] as List? ?? const [])
          if (raw is Map) StudioScene.fromJson(Map<String, dynamic>.from(raw)),
      ],
      master: audioMap['master'] is num ? (audioMap['master'] as num).toDouble() : 1.0,
      audioMode: audioMap['mode'] is String ? audioMap['mode'] as String : 'main_slot',
    );
  }
}

/// Penyimpan snapshot studio (operator).
class StudioSnapshotNotifier extends Notifier<StudioSnapshot> {
  @override
  StudioSnapshot build() {
    ref.keepAlive();
    return const StudioSnapshot();
  }

  void apply(StudioSnapshot snapshot) => state = snapshot;
}

final studioSnapshotProvider =
    NotifierProvider<StudioSnapshotNotifier, StudioSnapshot>(StudioSnapshotNotifier.new);
