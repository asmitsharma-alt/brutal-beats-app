import 'song_model.dart';

class PlaybackSnapshot {
  const PlaybackSnapshot({required this.queue, required this.currentIndex});

  factory PlaybackSnapshot.fromJson(Map<String, dynamic> json) {
    final rawQueue = (json['queue'] as List<dynamic>? ?? const <dynamic>[]);
    return PlaybackSnapshot(
      queue: rawQueue
          .whereType<Map>()
          .map((item) => BrutalSong.fromJson(Map<String, dynamic>.from(item)))
          .toList(),
      currentIndex: (json['currentIndex'] as num?)?.toInt() ?? 0,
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
