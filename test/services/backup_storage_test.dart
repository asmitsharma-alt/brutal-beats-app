import 'package:brutal_beats/models/audio_display_settings.dart';
import 'package:brutal_beats/models/backup_payload.dart';
import 'package:brutal_beats/models/playlist_model.dart';
import 'package:brutal_beats/models/song_listening_stats.dart';
import 'package:brutal_beats/models/song_model.dart';
import 'package:brutal_beats/services/storage_service.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues(<String, Object>{});
  });

  test(
    'crossfade persistence accepts gapless and whole 2-8 second values',
    () async {
      final storage = StorageService();

      for (final seconds in <int>[0, 2, 5, 8]) {
        await storage.saveCrossfadeDuration(Duration(seconds: seconds));
        expect(
          await storage.loadCrossfadeDuration(),
          Duration(seconds: seconds),
        );
      }

      expect(
        () => storage.saveCrossfadeDuration(const Duration(seconds: 1)),
        throwsArgumentError,
      );
      expect(
        () => storage.saveCrossfadeDuration(const Duration(milliseconds: 2500)),
        throwsArgumentError,
      );
    },
  );

  test('invalid persisted crossfade falls back to gapless', () async {
    SharedPreferences.setMockInitialValues(<String, Object>{
      'crossfade_seconds': 99,
    });

    expect(await StorageService().loadCrossfadeDuration(), Duration.zero);
  });

  test('bulk backup persistence writes every restorable section', () async {
    final song = _song('song');
    final stats = SongListeningStats(
      playCount: 2,
      completedCount: 1,
      totalListenedDuration: const Duration(minutes: 5),
      firstSeenAt: DateTime.utc(2026, 1),
      lastPlayedAt: DateTime.utc(2026, 2),
    );
    final payload = AppBackupPayload(
      favoriteIds: <String>{song.id},
      recentlyPlayedIds: <String>[song.id],
      playlists: <PlaylistModel>[
        PlaylistModel(
          id: 'playlist',
          name: 'Restored',
          songIds: <String>[song.id],
          createdAt: DateTime.utc(2026),
        ),
      ],
      savedSongs: <String, BrutalSong>{song.id: song},
      listeningStats: <String, SongListeningStats>{song.id: stats},
      settings: BackupSettings(
        isDarkMode: true,
        accentIndex: 1,
        shuffleDefault: true,
        musicFolders: const <String>['/storage/emulated/0/Music'],
        audioDisplaySettings: const AudioDisplaySettings(
          showSongListBadges: true,
        ),
        hasSeenOnboarding: true,
        crossfadeDuration: const Duration(seconds: 6),
      ),
    );
    final storage = StorageService();

    await storage.saveBackupPayload(payload);

    expect(await storage.loadFavorites(), <String>{song.id});
    expect(await storage.loadRecentlyPlayed(), <String>[song.id]);
    expect((await storage.loadPlaylists()).single.name, 'Restored');
    expect((await storage.loadSavedSongs())[song.id]?.title, song.title);
    expect((await storage.loadListeningStats())[song.id], stats);
    expect(await storage.loadDarkMode(), isTrue);
    expect(await storage.loadAccentIndex(), 1);
    expect(await storage.loadShuffleDefault(), isTrue);
    expect(await storage.loadMusicFolders(), <String>[
      '/storage/emulated/0/Music',
    ]);
    expect(
      (await storage.loadAudioDisplaySettings()).showSongListBadges,
      isTrue,
    );
    expect(await storage.loadHasSeenOnboarding(), isTrue);
    expect(await storage.loadCrossfadeDuration(), const Duration(seconds: 6));
  });

  test(
    'startup recovery rolls an interrupted multi-key restore back',
    () async {
      final previous = _payload('previous');
      final imported = _payload('imported', darkMode: true, accentIndex: 2);
      final storage = StorageService();
      await storage.saveBackupPayload(previous);
      await storage.stageBackupRestore(previous);

      // Simulate process death after only some of the imported keys reached
      // disk. A fresh service instance represents the next app startup.
      await storage.saveFavorites(imported.favoriteIds);
      await storage.saveRecentlyPlayed(imported.recentlyPlayedIds);
      await storage.saveDarkMode(imported.settings.isDarkMode);
      await storage.saveAccentIndex(imported.settings.accentIndex);

      final restartedStorage = StorageService();
      expect(await restartedStorage.recoverInterruptedBackupRestore(), isTrue);
      await _expectStoredPayload(restartedStorage, previous);
      expect(await restartedStorage.recoverInterruptedBackupRestore(), isFalse);
    },
  );

  test(
    'failed startup recovery leaves the journal available to retry',
    () async {
      final previous = _payload('previous');
      final imported = _payload('imported', darkMode: true);
      final storage = StorageService();
      await storage.saveBackupPayload(previous);
      await storage.stageBackupRestore(previous);
      await storage.saveFavorites(imported.favoriteIds);

      await expectLater(
        _FailingRecoveryStorage().recoverInterruptedBackupRestore(),
        throwsStateError,
      );
      expect(await storage.loadFavorites(), imported.favoriteIds);

      expect(await storage.recoverInterruptedBackupRestore(), isTrue);
      await _expectStoredPayload(storage, previous);
    },
  );

  test('an unresolved restore journal cannot be overwritten', () async {
    final previous = _payload('previous');
    final storage = StorageService();
    await storage.stageBackupRestore(previous);

    await expectLater(
      storage.stageBackupRestore(_payload('replacement')),
      throwsStateError,
    );

    expect(await storage.recoverInterruptedBackupRestore(), isTrue);
    await _expectStoredPayload(storage, previous);
  });

  test('an invalid journal fails closed and remains available', () async {
    const invalidJournal =
        '{"format":"brutal-beats-restore-journal",'
        '"schemaVersion":1,"previousPayload":{}}';
    SharedPreferences.setMockInitialValues(<String, Object>{
      'backup_restore_journal_v1': invalidJournal,
    });
    final storage = StorageService();

    await expectLater(
      storage.recoverInterruptedBackupRestore(),
      throwsFormatException,
    );

    final prefs = await SharedPreferences.getInstance();
    expect(prefs.getString('backup_restore_journal_v1'), invalidJournal);
  });
}

