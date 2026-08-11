import 'package:brutal_beats/models/smart_playlist.dart';
import 'package:brutal_beats/models/song_listening_stats.dart';
import 'package:brutal_beats/models/song_model.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('SmartPlaylistEngine', () {
    const engine = SmartPlaylistEngine();
    final songs = <BrutalSong>[
      _song('a', 'Alpha', r'C:\Music\Rock\alpha.mp3'),
      _song('b', 'Beta', r'C:\Music\Rock\beta.mp3'),
      _song('c', 'Charlie', r'C:\Music\Jazz\charlie.flac'),
      _song('d', 'Delta', 'https://example.com/d.mp3'),
    ];
    final stats = <String, SongListeningStats>{
      'a': _stats(
        plays: 5,
        listenedSeconds: 100,
        firstSeenDay: 1,
        lastPlayedDay: 4,
      ),
      'b': _stats(
        plays: 5,
        listenedSeconds: 200,
        firstSeenDay: 2,
        lastPlayedDay: 3,
      ),
      'c': _stats(plays: 0, firstSeenDay: 3),
    };

    test('ranks generated collections deterministically', () {
      final recent = engine.resolve(
        query: const SmartPlaylistQuery.recentlyAdded(),
        songs: songs,
        statsBySongId: stats,
      );
      final mostPlayed = engine.resolve(
        query: const SmartPlaylistQuery.mostPlayed(limit: 2),
        songs: songs.reversed,
        statsBySongId: stats,
      );
      final neverPlayed = engine.resolve(
        query: const SmartPlaylistQuery.neverPlayed(),
        songs: songs.reversed,
        statsBySongId: stats,
      );

      expect(recent.map((song) => song.id), <String>['c', 'b', 'a', 'd']);
      expect(mostPlayed.map((song) => song.id), <String>['a', 'b']);
      expect(neverPlayed.map((song) => song.id), <String>['c', 'd']);
      expect(() => mostPlayed.add(songs.first), throwsUnsupportedError);
    });

    test('normalizes folder queries and returns immutable folder names', () {
      const firstQuery = SmartPlaylistQuery.byFolder(
        'c:/music/rock/',
        limit: 10,
      );
      const equivalentQuery = SmartPlaylistQuery.byFolder(
        'c:/music/rock/',
        limit: 10,
      );
      final byFolder = engine.resolve(
        query: const SmartPlaylistQuery.byFolder('c:/music/rock/'),
        songs: songs.reversed,
        statsBySongId: stats,
      );
      final folders = engine.foldersFor(songs.reversed);
      final grouped = engine.songsByFolder(songs.reversed);

      expect(byFolder.map((song) => song.id), <String>['a', 'b']);
      expect(folders, <String>['C:/Music/Jazz', 'C:/Music/Rock']);
      expect(grouped.keys, folders);
      expect(grouped['C:/Music/Rock']!.map((song) => song.id), <String>[
        'a',
        'b',
      ]);
      expect(firstQuery, equivalentQuery);
      expect(firstQuery.hashCode, equivalentQuery.hashCode);
      expect(() => folders.add('C:/Other'), throwsUnsupportedError);
      expect(() => grouped.clear(), throwsUnsupportedError);
      expect(
        () => grouped['C:/Music/Rock']!.add(songs.first),
        throwsUnsupportedError,
      );
    });
  });
}

SongListeningStats _stats({
  required int plays,
  required int firstSeenDay,
  int listenedSeconds = 0,
  int? lastPlayedDay,
}) {
  return SongListeningStats(
    playCount: plays,
    completedCount: 0,
    totalListenedDuration: Duration(seconds: listenedSeconds),
    firstSeenAt: DateTime.utc(2026, 1, firstSeenDay),
    lastPlayedAt: lastPlayedDay == null
        ? null
        : DateTime.utc(2026, 1, lastPlayedDay),
  );
}

BrutalSong _song(String id, String title, String source) {
  return BrutalSong(
    id: id,
    title: title,
    artist: 'Artist',
    album: 'Album',
    duration: const Duration(minutes: 3),
    uri: source,
    data: source,
    artworkId: 0,
    fileExtension: 'mp3',
  );
}
