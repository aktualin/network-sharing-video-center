import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/protocol/protocol.dart';

/// Config yang dikirim server lewat `config_update`.
class RemoteConfig {
  const RemoteConfig({
    this.transportMode = TransportMode.auto,
    this.iceServers = const [],
    this.defaultProfile = QualityProfile.medium,
    this.maxStreams = 4,
  });

  final TransportMode transportMode;
  final List<Json> iceServers;
  final QualityProfile defaultProfile;
  final int maxStreams;

  static RemoteConfig fromJson(Map<String, dynamic> json) => RemoteConfig(
        transportMode: TransportMode.fromWire(json['transportMode'] as String?),
        iceServers: (json['iceServers'] as List?)
                ?.whereType<Map>()
                .map((e) => Map<String, dynamic>.from(e))
                .toList() ??
            const [],
        defaultProfile: QualityProfile.fromWire(json['defaultProfile'] as String?),
        maxStreams: json['maxStreams'] is int ? json['maxStreams'] as int : 4,
      );
}

class RemoteConfigNotifier extends Notifier<RemoteConfig> {
  @override
  RemoteConfig build() => const RemoteConfig();

  void apply(Map<String, dynamic> json) => state = RemoteConfig.fromJson(json);
}

final remoteConfigProvider =
    NotifierProvider<RemoteConfigNotifier, RemoteConfig>(RemoteConfigNotifier.new);
