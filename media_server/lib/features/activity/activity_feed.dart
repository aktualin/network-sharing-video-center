import 'package:flutter_riverpod/flutter_riverpod.dart';

enum ActivityKind { device, stream, stage, file, youtube, system }

class ActivityEntry {
  ActivityEntry(this.text, this.kind) : time = DateTime.now();
  final DateTime time;
  final String text;
  final ActivityKind kind;
}

/// Aktivitas terbaru untuk Beranda (maks 50, terbaru di depan).
class ActivityFeed extends Notifier<List<ActivityEntry>> {
  static const max = 50;

  @override
  List<ActivityEntry> build() {
    ref.keepAlive();
    return const [];
  }

  void add(String text, ActivityKind kind) {
    final next = [ActivityEntry(text, kind), ...state];
    if (next.length > max) next.removeRange(max, next.length);
    state = next;
  }
}

final activityFeedProvider =
    NotifierProvider<ActivityFeed, List<ActivityEntry>>(ActivityFeed.new);