Future<void> _expectStoredPayload(
  StorageService storage,
  AppBackupPayload expected,
) async {
  expect(await storage.loadFavorites(), expected.favoriteIds);
  expect(await storage.loadRecentlyPlayed(), expected.recentlyPlayedIds);
  expect(
    (await storage.loadPlaylists()).map((playlist) => playlist.toJson()),
    expected.playlists.map((playlist) => playlist.toJson()),
  );
  expect(
    (await storage.loadSavedSongs()).map(
      (id, song) => MapEntry(id, song.toJson()),
    ),
    expected.savedSongs.map((id, song) => MapEntry(id, song.toJson())),
  );
  expect(await storage.loadListeningStats(), expected.listeningStats);
  expect(await storage.loadDarkMode(), expected.settings.isDarkMode);
  expect(await storage.loadAccentIndex(), expected.settings.accentIndex);
  expect(await storage.loadShuffleDefault(), expected.settings.shuffleDefault);
  expect(await storage.loadMusicFolders(), expected.settings.musicFolders);
  expect(
    (await storage.loadAudioDisplaySettings()).toJson(),
    expected.settings.audioDisplaySettings.toJson(),
  );
  expect(
    await storage.loadHasSeenOnboarding(),
    expected.settings.hasSeenOnboarding,
  );
  expect(
    await storage.loadCrossfadeDuration(),
    expected.settings.crossfadeDuration,
  );
}

AppBackupPayload _payload(
  String id, {
  bool darkMode = false,
  int accentIndex = 0,
}) {
  final song = _song(id);
  return AppBackupPayload(
    favoriteIds: <String>{id},
    recentlyPlayedIds: <String>[id],
    playlists: <PlaylistModel>[
      PlaylistModel(
        id: 'playlist-$id',
        name: 'Playlist $id',
        songIds: <String>[id],
        createdAt: DateTime.utc(2026),
      ),
    ],
    savedSongs: <String, BrutalSong>{id: song},
    listeningStats: <String, SongListeningStats>{
      id: SongListeningStats(
        playCount: 2,
        completedCount: 1,
        totalListenedDuration: const Duration(minutes: 5),
        firstSeenAt: DateTime.utc(2025),
        lastPlayedAt: DateTime.utc(2026),
      ),
    },
    settings: BackupSettings(
      isDarkMode: darkMode,
      accentIndex: accentIndex,
      shuffleDefault: darkMode,
      musicFolders: const <String>['/storage/emulated/0/Music'],
      audioDisplaySettings: AudioDisplaySettings(showSongListBadges: darkMode),
      hasSeenOnboarding: darkMode,
      crossfadeDuration: darkMode ? const Duration(seconds: 6) : Duration.zero,
    ),
  );
}

class _FailingRecoveryStorage extends StorageService {
  @override
  Future<void> saveBackupPayload(AppBackupPayload payload) async {
    throw StateError('simulated recovery write failure');
  }
}

BrutalSong _song(String id) => BrutalSong(
  id: id,
  title: 'Song $id',
  artist: 'Artist',
  album: 'Album',
  duration: const Duration(minutes: 3),
  uri: 'https://example.com/$id.mp3',
  data: 'https://example.com/$id.mp3',
  artworkId: 0,
  fileExtension: 'mp3',
);
