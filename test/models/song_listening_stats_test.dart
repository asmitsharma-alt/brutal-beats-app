import 'package:brutal_beats/models/song_listening_stats.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('SongListeningStats', () {
    test('records counters and duration without changing first seen time', () {
      final firstSeenAt = DateTime.utc(2026, 1, 2);
      final playedAt = DateTime.utc(2026, 2, 3);

      final updated = SongListeningStats.initial(firstSeenAt).record(
        listenedDuration: const Duration(seconds: 42),
        qualifiedPlay: true,
        completed: true,
        occurredAt: playedAt,
      );
      final restored = SongListeningStats.fromJson(updated.toJson());

      expect(updated.playCount, 1);
      expect(updated.completedCount, 1);
      expect(updated.totalListenedDuration, const Duration(seconds: 42));
      expect(updated.firstSeenAt, firstSeenAt);
      expect(updated.lastPlayedAt, playedAt);
      expect(restored, updated);
    });

    test('migrates legacy fields with independent tolerant defaults', () {
      final fallback = DateTime.utc(2025, 12, 31);

      final stats = SongListeningStats.fromJson(<String, dynamic>{
        'plays': '7',
        'completions': -4,
        'listenedMs': 12500.9,
        'addedAt': 'not-a-date',
        'lastPlayed': 1767225600000,
      }, fallbackFirstSeenAt: fallback);

      expect(stats.playCount, 7);
      expect(stats.completedCount, 0);
      expect(stats.totalListenedDuration, const Duration(milliseconds: 12500));
      expect(stats.firstSeenAt, fallback);
      expect(stats.lastPlayedAt, DateTime.utc(2026));
    });

    test('keeps the newest last-played time for out-of-order events', () {
      final initial = SongListeningStats(
        firstSeenAt: DateTime.utc(2026),
        lastPlayedAt: DateTime.utc(2026, 2),
      );

      final updated = initial.record(
        listenedDuration: const Duration(seconds: 1),
        occurredAt: DateTime.utc(2026, 1, 15),
      );

      expect(updated.lastPlayedAt, DateTime.utc(2026, 2));
    });

    test(
      'tolerant input and completion events preserve counter invariants',
      () {
        final decoded = SongListeningStats.fromJson(<String, dynamic>{
          'playCount': 1,
          'completedCount': 9,
          'firstSeenAt': '2026-02-01T00:00:00Z',
          'lastPlayedAt': '2026-01-01T00:00:00Z',
        });
        final completionWithoutAPlay = SongListeningStats.initial(
          DateTime.utc(2026),
        ).record(completed: true, occurredAt: DateTime.utc(2026, 2));

        expect(decoded.completedCount, 1);
        expect(decoded.lastPlayedAt, isNull);
        expect(completionWithoutAPlay.playCount, 0);
        expect(completionWithoutAPlay.completedCount, 0);
      },
    );
  });
}
