import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/protocol/protocol.dart';
import '../signaling/connection_manager.dart';
import '../signaling/signaling_client.dart';

/// Satu slot di stage yang terisi.
class StageSlotInfo {
  const StageSlotInfo({
    required this.sourceId,
    this.deviceId,
    this.kind,
    this.label,
    this.streamId,
  });

  final String sourceId;
  final String? deviceId;
  final StreamKind? kind;
  final String? label;
  final String? streamId;

  bool isFrom(String deviceId) => this.deviceId == deviceId;

  static StageSlotInfo? fromJson(Map<String, dynamic> json) {
    final sourceId = json['sourceId'];
    if (sourceId is! String || sourceId.isEmpty) return null;
    return StageSlotInfo(
      sourceId: sourceId,
      deviceId: json['deviceId'] is String ? json['deviceId'] as String : null,
      kind: StreamKind.fromWire(json['kind'] as String?),
      label: json['label'] is String ? json['label'] as String : null,
      streamId: json['streamId'] is String ? json['streamId'] as String : null,
    );
  }

  Map<String, dynamic> toJson() => {
    'sourceId': sourceId,
    if (deviceId != null) 'deviceId': deviceId,
    if (kind != null) 'kind': kind!.name,
    if (label != null) 'label': label,
    if (streamId != null) 'streamId': streamId,
  };
}

/// Snapshot stage yang dikirim server lewat `stage_state`.
class StageSnapshot {
  const StageSnapshot({
    this.status = StageStatus.standby,
    this.slots = const [],
    this.previewSlots = const [],
    this.layoutId,
  });

  final StageStatus status;
  final List<StageSlotInfo> slots;
  final List<StageSlotInfo> previewSlots;
  final String? layoutId;

  static const empty = StageSnapshot();

  /// True bila perangkat ini sedang tampil di Program (ON AIR).
  bool isDeviceOnAir(String deviceId) => slots.any((s) => s.isFrom(deviceId));

  /// True bila perangkat ini ada di Preview.
  bool isDeviceInPreview(String deviceId) =>
      previewSlots.any((s) => s.isFrom(deviceId));

  /// Parse payload `stage_state`.
  static StageSnapshot fromMessage(SignalMessage msg) {
    final slots = <StageSlotInfo>[];
    for (final raw in msg.payload['slots'] ?? const []) {
      if (raw is Map) {
        final slot = StageSlotInfo.fromJson(Map<String, dynamic>.from(raw));
        if (slot != null) slots.add(slot);
      }
    }
    final preview = <StageSlotInfo>[];
    for (final raw in msg.payload['previewSlots'] ?? const []) {
      if (raw is Map) {
        final slot = StageSlotInfo.fromJson(Map<String, dynamic>.from(raw));
        if (slot != null) preview.add(slot);
      }
    }
    return StageSnapshot(
      status: StageStatus.fromWire(msg.str('status')),
      slots: slots,
      previewSlots: preview,
      layoutId: msg.str('layoutId'),
    );
  }
}

/// Status "minta tampil" milik perangkat ini.
enum ShowRequestStatus { none, pending, approved, rejected }

class ShowRequestState {
  const ShowRequestState({
    this.status = ShowRequestStatus.none,
    this.message,
    this.reason,
    this.target,
  });

  final ShowRequestStatus status;
  final String? message;
  final String? reason;
  final String? target;

  bool get isPending => status == ShowRequestStatus.pending;

  ShowRequestState copyWith({
    ShowRequestStatus? status,
    String? message,
    String? reason,
    String? target,
  }) => ShowRequestState(
    status: status ?? this.status,
    message: message ?? this.message,
    reason: reason ?? this.reason,
    target: target ?? this.target,
  );
}

// ---------------------------------------------------------------------------
// Providers
// ---------------------------------------------------------------------------

class StageSnapshotNotifier extends Notifier<StageSnapshot> {
  @override
  StageSnapshot build() => StageSnapshot.empty;

  void apply(StageSnapshot snapshot) => state = snapshot;
}

final stageSnapshotProvider =
    NotifierProvider<StageSnapshotNotifier, StageSnapshot>(
      StageSnapshotNotifier.new,
    );

class ShowRequestNotifier extends Notifier<ShowRequestState> {
  @override
  ShowRequestState build() => const ShowRequestState();

  void requestPending(String message) => state = ShowRequestState(
    status: ShowRequestStatus.pending,
    message: message,
  );

  /// Kirim `show_request`: [streamId] untuk stream live HP ini, [sourceId]
  /// untuk berkas (`file:<id>`) atau YouTube (`yt:<videoId>`). False bila
  /// belum terhubung.
  bool send({
    String? streamId,
    String? sourceId,
    String message = 'Mohon ditampilkan',
  }) {
    final sent = ref
        .read(signalingClientProvider.notifier)
        .send(
          SignalMessage.showRequest(
            streamId: streamId,
            sourceId: sourceId,
            message: message,
          ),
        );
    if (sent) requestPending(message);
    return sent;
  }

  /// Kirim `show_request` ke satu server tertentu.
  ///
  /// Dipakai untuk berkas: tiap PC menyimpan salinannya sendiri dengan
  /// `fileId` sendiri, jadi permintaan harus memakai `fileId` milik PC itu.
  bool sendTo(
    String serverId, {
    String? streamId,
    String? sourceId,
    String message = 'Mohon ditampilkan',
  }) {
    final sent = ref
        .read(connectionManagerProvider.notifier)
        .sendTo(
          serverId,
          SignalMessage.showRequest(
            streamId: streamId,
            sourceId: sourceId,
            message: message,
          ),
        );
    if (sent) requestPending(message);
    return sent;
  }

  void applyResponse(SignalMessage msg) {
    final approved = msg.payload['approved'] == true;
    state = state.copyWith(
      status: approved
          ? ShowRequestStatus.approved
          : ShowRequestStatus.rejected,
      reason: msg.str('reason'),
      target: msg.str('target'),
    );
  }

  void reset() => state = const ShowRequestState();
}

final showRequestProvider =
    NotifierProvider<ShowRequestNotifier, ShowRequestState>(
      ShowRequestNotifier.new,
    );
