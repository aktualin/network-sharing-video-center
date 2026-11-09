import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/protocol/protocol.dart';
import '../signaling/signaling_client.dart';

/// Kontrol stage dari HP operator (B8.4).
///
/// Semua perintah dikirim sebagai `stage_command`; server yang mengubah
/// state stage lalu membalas `stage_snapshot` ke semua operator.
class StudioControl {
  StudioControl(this.ref);

  final Ref ref;

  bool get isOperator => ref.read(signalingClientProvider).role == Role.operator;

  void _send(String command, [Map<String, dynamic> args = const {}]) {
    ref.read(signalingClientProvider.notifier).send(
          SignalMessage.stageCommand(command: command, args: args),
        );
  }

  /// `target`: `preview` atau `program`.
  void setLayout(String target, String layoutId) =>
      _send('setLayout', {'target': target, 'layoutId': layoutId});

  void assignSlot(String target, int slotIndex, String? sourceId) => _send(
        'assignSlot',
        {'target': target, 'slotIndex': slotIndex, 'sourceId': sourceId},
      );

  void swapSlots(String target, int a, int b) =>
      _send('swapSlots', {'target': target, 'a': a, 'b': b});

  void take({Transition transition = Transition.cut}) =>
      _send('take', {'transition': transition.name});

  void showSingle(String sourceId) =>
      _send('showSingle', {'sourceId': sourceId});

  void recallScene(String sceneId, {String target = 'program'}) =>
      _send('recallScene', {'sceneId': sceneId, 'target': target});

  void saveScene(String name) => _send('saveScene', {'name': name});

  void setMasterVolume(double value) =>
      _send('setMasterVolume', {'value': value});

  void setSourceVolume(String sourceId, double value, {bool? mute}) => _send(
        'setSourceVolume',
        {'sourceId': sourceId, 'value': value, 'mute': ?mute},
      );
}

final studioControlProvider = Provider<StudioControl>((ref) => StudioControl(ref));
