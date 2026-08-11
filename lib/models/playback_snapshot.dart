import 'song_model.dart';

class PlaybackSnapshot {
  PlaybackSnapshot({
    required List<BrutalSong> queue,
    required this.currentIndex,
  }) : queue = List<BrutalSong>.unmodifiable(queue);

  factory PlaybackSnapshot.fromJson(Map<String, dynamic> json) {
    final rawQueue = json['queue'];
    if (rawQueue is! List) {
      return PlaybackSnapshot(queue: const <BrutalSong>[], currentIndex: 0);
    }

    final requestedIndex = switch (json['currentIndex']) {
      num value => value.toInt(),
      _ => 0,
    };
    final safeRawIndex = rawQueue.isEmpty
        ? 0
        : requestedIndex.clamp(0, rawQueue.length - 1);
    final targetId = rawQueue.isEmpty
        ? null
        : switch (rawQueue[safeRawIndex]) {
            Map<Object?, Object?> item when item['id'] is String =>
              item['id'] as String,
            _ => null,
          };

    final queue = <BrutalSong>[];
    for (final item in rawQueue) {
      if (item is! Map<Object?, Object?>) continue;
      try {
        queue.add(BrutalSong.fromJson(Map<String, dynamic>.from(item)));
      } catch (_) {
        // Preserve the rest of a snapshot when one song record is malformed.
      }
    }

    final restoredTargetIndex = targetId == null
        ? -1
        : queue.indexWhere((song) => song.id == targetId);
    return PlaybackSnapshot(
      queue: queue,
      currentIndex: restoredTargetIndex >= 0
          ? restoredTargetIndex
          : queue.isEmpty
          ? 0
          : safeRawIndex.clamp(0, queue.length - 1),
    );
  }

  final List<BrutalSong> queue;
  final int currentIndex;

  Map<String, dynamic> toJson() {
    return {
      'queue': queue.map((song) => song.toJson()).toList(),
      'currentIndex': currentIndex,
    };
  }
}
