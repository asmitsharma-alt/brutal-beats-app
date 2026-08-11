import 'dart:async';
import 'dart:collection';

import 'package:brutal_beats/models/audio_display_settings.dart';
import 'package:brutal_beats/models/audio_file_info.dart';
import 'package:brutal_beats/models/backup_payload.dart';
import 'package:brutal_beats/models/output_device_info.dart';
import 'package:brutal_beats/models/playback_snapshot.dart';
import 'package:brutal_beats/models/playlist_model.dart';
import 'package:brutal_beats/models/smart_playlist.dart';
import 'package:brutal_beats/models/song_listening_stats.dart';
import 'package:brutal_beats/models/song_model.dart';
import 'package:brutal_beats/providers/music_provider.dart';
import 'package:brutal_beats/services/audio_info_service.dart';
import 'package:brutal_beats/services/backup_service.dart';
import 'package:brutal_beats/services/jiosaavn_service.dart';
import 'package:brutal_beats/services/lyrics_service.dart';
import 'package:brutal_beats/services/music_service.dart';
import 'package:brutal_beats/services/storage_service.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:just_audio/just_audio.dart';

void main() {
  group('MusicProvider initialization and scanning', () {
    test(
      'persisted-state preparation is idempotent and avoids media permission',
      () async {
        final savedSong = _song('saved-cold-start');
        final storage = _MemoryStorage(
          favorites: <String>{savedSong.id},
          savedSongs: <String, BrutalSong>{savedSong.id: savedSong},
          playbackSnapshot: PlaybackSnapshot(
            queue: <BrutalSong>[savedSong],
            currentIndex: 0,
          ),
        );
        final music = _TestMusicService()..enqueueScan(const <BrutalSong>[]);
        final provider = _provider(music: music, storage: storage);
        addTearDown(() => _disposeProvider(provider));

        final first = provider.preparePersistedState();
        final duplicate = provider.preparePersistedState();

        expect(identical(first, duplicate), isTrue);
        await Future.wait<void>(<Future<void>>[first, duplicate]);
        expect(provider.favoriteSongs.single.id, savedSong.id);
        expect(provider.catalogReferencedSongs.single.title, savedSong.title);
        expect(storage.favoriteLoadCalls, 1);
        expect(storage.savedSongLoadCalls, 1);
        expect(storage.playbackSnapshotLoadCalls, 1);
        expect(music.permissionCalls, 0);
        expect(music.scanCalls, 0);

        await provider.preparePersistedState();
        expect(storage.favoriteLoadCalls, 1);
        expect(storage.savedSongLoadCalls, 1);
        expect(storage.playbackSnapshotLoadCalls, 1);

        await provider.init();
        expect(storage.favoriteLoadCalls, 1);
        expect(music.permissionCalls, 1);
        expect(music.scanCalls, 1);
        expect(provider.currentSong?.id, savedSong.id);
      },
    );

    test(
      'interrupted restore recovery finishes before persisted state loads',
      () async {
        final storage = _StartupRecoveryStorage(
          favorites: <String>{'recovered'},
          failRecovery: true,
        );
        final music = _TestMusicService()
          ..enqueueScan(<BrutalSong>[_song('recovered')]);
        final provider = _provider(music: music, storage: storage);
        addTearDown(() => _disposeProvider(provider));

        await provider.init();

        expect(storage.recoveryCalls, 1);
        expect(storage.favoriteLoadCalls, 0);
        expect(provider.hasLoadedOnce, isFalse);
        expect(provider.errorMessage, contains('simulated recovery failure'));

        storage.failRecovery = false;
        await Future<void>.delayed(Duration.zero);
        await provider.init();

        expect(storage.recoveryCalls, 2);
        expect(storage.favoriteLoadCalls, 1);
        expect(provider.favoriteIds, <String>{'recovered'});
        expect(provider.hasLoadedOnce, isTrue);
      },
    );

    test('failed initialization clears loading and can be retried', () async {
      final storage = _MemoryStorage(failFirstFavoritesLoad: true);
      final music = _TestMusicService()..enqueueScan(<BrutalSong>[_song('ok')]);
      final provider = _provider(music: music, storage: storage);
      addTearDown(() => _disposeProvider(provider));

      await provider.init();

      expect(provider.isLoading, isFalse);
      expect(provider.hasLoadedOnce, isFalse);
      expect(provider.errorMessage, contains('Please retry'));

      await Future<void>.delayed(Duration.zero);
      await provider.init();

      expect(storage.favoriteLoadCalls, 2);
      expect(provider.isLoading, isFalse);
      expect(provider.hasLoadedOnce, isTrue);
      expect(provider.errorMessage, isNull);
    });

    test('rescans preserve unresolved ids and the newest scan wins', () async {
      final storage = _MemoryStorage(
        favorites: <String>{'temporarily-missing'},
        recent: <String>['temporarily-missing'],
        playlists: <PlaylistModel>[
          PlaylistModel(
            id: 'playlist',
            name: 'Saved',
            songIds: const <String>['temporarily-missing'],
            createdAt: DateTime.utc(2026),
          ),
        ],
      );
      final music = _TestMusicService()
        ..enqueueScan(<BrutalSong>[_song('initial')]);
      final provider = _provider(music: music, storage: storage);
      addTearDown(() => _disposeProvider(provider));
      await provider.init();

      expect(provider.favoriteIds, contains('temporarily-missing'));
      expect(
        provider.playlists.single.songIds,
        contains('temporarily-missing'),
      );

      final olderScan = Completer<List<BrutalSong>>();
      final newerScan = Completer<List<BrutalSong>>();
      music
        ..enqueueScanFuture(olderScan.future)
        ..enqueueScanFuture(newerScan.future);

      final olderRequest = provider.rescanLibrary();
      await _waitFor(() => music.scanCalls >= 2);
      final newerRequest = provider.rescanLibrary();
      await _waitFor(() => music.scanCalls >= 3);

      newerScan.complete(<BrutalSong>[_song('newest')]);
      await newerRequest;
      olderScan.complete(<BrutalSong>[_song('stale')]);
      await olderRequest;

      expect(provider.songs.map((song) => song.id), <String>['newest']);
      expect(provider.favoriteIds, contains('temporarily-missing'));
      expect(provider.recentlyPlayedSongs, isEmpty);
      expect(
        provider.playlists.single.songIds,
        contains('temporarily-missing'),
      );
    });

    test('snapshot restoration follows the original current song id', () async {
      final current = _song('current');
      final next = _song('next');
      final storage = _MemoryStorage(
        playbackSnapshot: PlaybackSnapshot(
          queue: <BrutalSong>[
            _localMissingSong('missing-before-current'),
            current,
            next,
          ],
          currentIndex: 1,
        ),
      );
      final music = _TestMusicService()..enqueueScan(const <BrutalSong>[]);
      final provider = _provider(music: music, storage: storage);
      addTearDown(() => _disposeProvider(provider));

      await provider.init();

      expect(provider.currentSong?.id, 'current');
      expect(music.currentQueueIndex, 0);
      expect(music.queue[music.currentQueueIndex!].id, 'current');
    });

    test(
      'unsafe and overlapping persisted music folders are repaired',
      () async {
        final storage = _MemoryStorage(
          musicFolders: <String>[
            '/',
            '/Music/Rock',
            '/Music',
            '/Music/Jazz',
            '/Other',
            '/Other',
          ],
        );
        final provider = _provider(
          music: _TestMusicService(),
          storage: storage,
        );
        addTearDown(() => _disposeProvider(provider));

        await provider.init();

        expect(provider.musicFolders, <String>['/Music', '/Other']);
        expect(storage.folderWrites, <List<String>>[
          <String>['/Music', '/Other'],
        ]);
        await expectLater(
          provider.addMusicFolder('/Music/More'),
          throwsStateError,
        );
        expect(provider.musicFolders, <String>['/Music', '/Other']);
        expect(storage.folderWrites, hasLength(1));
      },
    );
  });

  test(
    'metadata refresh notifies the catalog even when playlist is unchanged',
    () async {
      final original = _song('remembered');
      final refreshed = BrutalSong(
        id: original.id,
        title: 'Refreshed title',
        artist: original.artist,
        album: original.album,
        duration: original.duration,
        uri: original.uri,
        data: original.data,
        artworkId: original.artworkId,
        fileExtension: original.fileExtension,
      );
      final playlist = PlaylistModel(
        id: 'existing',
        name: 'Existing',
        songIds: <String>[original.id],
        createdAt: DateTime.utc(2026),
      );
      final storage = _MemoryStorage(
        playlists: <PlaylistModel>[playlist],
        savedSongs: <String, BrutalSong>{original.id: original},
      );
      final provider = _provider(music: _TestMusicService(), storage: storage);
      addTearDown(() => _disposeProvider(provider));
      await provider.preparePersistedState();
      var notifications = 0;
      provider.addListener(() => notifications++);

      await provider.addSongToPlaylist(playlist.id, refreshed);

      expect(provider.catalogReferencedSongs.single.title, refreshed.title);
      expect(storage.savedSongs[original.id]?.title, refreshed.title);
      expect(storage.savedSongSaveCalls, 1);
      expect(notifications, 1);
    },
  );

  test('failed remembered-song persistence rolls metadata back', () async {
    final original = _song('rollback-remembered');
    final refreshed = BrutalSong(
      id: original.id,
      title: 'Must roll back',
      artist: original.artist,
      album: original.album,
      duration: original.duration,
      uri: original.uri,
      data: original.data,
      artworkId: original.artworkId,
      fileExtension: original.fileExtension,
    );
    final playlist = PlaylistModel(
      id: 'existing',
      name: 'Existing',
      songIds: <String>[original.id],
      createdAt: DateTime.utc(2026),
    );
    final storage = _MemoryStorage(
      playlists: <PlaylistModel>[playlist],
      savedSongs: <String, BrutalSong>{original.id: original},
      failSavedSongWrites: true,
    );
    final provider = _provider(music: _TestMusicService(), storage: storage);
    addTearDown(() => _disposeProvider(provider));
    await provider.preparePersistedState();
    var notifications = 0;
    provider.addListener(() => notifications++);

    await expectLater(
      provider.addSongToPlaylist(playlist.id, refreshed),
      throwsStateError,
    );

    expect(provider.catalogReferencedSongs.single.title, original.title);
    expect(storage.savedSongs[original.id]?.title, original.title);
    expect(storage.savedSongSaveCalls, 1);
    expect(notifications, 2);
  });

  test(
    'a slower earlier online play request cannot override a newer tap',
    () async {
      final music = _TestMusicService();
      final jioSaavn = _ControlledJioSaavnService();
      final provider = _provider(
        music: music,
        storage: _MemoryStorage(),
        jioSaavn: jioSaavn,
      );
      addTearDown(() => _disposeProvider(provider));
      final first = _unresolvedOnlineSong('first');
      final second = _unresolvedOnlineSong('second');

      final firstPlay = provider.playSong(first, queue: <BrutalSong>[first]);
      final secondPlay = provider.playSong(second, queue: <BrutalSong>[second]);
      jioSaavn.complete('second', _song('js:second'));
      await secondPlay;
      jioSaavn.complete('first', _song('js:first'));
      await firstPlay;

      expect(provider.currentSong?.id, 'js:second');
      expect(music.queue.single.id, 'js:second');
      expect(music.deck.sourceCalls.map((uri) => uri.toString()), <String>[
        'https://example.com/js:second.mp3',
      ]);
    },
  );

  test('duplicate JioSaavn source resolutions share one request', () async {
    final music = _TestMusicService();
    final jioSaavn = _ControlledJioSaavnService();
    final provider = _provider(
      music: music,
      storage: _MemoryStorage(),
      jioSaavn: jioSaavn,
    );
    addTearDown(() => _disposeProvider(provider));
    final song = _unresolvedOnlineSong('same');

    final firstPlay = provider.playSong(song, queue: <BrutalSong>[song]);
    final latestPlay = provider.playSong(song, queue: <BrutalSong>[song]);
    expect(jioSaavn.detailQueries, <String>['js:same']);

    jioSaavn.complete('same', _song('js:same'));
    await Future.wait(<Future<void>>[firstPlay, latestPlay]);

    expect(provider.currentSong?.id, 'js:same');
    expect(music.deck.sourceCalls, hasLength(1));
  });

  test('only the latest duplicate JioSaavn search may publish state', () async {
    final jioSaavn = _ControlledJioSaavnService();
    final provider = _provider(
      music: _TestMusicService(),
      storage: _MemoryStorage(),
      jioSaavn: jioSaavn,
    );
    addTearDown(() => _disposeProvider(provider));

    final first = provider.searchJioSaavn('same query');
    final latest = provider.searchJioSaavn('same query');
    expect(jioSaavn.searchQueries, <String>['same query', 'same query']);
    expect(jioSaavn.searchCancellationCalls, 1);

    jioSaavn.failSearch(0, StateError('stale failure'));
    await first;

    expect(provider.isJioSaavnLoading, isTrue);
    expect(provider.jioSaavnError, isNull);
    expect(provider.jioSaavnSongs, isEmpty);

    jioSaavn.completeSearch(1, <BrutalSong>[_song('js:latest')]);
    await latest;

    expect(provider.isJioSaavnLoading, isFalse);
    expect(provider.jioSaavnError, isNull);
    expect(provider.jioSaavnSongs.single.id, 'js:latest');
  });

  test('an A-B-A JioSaavn search ignores the first A response', () async {
    final jioSaavn = _ControlledJioSaavnService();
    final provider = _provider(
      music: _TestMusicService(),
      storage: _MemoryStorage(),
      jioSaavn: jioSaavn,
    );
    addTearDown(() => _disposeProvider(provider));

    final firstA = provider.searchJioSaavn('A');
    final middleB = provider.searchJioSaavn('B');
    final latestA = provider.searchJioSaavn('A');

    jioSaavn.completeSearch(1, <BrutalSong>[_song('js:middle')]);
    await middleB;
    jioSaavn.completeSearch(0, <BrutalSong>[_song('js:stale')]);
    await firstA;

    expect(provider.isJioSaavnLoading, isTrue);
    expect(provider.jioSaavnSongs, isEmpty);

    jioSaavn.completeSearch(2, <BrutalSong>[_song('js:latest')]);
    await latestA;

    expect(provider.isJioSaavnLoading, isFalse);
    expect(provider.jioSaavnSongs.single.id, 'js:latest');
  });

  test(
    'restored expired JioSaavn streams refresh after load failure',
    () async {
      final expired = _onlineSongAt(
        'restored',
        'https://cdn.example.com/restored.mp3?token=expired',
      );
      final refreshed = _onlineSongAt(
        'restored',
        'https://cdn.example.com/restored.mp3?token=fresh',
      );
      final music = _TestMusicService()
        ..enqueueScan(const <BrutalSong>[])
        ..deck.failingSources.add(Uri.parse(expired.data));
      final jioSaavn = _ControlledJioSaavnService();
      final provider = _provider(
        music: music,
        storage: _MemoryStorage(
          playbackSnapshot: PlaybackSnapshot(
            queue: <BrutalSong>[expired],
            currentIndex: 0,
          ),
        ),
        jioSaavn: jioSaavn,
      );
      addTearDown(() => _disposeProvider(provider));

      final initialization = provider.init();
      await _waitFor(() => jioSaavn.detailQueries.contains('js:restored'));
      jioSaavn.complete('restored', refreshed);
      await initialization;

      expect(provider.hasLoadedOnce, isTrue);
      expect(music.queue.single.data, refreshed.data);
      expect(music.deck.sourceCalls, <Uri>[
        Uri.parse(expired.data),
        Uri.parse(refreshed.data),
      ]);
    },
  );

  test(
    'clearing recents allows the current song to be recorded again',
    () async {
      final music = _TestMusicService();
      final provider = _provider(music: music, storage: _MemoryStorage());
      addTearDown(() => _disposeProvider(provider));
      final song = _song('repeatable');

      await provider.playSong(song, queue: <BrutalSong>[song]);
      await _waitFor(() => provider.recentlyPlayedSongs.isNotEmpty);
      await provider.clearRecentlyPlayed();
      expect(provider.recentlyPlayedSongs, isEmpty);

      await provider.playSong(song, queue: <BrutalSong>[song]);
      await _waitFor(() => provider.recentlyPlayedSongs.isNotEmpty);

      expect(provider.recentlyPlayedSongs.single.id, 'repeatable');
    },
  );

  test('remote song metadata does not invoke the native file probe', () async {
    final audioInfo = _TestAudioInfoService();
    final provider = MusicProvider(
      musicService: _TestMusicService(),
      storageService: _MemoryStorage(),
      audioInfoService: audioInfo,
    );
    addTearDown(() => _disposeProvider(provider));

    final info = await provider.loadAudioInfoForSong(_song('remote'));

    expect(audioInfo.fileInfoCalls, 0);
    expect(info?.availabilityReason, contains('streamed audio'));
  });

  test('audio metadata cache evicts its oldest entry', () async {
    final audioInfo = _TestAudioInfoService();
    final provider = MusicProvider(
      musicService: _TestMusicService(),
      storageService: _MemoryStorage(),
      audioInfoService: audioInfo,
    );
    addTearDown(() => _disposeProvider(provider));

    for (var index = 0; index <= 256; index++) {
      await provider.loadAudioInfoForSong(_localMissingSong('local-$index'));
    }
    expect(audioInfo.fileInfoCalls, 257);

    await provider.loadAudioInfoForSong(_localMissingSong('local-0'));
    expect(audioInfo.fileInfoCalls, 258);
  });

  test(
    'lyrics cache retains only the most recent bounded working set',
    () async {
      final lyrics = _CountingLyricsService();
      final provider = _provider(
        music: _TestMusicService(),
        storage: _MemoryStorage(),
        lyrics: lyrics,
      );
      addTearDown(() => _disposeProvider(provider));
      final songs = <BrutalSong>[
        for (var index = 0; index < 17; index++) _song('lyrics-$index'),
      ];

      for (final song in songs) {
        await provider.loadLyrics(song);
      }
      expect(lyrics.loadCalls, 17);

      await provider.loadLyrics(songs.last);
      expect(lyrics.loadCalls, 17);

      await provider.loadLyrics(songs.first);
      expect(lyrics.loadCalls, 18);
    },
  );

  group('stable provider views', () {
    test('raw collection views are reused until their data changes', () async {
      final song = _song('stable-view');
      final music = _TestMusicService()..enqueueScan(<BrutalSong>[song]);
      final provider = _provider(music: music, storage: _MemoryStorage());
      addTearDown(() => _disposeProvider(provider));
      await provider.init();

      final songs = provider.songs;
      final playlists = provider.playlists;
      final favorites = provider.favoriteIds;
      final recentIds = provider.recentlyPlayedIds;
      final folders = provider.musicFolders;
      final onlineSongs = provider.jioSaavnSongs;
      final stats = provider.listeningStatsBySongId;
      final catalogSongs = provider.catalogReferencedSongs;

      provider.setSelectedTab(1);

      expect(identical(provider.songs, songs), isTrue);
      expect(identical(provider.playlists, playlists), isTrue);
      expect(identical(provider.favoriteIds, favorites), isTrue);
      expect(identical(provider.recentlyPlayedIds, recentIds), isTrue);
      expect(identical(provider.musicFolders, folders), isTrue);
      expect(identical(provider.jioSaavnSongs, onlineSongs), isTrue);
      expect(identical(provider.listeningStatsBySongId, stats), isTrue);
      expect(identical(provider.catalogReferencedSongs, catalogSongs), isTrue);
      expect(() => songs.add(song), throwsUnsupportedError);

      final statsRevision = provider.listeningStatsRevision;
      provider.recordListeningDuration(song.id, const Duration(seconds: 1));

      expect(provider.listeningStatsRevision, statsRevision + 1);
      expect(identical(provider.listeningStatsBySongId, stats), isFalse);
      expect(identical(provider.songs, songs), isTrue);
    });

    test('derived views are cached and refresh on relevant changes', () async {
      final song = _song('cached-result');
      final music = _TestMusicService()..enqueueScan(<BrutalSong>[song]);
      final provider = _provider(music: music, storage: _MemoryStorage());
      addTearDown(() => _disposeProvider(provider));
      await provider.init();

      final visible = provider.visibleSongs;
      final search = provider.searchSongResults;
      final favorites = provider.favoriteSongs;
      final recents = provider.recentlyPlayedSongs;
      final playlistSearch = provider.playlistSearchResults;

      provider.setSelectedTab(2);

      expect(identical(provider.visibleSongs, visible), isTrue);
      expect(identical(provider.searchSongResults, search), isTrue);
      expect(identical(provider.favoriteSongs, favorites), isTrue);
      expect(identical(provider.recentlyPlayedSongs, recents), isTrue);
      expect(identical(provider.playlistSearchResults, playlistSearch), isTrue);

      provider.setSearchQuery('cached');
      expect(identical(provider.visibleSongs, visible), isFalse);
      expect(identical(provider.searchSongResults, search), isFalse);

      final emptyFavorites = provider.favoriteSongs;
      final unchangedSongs = provider.songs;
      await provider.toggleFavorite(song);
      expect(identical(provider.favoriteSongs, emptyFavorites), isFalse);
      expect(identical(provider.songs, unchangedSongs), isTrue);
      expect(provider.favoriteSongs.single.id, song.id);
    });
  });

  group('background persistence ordering', () {
    test(
      'recent mutations retain event order while a write is delayed',
      () async {
        final first = _song('recent-first');
        final second = _song('recent-second');
        final storage = _ControlledPersistenceStorage(blockFirstRecent: true);
        final music = _TestMusicService()
          ..enqueueScan(<BrutalSong>[first, second]);
        final provider = _provider(music: music, storage: storage);
        addTearDown(() => _disposeProvider(provider));
        await provider.init();

        await music.playQueue(<BrutalSong>[first, second]);
        await _waitFor(() => storage.recentWrites.length == 1);
        await music.seekToQueueIndex(1);
        await _flushEvents();

        expect(storage.recentWrites, <List<String>>[
          <String>[first.id],
        ]);

        storage.firstRecentWrite!.complete();
        await _waitFor(() => storage.recentWrites.length == 2);

        expect(storage.recentWrites.last, <String>[second.id, first.id]);
      },
    );

    test('snapshot writes cannot complete in stale index order', () async {
      final first = _song('snapshot-first');
      final second = _song('snapshot-second');
      final storage = _ControlledPersistenceStorage(blockFirstSnapshot: true);
      final music = _TestMusicService()
        ..enqueueScan(<BrutalSong>[first, second]);
      final provider = _provider(music: music, storage: storage);
      addTearDown(() => _disposeProvider(provider));
      await provider.init();

      await music.playQueue(<BrutalSong>[first, second]);
      await _waitFor(() => storage.snapshotWrites.length == 1);
      await music.seekToQueueIndex(1);
      await _flushEvents();

      expect(storage.snapshotWrites.single.currentIndex, 0);

      storage.firstSnapshotWrite!.complete();
      await _waitFor(
        () => storage.snapshotWrites.any((item) => item.currentIndex == 1),
      );

      expect(storage.snapshotWrites.last.currentIndex, 1);
    });

    test('track changes persist only the lightweight snapshot index', () async {
      final first = _song('split-first');
      final second = _song('split-second');
      final storage = _ControlledPersistenceStorage();
      final music = _TestMusicService()
        ..enqueueScan(<BrutalSong>[first, second]);
      final provider = _provider(music: music, storage: storage);
      addTearDown(() => _disposeProvider(provider));
      await provider.init();

      await music.playQueue(<BrutalSong>[first, second]);
      await _waitFor(() => storage.queueSnapshotWriteCalls == 1);

      await music.seekToQueueIndex(1);
      await _waitFor(() => storage.indexSnapshotWriteCalls >= 1);

      expect(storage.queueSnapshotWriteCalls, 1);
      expect(storage.indexSnapshotWriteTokens, <String>[
        storage.queueSnapshotWriteTokens.single,
      ]);

      await music.updateQueueItem(
        1,
        second.copyWith(imageUrl: 'https://example.com/resolved.jpg'),
      );
      await _waitFor(() => storage.queueSnapshotWriteCalls == 2);
    });

    test(
      'stream-triggered persistence failures are contained and recover',
      () async {
        final first = _song('failure-first');
        final second = _song('failure-second');
        final storage = _ControlledPersistenceStorage(
          failRecent: true,
          failSnapshot: true,
          failClear: true,
        );
        final music = _TestMusicService()
          ..enqueueScan(<BrutalSong>[first, second]);
        final provider = _provider(music: music, storage: storage);
        addTearDown(() => _disposeProvider(provider));
        await provider.init();

        await music.playQueue(<BrutalSong>[first, second]);
        await music.seekToQueueIndex(1);
        await _waitFor(
          () =>
              storage.recentWrites.length >= 2 &&
              storage.snapshotWrites.length >= 2,
        );
        await music.clearQueue();
        await _waitFor(() => storage.clearSnapshotCalls >= 1);

        expect(provider.currentSong, isNull);
        expect(storage.recentWrites.length, greaterThanOrEqualTo(2));
        expect(storage.snapshotWrites.length, greaterThanOrEqualTo(2));
      },
    );

    test(
      'removed-source purge persistence failures fail initialization',
      () async {
        final storage = _FailingPurgeStorage();
        final provider = _provider(
          music: _TestMusicService(),
          storage: storage,
        );
        addTearDown(() => _disposeProvider(provider));

        await provider.init();

        expect(provider.hasLoadedOnce, isFalse);
        expect(provider.errorMessage, contains('purge write failed'));
      },
    );
  });

  group('optimistic persistence rollback', () {
    test(
      'failed common writes restore the last durable provider state',
      () async {
        final storage = _FailingOptimisticStorage();
        final provider = _provider(
          music: _TestMusicService(),
          storage: storage,
        );
        addTearDown(() => _disposeProvider(provider));
        final song = _song('rollback-favorite');

        await expectLater(provider.toggleFavorite(song), throwsStateError);
        expect(provider.isFavorite(song.id), isFalse);

        await expectLater(provider.setDarkMode(true), throwsStateError);
        expect(provider.isDarkMode, isFalse);

        await expectLater(provider.setAccentIndex(1), throwsStateError);
        expect(provider.accentIndex, 0);

        await expectLater(provider.setShuffleDefault(true), throwsStateError);
        expect(provider.shuffleDefault, isFalse);

        await expectLater(
          provider.setShowAudioInfoPanel(false),
          throwsStateError,
        );
        expect(provider.audioDisplaySettings.showAudioInfoPanel, isTrue);

        await expectLater(provider.completeOnboarding(), throwsStateError);
        expect(provider.hasSeenOnboarding, isFalse);
      },
    );

    test('accent changes persist through the accent setting only', () async {
      final storage = _TrackingSettingStorage();
      final provider = _provider(music: _TestMusicService(), storage: storage);
      addTearDown(() => _disposeProvider(provider));

      await provider.setAccentIndex(1);

      expect(storage.accentWrites, <int>[1]);
      expect(storage.onboardingWrites, isEmpty);
    });

    test('failed playlist and folder writes restore durable state', () async {
      final storage = _FailingCollectionStorage();
      final provider = _provider(music: _TestMusicService(), storage: storage);
      addTearDown(() => _disposeProvider(provider));

      await expectLater(provider.createPlaylist('Unsaved'), throwsStateError);
      expect(provider.playlists, isEmpty);

      await expectLater(provider.addMusicFolder('/Music'), throwsStateError);
      expect(provider.musicFolders, isEmpty);
    });

    test('failed recent-history clearing restores durable state', () async {
      final song = _song('durable-recent');
      final storage = _FailingRecentStorage(recent: <String>[song.id]);
      final music = _TestMusicService()..enqueueScan(<BrutalSong>[song]);
      final provider = _provider(music: music, storage: storage);
      addTearDown(() => _disposeProvider(provider));
      await provider.init();

      await expectLater(provider.clearRecentlyPlayed(), throwsStateError);

      expect(provider.recentlyPlayedIds, <String>[song.id]);
      expect(provider.recentlyPlayedSongs.single.id, song.id);
    });

    test(
      'playlist mutations serialize writes and generate unique ids',
      () async {
        final storage = _ControlledPlaylistStorage();
        final provider = _provider(
          music: _TestMusicService(),
          storage: storage,
          clock: () => DateTime.utc(2026),
        );
        addTearDown(() => _disposeProvider(provider));

        final first = provider.createPlaylist('First');
        await _waitFor(() => storage.writes.length == 1);
        final second = provider.createPlaylist('Second');
        await _flushEvents();

        expect(storage.writes, hasLength(1));
        storage.firstWrite.complete();
        await Future.wait<void>(<Future<void>>[first, second]);

        expect(storage.writes, hasLength(2));
        expect(storage.writes[0].map((playlist) => playlist.name), <String>[
          'First',
        ]);
        expect(storage.writes[1].map((playlist) => playlist.name), <String>[
          'First',
          'Second',
        ]);
        expect(
          provider.playlists.map((playlist) => playlist.id).toSet(),
          hasLength(2),
        );
      },
    );

    test(
      'setting writes stay ordered and audio toggles do not lose updates',
      () async {
        final storage = _ControlledSettingsStorage();
        final provider = _provider(
          music: _TestMusicService(),
          storage: storage,
        );
        addTearDown(() => _disposeProvider(provider));

        final enableDarkMode = provider.setDarkMode(true);
        await _waitFor(() => storage.darkWrites.length == 1);
        final disableDarkMode = provider.setDarkMode(false);
        await _flushEvents();

        expect(storage.darkWrites, <bool>[true]);
        storage.firstDarkWrite.complete();
        await Future.wait<void>(<Future<void>>[
          enableDarkMode,
          disableDarkMode,
        ]);
        expect(storage.darkWrites, <bool>[true, false]);
        expect(provider.isDarkMode, isFalse);

        await Future.wait<void>(<Future<void>>[
          provider.setShowAudioInfoPanel(false),
          provider.setShowHiResBadge(false),
        ]);
        expect(provider.audioDisplaySettings.showAudioInfoPanel, isFalse);
        expect(provider.audioDisplaySettings.showHiResBadge, isFalse);
        expect(storage.audioWrites.last.showAudioInfoPanel, isFalse);
        expect(storage.audioWrites.last.showHiResBadge, isFalse);
      },
    );
  });

  group('backup and restore', () {
    test(
      'backup waits for prior mutations and rejects overlapping edits',
      () async {
        final storage = _ControlledSettingsStorage();
        final backup = _MemoryBackupService();
        final provider = _provider(
          music: _TestMusicService(),
          storage: storage,
          backup: backup,
        );
        addTearDown(() => _disposeProvider(provider));

        final settingWrite = provider.setDarkMode(true);
        await _waitFor(() => storage.darkWrites.length == 1);
        final export = provider.exportBackup();
        await _flushEvents();

        expect(provider.isBackupBusy, isTrue);
        expect(backup.exportedPayload, isNull);
        await expectLater(provider.setAccentIndex(1), throwsStateError);

        storage.firstDarkWrite.complete();
        await settingWrite;
        expect(await export, 'memory://export');
        expect(backup.exportedPayload?.settings.isDarkMode, isTrue);
        expect(provider.isBackupBusy, isFalse);
      },
    );

    test(
      'exports current playlists, history, stats, songs, and settings',
      () async {
        final song = _song('backed-up');
        final statsOnlySong = _song(
          'stats-only',
        ).copyWith(imageUrl: 'file:///private/cover.jpg');
        final stats = SongListeningStats(
          playCount: 4,
          completedCount: 3,
          totalListenedDuration: const Duration(minutes: 12),
          firstSeenAt: DateTime.utc(2025),
          lastPlayedAt: DateTime.utc(2026),
        );
        final storage = _MemoryStorage(
          favorites: <String>{song.id},
          recent: <String>[song.id],
          playlists: <PlaylistModel>[
            PlaylistModel(
              id: 'backup-list',
              name: 'Backup list',
              songIds: <String>[song.id],
              createdAt: DateTime.utc(2026),
            ),
          ],
          listeningStats: <String, SongListeningStats>{
            song.id: stats,
            statsOnlySong.id: stats,
            'orphaned-stat': stats,
          },
        );
        final backup = _MemoryBackupService();
        final music = _TestMusicService()
          ..enqueueScan(<BrutalSong>[song, statsOnlySong]);
        final provider = _provider(
          music: music,
          storage: storage,
          backup: backup,
        );
        addTearDown(() => _disposeProvider(provider));
        await provider.init();
        await provider.setCrossfadeDuration(const Duration(seconds: 4));

        expect(await provider.exportBackup(), 'memory://export');

        final payload = backup.exportedPayload!;
        expect(payload.favoriteIds, <String>{song.id});
        expect(payload.recentlyPlayedIds, <String>[song.id]);
        expect(payload.playlists.single.name, 'Backup list');
        expect(payload.savedSongs[song.id]?.title, song.title);
        expect(
          payload.savedSongs[statsOnlySong.id]?.title,
          statsOnlySong.title,
        );
        expect(payload.savedSongs[statsOnlySong.id]?.imageUrl, isEmpty);
        expect(payload.listeningStats[song.id]?.playCount, 4);
        expect(payload.listeningStats, isNot(contains('orphaned-stat')));
        expect(payload.settings.crossfadeDuration, const Duration(seconds: 4));
        expect(provider.isBackupBusy, isFalse);
      },
    );

    test(
      'restore replaces live state only after persistence succeeds',
      () async {
        final oldSong = _song('old');
        final restoredSong = _song('restored');
        final storage = _TrackingBackupStorage(favorites: <String>{oldSong.id});
        final backup = _MemoryBackupService(
          importedPayload: _payload(restoredSong),
        );
        final music = _TestMusicService()
          ..enqueueScan(<BrutalSong>[oldSong])
          ..enqueueScan(<BrutalSong>[restoredSong]);
        final provider = _provider(
          music: music,
          storage: storage,
          backup: backup,
        );
        addTearDown(() => _disposeProvider(provider));
        await provider.init();

        expect(await provider.restoreBackup(), isTrue);

        expect(provider.favoriteIds, <String>{restoredSong.id});
        expect(provider.playlists.single.name, 'Imported');
        expect(provider.listeningStatsFor(restoredSong.id)?.playCount, 2);
        expect(provider.isDarkMode, isTrue);
        expect(provider.crossfadeDuration, const Duration(seconds: 6));
        expect(storage.backupWrites, hasLength(1));
        expect(storage.journalStageCalls, 1);
        expect(storage.journalClearCalls, 1);
        expect(storage.journalPending, isFalse);
        expect(storage.stagedPayloads.single.favoriteIds, <String>{oldSong.id});
        expect(provider.isBackupBusy, isFalse);
      },
    );

    test(
      'failed persistence rolls back and leaves live state unchanged',
      () async {
        final oldSong = _song('old');
        final restoredSong = _song('restored');
        final storage = _TrackingBackupStorage(
          favorites: <String>{oldSong.id},
          failNextBackupWrite: true,
        );
        final backup = _MemoryBackupService(
          importedPayload: _payload(restoredSong),
        );
        final music = _TestMusicService()..enqueueScan(<BrutalSong>[oldSong]);
        final provider = _provider(
          music: music,
          storage: storage,
          backup: backup,
        );
        addTearDown(() => _disposeProvider(provider));
        await provider.init();

        await expectLater(provider.restoreBackup(), throwsStateError);

        expect(provider.favoriteIds, <String>{oldSong.id});
        expect(provider.playlists, isEmpty);
        expect(storage.backupWrites, hasLength(2));
        expect(storage.backupWrites.last.favoriteIds, <String>{oldSong.id});
        expect(storage.journalStageCalls, 1);
        expect(storage.journalClearCalls, 1);
        expect(storage.journalPending, isFalse);
        expect(provider.isBackupBusy, isFalse);
      },
    );

    test('failed restore and rollback retain the recovery journal', () async {
      final oldSong = _song('old');
      final restoredSong = _song('restored');
      final storage = _TrackingBackupStorage(
        favorites: <String>{oldSong.id},
        failBackupWriteNumbers: const <int>{1, 2},
      );
      final music = _TestMusicService()..enqueueScan(<BrutalSong>[oldSong]);
      final provider = _provider(
        music: music,
        storage: storage,
        backup: _MemoryBackupService(importedPayload: _payload(restoredSong)),
      );
      addTearDown(() => _disposeProvider(provider));
      await provider.init();

      await expectLater(
        provider.restoreBackup(),
        throwsA(isA<BackupRestoreException>()),
      );

      expect(storage.backupWrites, hasLength(2));
      expect(storage.journalStageCalls, 1);
      expect(storage.journalClearCalls, 0);
      expect(storage.journalPending, isTrue);
      expect(provider.favoriteIds, <String>{oldSong.id});
      expect(provider.isBackupBusy, isFalse);
    });

    test(
      'restore reconciles reindexed local songs by unique metadata',
      () async {
        final oldSong = _song('old-library-song');
        final importedSong = _songWithIdentity(
          id: 'old-media-store-id',
          data: '/old/device/Music/track.mp3',
        );
        final reindexedSong = _songWithIdentity(
          id: 'new-media-store-id',
          data: '/new/device/Music/track.mp3',
        );
        final storage = _TrackingBackupStorage();
        final backup = _MemoryBackupService(
          importedPayload: _payload(importedSong),
        );
        final music = _TestMusicService()
          ..enqueueScan(<BrutalSong>[oldSong])
          ..enqueueScan(<BrutalSong>[reindexedSong]);
        final provider = _provider(
          music: music,
          storage: storage,
          backup: backup,
        );
        addTearDown(() => _disposeProvider(provider));
        await provider.init();

        await provider.restoreBackup();

        expect(provider.favoriteIds, <String>{reindexedSong.id});
        expect(provider.playlists.single.songIds, <String>[reindexedSong.id]);
        expect(provider.listeningStatsFor(importedSong.id), isNull);
        expect(provider.listeningStatsFor(reindexedSong.id)?.playCount, 2);
      },
    );

    test('ambiguous imported metadata is never merged into one song', () async {
      final firstImported = _songWithIdentity(
        id: 'old-one',
        data: '/old/one/track.mp3',
      );
      final secondImported = _songWithIdentity(
        id: 'old-two',
        data: '/old/two/track.mp3',
      );
      final reindexedSong = _songWithIdentity(
        id: 'new-id',
        data: '/new/device/track.mp3',
      );
      final base = _payload(firstImported);
      final imported = AppBackupPayload(
        favoriteIds: <String>{firstImported.id, secondImported.id},
        recentlyPlayedIds: const <String>[],
        playlists: const <PlaylistModel>[],
        savedSongs: <String, BrutalSong>{
          firstImported.id: firstImported,
          secondImported.id: secondImported,
        },
        listeningStats: <String, SongListeningStats>{
          firstImported.id: base.listeningStats[firstImported.id]!,
          secondImported.id: base.listeningStats[firstImported.id]!,
        },
        settings: base.settings,
      );
      final music = _TestMusicService()
        ..enqueueScan(<BrutalSong>[])
        ..enqueueScan(<BrutalSong>[reindexedSong]);
      final provider = _provider(
        music: music,
        storage: _TrackingBackupStorage(),
        backup: _MemoryBackupService(importedPayload: imported),
      );
      addTearDown(() => _disposeProvider(provider));
      await provider.init();

      expect(await provider.restoreBackup(), isTrue);

      expect(provider.favoriteIds, <String>{
        firstImported.id,
        secondImported.id,
      });
      expect(provider.listeningStatsFor(reindexedSong.id)?.playCount, 0);
      expect(provider.listeningStatsFor(firstImported.id)?.playCount, 2);
      expect(provider.listeningStatsFor(secondImported.id)?.playCount, 2);
    });

    test('failed reindex persistence rolls the whole restore back', () async {
      final originalSong = _song('original');
      final importedSong = _songWithIdentity(
        id: 'old-media-store-id',
        data: '/old/device/Music/track.mp3',
      );
      final reindexedSong = _songWithIdentity(
        id: 'new-media-store-id',
        data: '/new/device/Music/track.mp3',
      );
      final storage = _TrackingBackupStorage(
        favorites: <String>{originalSong.id},
        failBackupWriteNumber: 2,
      );
      final backup = _MemoryBackupService(
        importedPayload: _payload(importedSong),
      );
      final music = _TestMusicService()
        ..enqueueScan(<BrutalSong>[originalSong])
        ..enqueueScan(<BrutalSong>[reindexedSong])
        ..enqueueScan(<BrutalSong>[originalSong]);
      final provider = _provider(
        music: music,
        storage: storage,
        backup: backup,
      );
      addTearDown(() => _disposeProvider(provider));
      await provider.init();

      await expectLater(provider.restoreBackup(), throwsStateError);

      expect(provider.favoriteIds, <String>{originalSong.id});
      expect(provider.listeningStatsFor(importedSong.id), isNull);
      expect(provider.listeningStatsFor(reindexedSong.id), isNull);
      expect(storage.backupWrites, hasLength(3));
      expect(storage.backupWrites.last.favoriteIds, <String>{originalSong.id});
      expect(provider.crossfadeDuration, Duration.zero);
      expect(provider.isBackupBusy, isFalse);
    });

    test('restore cannot reintroduce retired online sources', () async {
      final retiredSong = _song('au:retired');
      final storage = _TrackingBackupStorage();
      final music = _TestMusicService()..enqueueScan(<BrutalSong>[]);
      final provider = _provider(
        music: music,
        storage: storage,
        backup: _MemoryBackupService(importedPayload: _payload(retiredSong)),
      );
      addTearDown(() => _disposeProvider(provider));
      await provider.init();

      expect(await provider.restoreBackup(), isTrue);

      expect(provider.favoriteIds, isEmpty);
      expect(provider.recentlyPlayedSongs, isEmpty);
      expect(provider.playlists.single.songIds, isEmpty);
      expect(provider.listeningStatsFor(retiredSong.id), isNull);
    });
  });

  group('listening statistics and smart playlists', () {
    test('recently added uses the library source timestamp', () async {
      final older = _song('older-added', dateAdded: DateTime.utc(2024, 1, 1));
      final newer = _song('newer-added', dateAdded: DateTime.utc(2026, 1, 1));
      final music = _TestMusicService()
        ..enqueueScan(<BrutalSong>[older, newer]);
      final provider = _provider(music: music, storage: _MemoryStorage());
      addTearDown(() => _disposeProvider(provider));

      await provider.init();

      expect(provider.recentlyAddedSongs.map((song) => song.id), <String>[
        newer.id,
        older.id,
      ]);
      expect(
        provider.listeningStatsFor(older.id)?.firstSeenAt,
        older.dateAdded,
      );
    });

    test('rescans seed new songs without dropping missing history', () async {
      var now = DateTime.utc(2026, 7, 1);
      final returningStats = SongListeningStats(
        playCount: 5,
        completedCount: 3,
        totalListenedDuration: const Duration(minutes: 20),
        firstSeenAt: DateTime.utc(2025),
        lastPlayedAt: DateTime.utc(2026, 6),
      );
      final missingStats = SongListeningStats(
        playCount: 2,
        completedCount: 1,
        totalListenedDuration: const Duration(minutes: 7),
        firstSeenAt: DateTime.utc(2024),
      );
      final storage = _MemoryStorage(
        listeningStats: <String, SongListeningStats>{
          'returning': returningStats,
          'missing': missingStats,
        },
      );
      final music = _TestMusicService()
        ..enqueueScan(<BrutalSong>[
          _folderSong('returning', r'C:\Music\Rock\returning.mp3'),
          _folderSong('new', r'C:\Music\Jazz\new.mp3'),
        ]);
      final provider = _provider(
        music: music,
        storage: storage,
        clock: () => now,
      );
      addTearDown(() => _disposeProvider(provider));

      await provider.init();

      expect(provider.listeningStatsFor('returning'), returningStats);
      expect(provider.listeningStatsFor('missing'), missingStats);
      expect(provider.listeningStatsFor('new')?.firstSeenAt, now);

      now = DateTime.utc(2026, 7, 2);
      music.enqueueScan(<BrutalSong>[
        _folderSong('returning', r'C:\Music\Rock\returning.mp3'),
        _folderSong('later', r'C:\Music\Rock\later.mp3'),
      ]);
      await provider.rescanLibrary();

      expect(provider.listeningStatsFor('missing'), missingStats);
      expect(
        provider.listeningStatsFor('new')?.firstSeenAt,
        DateTime.utc(2026, 7, 1),
      );
      expect(provider.listeningStatsFor('later')?.firstSeenAt, now);
      expect(
        provider
            .smartPlaylistSongs(const SmartPlaylistQuery.recentlyAdded())
            .map((song) => song.id),
        <String>['later', 'returning'],
      );
      expect(
        provider
            .smartPlaylistSongs(const SmartPlaylistQuery.mostPlayed())
            .map((song) => song.id),
        <String>['returning'],
      );
      expect(
        provider
            .smartPlaylistSongs(const SmartPlaylistQuery.neverPlayed())
            .map((song) => song.id),
        <String>['later'],
      );
      expect(provider.smartPlaylistFolders, <String>['C:/Music/Rock']);
      final cachedFolderSongs = provider.songsInFolder('c:/music/rock');
      expect(cachedFolderSongs.map((song) => song.id), <String>[
        'later',
        'returning',
      ]);
      expect(
        identical(provider.songsInFolder('c:/music/rock'), cachedFolderSongs),
        isTrue,
      );

      await provider.flushListeningStats();
      expect(storage.lastSavedListeningStats.keys, contains('missing'));
      expect(storage.lastSavedListeningStats.keys, contains('new'));
    });

    test('manual events are throttled and support typed restore', () async {
      final storage = _MemoryStorage();
      final now = DateTime.utc(2026, 7, 3);
      final provider = _provider(
        music: _TestMusicService(),
        storage: storage,
        clock: () => now,
        listeningStatsPersistenceInterval: Duration.zero,
      );
      addTearDown(() => _disposeProvider(provider));

      for (var index = 0; index < 100; index++) {
        provider.recordListeningDuration(
          'song',
          const Duration(milliseconds: 100),
        );
      }
      provider.recordQualifiedPlay(
        'song',
        listenedDuration: const Duration(seconds: 20),
        completed: true,
      );
      await _waitFor(() => storage.listeningStatsSaveCalls == 1);

      final stats = provider.listeningStatsFor('song');
      expect(stats?.playCount, 1);
      expect(stats?.completedCount, 1);
      expect(stats?.totalListenedDuration, const Duration(seconds: 30));
      expect(stats?.firstSeenAt, now);
      expect(storage.listeningStatsSaveCalls, 1);
      expect(
        () => provider.listeningStatsBySongId.remove('song'),
        throwsUnsupportedError,
      );

      final restored = SongListeningStats(
        playCount: 9,
        completedCount: 8,
        totalListenedDuration: const Duration(hours: 4),
        firstSeenAt: DateTime.utc(2020),
      );
      await provider.restoreListeningStats(<String, SongListeningStats>{
        'restored': restored,
      }, merge: false);

      expect(provider.listeningStatsBySongId, <String, SongListeningStats>{
        'restored': restored,
      });
      expect(storage.listeningStatsSaveCalls, 2);
    });

    test('media catalog revision ignores unrelated provider changes', () async {
      final song = _folderSong('catalog', r'C:\Music\catalog.mp3');
      final music = _TestMusicService()..enqueueScan(<BrutalSong>[song]);
      final provider = _provider(music: music, storage: _MemoryStorage());
      addTearDown(() => _disposeProvider(provider));
      await provider.init();
      final initialRevision = provider.mediaCatalogRevision;
      final cachedRecentlyAdded = provider.recentlyAddedSongs;

      provider.setSearchQuery('catalog');
      provider.setSelectedTab(2);
      expect(provider.mediaCatalogRevision, initialRevision);
      expect(
        identical(provider.recentlyAddedSongs, cachedRecentlyAdded),
        isTrue,
      );

      music.enqueueScan(<BrutalSong>[
        _folderSong('catalog', r'C:\Music\catalog.mp3'),
      ]);
      await provider.rescanLibrary();
      expect(provider.mediaCatalogRevision, initialRevision);

      provider.recordListeningDuration(song.id, const Duration(seconds: 1));
      expect(provider.mediaCatalogRevision, initialRevision);
      expect(
        identical(provider.recentlyAddedSongs, cachedRecentlyAdded),
        isTrue,
      );

      provider.recordQualifiedPlay(song.id);
      expect(provider.mediaCatalogRevision, initialRevision + 1);

      await provider.toggleFavorite(song);
      expect(provider.mediaCatalogRevision, initialRevision + 2);
    });

    test(
      'playback tracking ignores seeks and counts one play and completion per session',
      () async {
        var now = DateTime.utc(2026, 7, 4);
        final song = _song('tracked');
        final music = _TestMusicService()..enqueueScan(<BrutalSong>[song]);
        final provider = _provider(
          music: music,
          storage: _MemoryStorage(),
          clock: () => now,
        );
        addTearDown(() => _disposeProvider(provider));
        await provider.init();

        await provider.playSong(song, queue: <BrutalSong>[song]);
        await _flushEvents();
        await provider.seek(const Duration(seconds: 179));
        await _flushEvents();
        now = now.add(const Duration(seconds: 1));
        music.deck.emitPosition(const Duration(seconds: 180));
        await _flushEvents();

        expect(provider.listeningStatsFor(song.id)?.playCount, 0);
        expect(provider.listeningStatsFor(song.id)?.completedCount, 0);
        expect(
          provider.listeningStatsFor(song.id)?.totalListenedDuration,
          const Duration(seconds: 1),
        );

        await provider.playSong(song, queue: <BrutalSong>[song]);
        await _flushEvents();
        now = now.add(const Duration(seconds: 10));
        music.deck.emitPosition(const Duration(seconds: 10));
        await _flushEvents();
        now = now.add(const Duration(seconds: 10));
        music.deck.emitPosition(const Duration(seconds: 20));
        await _flushEvents();
        now = now.add(const Duration(seconds: 11));
        music.deck.emitPosition(const Duration(seconds: 31));
        await _flushEvents();

        await provider.seek(const Duration(seconds: 120));
        await _flushEvents();
        now = now.add(const Duration(seconds: 1));
        music.deck.emitPosition(const Duration(seconds: 121));
        await _flushEvents();
        now = now.add(const Duration(seconds: 58));
        music.deck.emitPosition(const Duration(seconds: 179));
        await _flushEvents();
        now = now.add(const Duration(seconds: 1));
        music.deck.emitPosition(const Duration(seconds: 180));
        await _flushEvents();

        expect(provider.listeningStatsFor(song.id)?.playCount, 1);
        expect(provider.listeningStatsFor(song.id)?.completedCount, 1);
        expect(
          provider.listeningStatsFor(song.id)?.totalListenedDuration,
          const Duration(seconds: 92),
        );

        await provider.playSong(song, queue: <BrutalSong>[song]);
        await _flushEvents();
        now = now.add(const Duration(seconds: 30));
        music.deck.emitPosition(const Duration(seconds: 30));
        await _flushEvents();

        expect(provider.listeningStatsFor(song.id)?.playCount, 2);
        expect(provider.listeningStatsFor(song.id)?.completedCount, 1);
      },
    );

    test(
      'duplicate queue entries start independent listening sessions',
      () async {
        var now = DateTime.utc(2026, 7, 5);
        final song = _song('duplicate-session');
        final music = _TestMusicService()..enqueueScan(<BrutalSong>[song]);
        final provider = _provider(
          music: music,
          storage: _MemoryStorage(),
          clock: () => now,
        );
        addTearDown(() => _disposeProvider(provider));
        await provider.init();

        await provider.playSong(song, queue: <BrutalSong>[song, song]);
        await _flushEvents();
        now = now.add(const Duration(seconds: 20));
        music.deck.emitPosition(const Duration(seconds: 20));
        await _flushEvents();

        // This mirrors a MediaSession/Android Auto queue jump, which operates
        // on the shared MusicService rather than through the provider method.
        await music.seekToQueueIndex(1);
        await _flushEvents();
        music.deck.emitPosition(Duration.zero);
        await _flushEvents();
        now = now.add(const Duration(seconds: 15));
        music.deck.emitPosition(const Duration(seconds: 15));
        await _flushEvents();

        final stats = provider.listeningStatsFor(song.id);
        expect(stats?.playCount, 0);
        expect(stats?.completedCount, 0);
        expect(stats?.totalListenedDuration, const Duration(seconds: 35));
      },
    );

    test('queue edits preserve the active listening qualification', () async {
      var now = DateTime.utc(2026, 7, 5);
      final song = _song('edited-session');
      final music = _TestMusicService()..enqueueScan(<BrutalSong>[song]);
      final provider = _provider(
        music: music,
        storage: _MemoryStorage(),
        clock: () => now,
      );
      addTearDown(() => _disposeProvider(provider));
      await provider.init();
      await provider.playSong(song, queue: <BrutalSong>[song]);
      await _flushEvents();

      now = now.add(const Duration(seconds: 20));
      music.deck.emitPosition(const Duration(seconds: 20));
      await _flushEvents();

      await music.insertQueueItem(0, _song('inserted'));
      await _flushEvents();
      now = now.add(const Duration(seconds: 10));
      music.deck.emitPosition(const Duration(seconds: 30));
      await _flushEvents();

      final stats = provider.listeningStatsFor(song.id);
      expect(stats?.playCount, 1);
      expect(stats?.totalListenedDuration, const Duration(seconds: 30));
    });

    test('crossfade lead-in is attributed to the incoming song', () async {
      final first = _song('crossfade-first');
      final second = _song('crossfade-second');
      final music = _TestMusicService()
        ..enqueueScan(<BrutalSong>[first, second]);
      final provider = _provider(music: music, storage: _MemoryStorage());
      addTearDown(() => _disposeProvider(provider));
      await provider.init();
      await provider.setCrossfadeDuration(const Duration(seconds: 8));
      await provider.playSong(first, queue: <BrutalSong>[first, second]);
      await _flushEvents(6);

      music.deck.emitPosition(const Duration(seconds: 172));
      await _flushEvents(6);
      music.standbyDeck.emitPosition(const Duration(seconds: 6));
      music.deck.emitPosition(const Duration(minutes: 3));
      await _flushEvents(12);

      expect(provider.currentSong?.id, second.id);
      expect(
        provider.listeningStatsFor(second.id)?.totalListenedDuration,
        const Duration(seconds: 6),
      );
    });

    test('MediaSession seeks are not counted as listening time', () async {
      var now = DateTime.utc(2026, 7, 6);
      final song = _song('external-seek');
      final music = _TestMusicService()..enqueueScan(<BrutalSong>[song]);
      final provider = _provider(
        music: music,
        storage: _MemoryStorage(),
        clock: () => now,
      );
      addTearDown(() => _disposeProvider(provider));
      await provider.init();
      await provider.playSong(song, queue: <BrutalSong>[song]);
      await _flushEvents();

      now = now.add(const Duration(seconds: 1));
      music.deck.emitPosition(const Duration(seconds: 1));
      await _flushEvents();

      // Android Auto and notification clients seek on the shared service.
      await music.seek(const Duration(seconds: 4));
      await _flushEvents();
      now = now.add(const Duration(seconds: 1));
      music.deck.emitPosition(const Duration(seconds: 5));
      await _flushEvents();

      final stats = provider.listeningStatsFor(song.id);
      expect(stats?.playCount, 0);
      expect(stats?.totalListenedDuration, const Duration(seconds: 2));
    });
  });
}

MusicProvider _provider({
  required _TestMusicService music,
  required _MemoryStorage storage,
  JioSaavnService? jioSaavn,
  BackupService? backup,
  LyricsService? lyrics,
  DateTime Function()? clock,
  Duration listeningStatsPersistenceInterval = const Duration(seconds: 5),
}) => MusicProvider(
  musicService: music,
  storageService: storage,
  jioSaavnService: jioSaavn,
  backupService: backup,
  lyricsService: lyrics,
  audioInfoService: _TestAudioInfoService(),
  clock: clock,
  listeningStatsPersistenceInterval: listeningStatsPersistenceInterval,
);

Future<void> _disposeProvider(MusicProvider provider) async {
  provider.dispose();
  await Future<void>.delayed(Duration.zero);
}

Future<void> _waitFor(bool Function() condition) async {
  for (var i = 0; i < 20 && !condition(); i++) {
    await Future<void>.delayed(Duration.zero);
  }
  expect(condition(), isTrue);
}

Future<void> _flushEvents([int turns = 3]) async {
  for (var index = 0; index < turns; index++) {
    await Future<void>.delayed(Duration.zero);
  }
}

BrutalSong _song(String id, {DateTime? dateAdded}) {
  final url = 'https://example.com/$id.mp3';
  return BrutalSong(
    id: id,
    title: id,
    artist: 'Artist',
    album: 'Album',
    duration: const Duration(minutes: 3),
    uri: url,
    data: url,
    artworkId: 0,
    fileExtension: 'mp3',
    dateAdded: dateAdded,
  );
}

BrutalSong _songWithIdentity({required String id, required String data}) {
  return BrutalSong(
    id: id,
    title: 'Portable song',
    artist: 'Portable artist',
    album: 'Portable album',
    duration: const Duration(minutes: 3),
    uri: Uri.file(data).toString(),
    data: data,
    artworkId: 0,
    fileExtension: 'mp3',
  );
}

BrutalSong _folderSong(String id, String path) {
  return BrutalSong(
    id: id,
    title: id,
    artist: 'Artist',
    album: 'Album',
    duration: const Duration(minutes: 3),
    uri: Uri.file(path).toString(),
    data: path,
    artworkId: 0,
    fileExtension: 'mp3',
  );
}

BrutalSong _unresolvedOnlineSong(String id) => BrutalSong(
  id: 'js:$id',
  title: id,
  artist: 'Artist',
  album: 'Album',
  duration: const Duration(minutes: 3),
  uri: '',
  data: '',
  artworkId: 0,
  fileExtension: 'mp3',
);

BrutalSong _onlineSongAt(String id, String url) => BrutalSong(
  id: 'js:$id',
  title: id,
  artist: 'Artist',
  album: 'Album',
  duration: const Duration(minutes: 3),
  uri: url,
  data: url,
  artworkId: 0,
  fileExtension: 'mp3',
);

BrutalSong _localMissingSong(String id) => BrutalSong(
  id: id,
  title: id,
  artist: 'Artist',
  album: 'Album',
  duration: const Duration(minutes: 3),
  uri: 'file:///definitely/not/present/$id.mp3',
  data: '/definitely/not/present/$id.mp3',
  artworkId: 0,
  fileExtension: 'mp3',
);

class _TestMusicService extends MusicService {
  _TestMusicService() : this._(_TestMusicDeck(), _TestMusicDeck());

  _TestMusicService._(this.deck, this.standbyDeck)
    : super(
        deck: deck,
        crossfadeDeck: standbyDeck,
        sessionInitializer: _initializeSession,
      );

  static Future<void> _initializeSession() async {}

  final _TestMusicDeck deck;
  final _TestMusicDeck standbyDeck;
  final Queue<Future<List<BrutalSong>>> _scanResults = Queue();
  int permissionCalls = 0;
  int scanCalls = 0;

  void enqueueScan(List<BrutalSong> songs) =>
      enqueueScanFuture(Future<List<BrutalSong>>.value(songs));

  void enqueueScanFuture(Future<List<BrutalSong>> songs) {
    _scanResults.add(songs);
  }

  @override
  Future<bool> requestAudioPermission() async {
    permissionCalls++;
    return true;
  }

  @override
  Future<List<BrutalSong>> scanSongs({
    List<String> folderPaths = const <String>[],
  }) {
    scanCalls++;
    if (_scanResults.isEmpty) {
      return Future<List<BrutalSong>>.value(<BrutalSong>[]);
    }
    return _scanResults.removeFirst();
  }
}

class _TestMusicDeck implements MusicDeck {
  _TestMusicDeck();

  final StreamController<Duration> _position = StreamController.broadcast();
  final StreamController<Duration?> _duration = StreamController.broadcast();
  final StreamController<bool> _playing = StreamController.broadcast();
  final StreamController<ProcessingState> _processing =
      StreamController.broadcast();
  final StreamController<Object> _errors = StreamController.broadcast();
  final List<Uri> sourceCalls = <Uri>[];
  final Set<Uri> failingSources = <Uri>{};
  bool playingValue = false;
  ProcessingState processingValue = ProcessingState.idle;
  Duration positionValue = Duration.zero;

  @override
  Stream<Duration> get positionStream => _position.stream;
  @override
  Stream<Duration?> get durationStream => _duration.stream;
  @override
  Stream<bool> get playingStream => _playing.stream;
  @override
  Stream<ProcessingState> get processingStateStream => _processing.stream;
  @override
  Stream<Object> get errorStream => _errors.stream;
  @override
  Duration get position => positionValue;
  @override
  Duration? get duration => const Duration(minutes: 3);
  @override
  bool get playing => playingValue;
  @override
  ProcessingState get processingState => processingValue;

  @override
  Future<void> setSource(Uri uri) async {
    sourceCalls.add(uri);
    if (failingSources.contains(uri)) throw StateError('Cannot load $uri');
    positionValue = Duration.zero;
    processingValue = ProcessingState.ready;
  }

  @override
  Future<void> setVolume(double volume) async {}
  @override
  Future<void> seek(Duration position) async {
    emitPosition(position);
  }

  @override
  Future<void> play() async {
    playingValue = true;
    _playing.add(true);
  }

  @override
  Future<void> pause() async {
    playingValue = false;
    _playing.add(false);
  }

  @override
  Future<void> stop() async {
    playingValue = false;
    processingValue = ProcessingState.idle;
    _playing.add(false);
  }

  void emitPosition(Duration position) {
    positionValue = position;
    _position.add(position);
  }

  @override
  Future<void> dispose() async {
    await _position.close();
    await _duration.close();
    await _playing.close();
    await _processing.close();
    await _errors.close();
  }
}

class _TestAudioInfoService extends AudioInfoService {
  int fileInfoCalls = 0;

  @override
  Future<AudioFileInfo?> getAudioFileInfo(String source) async {
    fileInfoCalls++;
    return null;
  }

  @override
  Future<OutputDeviceInfo?> getOutputDeviceInfo() async => null;

  @override
  Future<bool> isHiResOutputSupported() async => false;

  @override
  Stream<OutputDeviceInfo?> get outputDeviceInfoStream =>
      const Stream<OutputDeviceInfo?>.empty();
}

class _ControlledJioSaavnService extends JioSaavnService {
  final Map<String, Completer<BrutalSong?>> _details =
      <String, Completer<BrutalSong?>>{};
  final List<String> detailQueries = <String>[];
  final List<String> searchQueries = <String>[];
  final List<Completer<List<BrutalSong>>> _searches =
      <Completer<List<BrutalSong>>>[];
  int searchCancellationCalls = 0;

  @override
  void cancelActiveSearch() {
    searchCancellationCalls++;
    super.cancelActiveSearch();
  }

  @override
  Future<List<BrutalSong>> searchSongs(String query) {
    searchQueries.add(query);
    final request = Completer<List<BrutalSong>>();
    _searches.add(request);
    return request.future;
  }

  @override
  Future<BrutalSong?> fetchSongById(String songId) {
    detailQueries.add(songId);
    return (_details[songId] ??= Completer<BrutalSong?>()).future;
  }

  void completeSearch(int index, List<BrutalSong> songs) {
    _searches[index].complete(songs);
  }

  void failSearch(int index, Object error) {
    _searches[index].completeError(error);
  }

  void complete(String id, BrutalSong song) {
    _details['js:$id']!.complete(song);
  }

  @override
  Future<List<BrutalSong>> fetchSongSuggestions(
    String songId, {
    int limit = 10,
  }) async => const <BrutalSong>[];
}

AppBackupPayload _payload(BrutalSong song) => AppBackupPayload(
  favoriteIds: <String>{song.id},
  recentlyPlayedIds: <String>[song.id],
  playlists: <PlaylistModel>[
    PlaylistModel(
      id: 'imported',
      name: 'Imported',
      songIds: <String>[song.id],
      createdAt: DateTime.utc(2026),
    ),
  ],
  savedSongs: <String, BrutalSong>{song.id: song},
  listeningStats: <String, SongListeningStats>{
    song.id: SongListeningStats(
      playCount: 2,
      completedCount: 1,
      totalListenedDuration: const Duration(minutes: 6),
      firstSeenAt: DateTime.utc(2025),
      lastPlayedAt: DateTime.utc(2026),
    ),
  },
  settings: BackupSettings(
    isDarkMode: true,
    accentIndex: 1,
    shuffleDefault: true,
    musicFolders: const <String>[],
    audioDisplaySettings: const AudioDisplaySettings(showSongListBadges: true),
    hasSeenOnboarding: true,
    crossfadeDuration: const Duration(seconds: 6),
  ),
);

class _MemoryBackupService extends BackupService {
  _MemoryBackupService({this.importedPayload});

  final AppBackupPayload? importedPayload;
  AppBackupPayload? exportedPayload;

  @override
  Future<String?> exportPayload(
    AppBackupPayload payload, {
    DateTime? createdAt,
  }) async {
    exportedPayload = payload;
    return 'memory://export';
  }

  @override
  Future<AppBackupPayload?> importPayload() async => importedPayload;
}

class _TrackingBackupStorage extends _MemoryStorage {
  _TrackingBackupStorage({
    super.favorites,
    this.failNextBackupWrite = false,
    this.failBackupWriteNumber,
    this.failBackupWriteNumbers = const <int>{},
  });

  bool failNextBackupWrite;
  final int? failBackupWriteNumber;
  final Set<int> failBackupWriteNumbers;
  final List<AppBackupPayload> backupWrites = <AppBackupPayload>[];
  final List<AppBackupPayload> stagedPayloads = <AppBackupPayload>[];
  int journalStageCalls = 0;
  int journalClearCalls = 0;
  bool journalPending = false;

  @override
  Future<void> stageBackupRestore(AppBackupPayload previousPayload) async {
    journalStageCalls++;
    if (journalPending) throw StateError('simulated pending restore journal');
    stagedPayloads.add(previousPayload);
    journalPending = true;
  }

  @override
  Future<void> clearBackupRestoreJournal() async {
    journalClearCalls++;
    journalPending = false;
  }

  @override
  Future<void> saveBackupPayload(AppBackupPayload payload) async {
    backupWrites.add(payload);
    if (failNextBackupWrite ||
        backupWrites.length == failBackupWriteNumber ||
        failBackupWriteNumbers.contains(backupWrites.length)) {
      failNextBackupWrite = false;
      throw StateError('simulated backup persistence failure');
    }
  }
}

class _ControlledPersistenceStorage extends _MemoryStorage {
  _ControlledPersistenceStorage({
    bool blockFirstRecent = false,
    bool blockFirstSnapshot = false,
    this.failRecent = false,
    this.failSnapshot = false,
    this.failClear = false,
  }) : firstRecentWrite = blockFirstRecent ? Completer<void>() : null,
       firstSnapshotWrite = blockFirstSnapshot ? Completer<void>() : null;

  final Completer<void>? firstRecentWrite;
  final Completer<void>? firstSnapshotWrite;
  final bool failRecent;
  final bool failSnapshot;
  final bool failClear;
  final List<List<String>> recentWrites = <List<String>>[];
  final List<PlaybackSnapshot> snapshotWrites = <PlaybackSnapshot>[];
  final List<String> queueSnapshotWriteTokens = <String>[];
  final List<String> indexSnapshotWriteTokens = <String>[];
  List<BrutalSong> _lastSnapshotQueue = const <BrutalSong>[];
  int queueSnapshotWriteCalls = 0;
  int indexSnapshotWriteCalls = 0;
  int clearSnapshotCalls = 0;

  @override
  Future<void> saveRecentlyPlayed(List<String> ids) async {
    recentWrites.add(List<String>.of(ids));
    if (failRecent) throw StateError('recent write failed');
    if (recentWrites.length == 1 && firstRecentWrite != null) {
      await firstRecentWrite!.future;
    }
  }

  @override
  Future<String> savePlaybackQueueSnapshot(
    PlaybackSnapshot snapshot, {
    required int queueRevision,
  }) async {
    queueSnapshotWriteCalls++;
    final queueWriteToken = 'snapshot-token-$queueSnapshotWriteCalls';
    queueSnapshotWriteTokens.add(queueWriteToken);
    _lastSnapshotQueue = List<BrutalSong>.of(snapshot.queue);
    snapshotWrites.add(
      PlaybackSnapshot(
        queue: List<BrutalSong>.of(snapshot.queue),
        currentIndex: snapshot.currentIndex,
      ),
    );
    if (failSnapshot) throw StateError('snapshot write failed');
    if (snapshotWrites.length == 1 && firstSnapshotWrite != null) {
      await firstSnapshotWrite!.future;
    }
    return queueWriteToken;
  }

  @override
  Future<void> savePlaybackSnapshotIndex({
    required int currentIndex,
    required int queueRevision,
    required String queueWriteToken,
  }) async {
    indexSnapshotWriteCalls++;
    indexSnapshotWriteTokens.add(queueWriteToken);
    snapshotWrites.add(
      PlaybackSnapshot(
        queue: List<BrutalSong>.of(_lastSnapshotQueue),
        currentIndex: currentIndex,
      ),
    );
    if (failSnapshot) throw StateError('snapshot index write failed');
  }

  @override
  Future<void> clearPlaybackSnapshot() async {
    clearSnapshotCalls++;
    if (failClear) throw StateError('snapshot clear failed');
  }
}

class _FailingPurgeStorage extends _MemoryStorage {
  @override
  Future<Map<String, BrutalSong>> loadSavedSongs() async =>
      <String, BrutalSong>{'au:retired': _song('au:retired')};

  @override
  Future<void> saveSavedSongs(Map<String, BrutalSong> songs) async {
    throw StateError('purge write failed');
  }
}

class _FailingOptimisticStorage extends _MemoryStorage {
  Never _fail() => throw StateError('setting write failed');

  @override
  Future<void> saveFavorites(Set<String> ids) async => _fail();
  @override
  Future<void> saveDarkMode(bool value) async => _fail();
  @override
  Future<void> saveAccentIndex(int value) async => _fail();
  @override
  Future<void> saveShuffleDefault(bool value) async => _fail();
  @override
  Future<void> saveAudioDisplaySettings(AudioDisplaySettings settings) async =>
      _fail();
  @override
  Future<void> saveHasSeenOnboarding(bool value) async => _fail();
}

class _FailingCollectionStorage extends _MemoryStorage {
  @override
  Future<void> savePlaylists(List<PlaylistModel> playlists) async {
    throw StateError('playlist write failed');
  }

  @override
  Future<void> saveMusicFolders(List<String> paths) async {
    throw StateError('folder write failed');
  }
}

class _FailingRecentStorage extends _MemoryStorage {
  _FailingRecentStorage({required super.recent});

  @override
  Future<void> saveRecentlyPlayed(List<String> ids) async {
    throw StateError('recent write failed');
  }
}

class _ControlledPlaylistStorage extends _MemoryStorage {
  final Completer<void> firstWrite = Completer<void>();
  final List<List<PlaylistModel>> writes = <List<PlaylistModel>>[];

  @override
  Future<void> savePlaylists(List<PlaylistModel> playlists) async {
    writes.add(List<PlaylistModel>.of(playlists));
    if (writes.length == 1) await firstWrite.future;
  }
}

class _ControlledSettingsStorage extends _MemoryStorage {
  final Completer<void> firstDarkWrite = Completer<void>();
  final List<bool> darkWrites = <bool>[];
  final List<AudioDisplaySettings> audioWrites = <AudioDisplaySettings>[];

  @override
  Future<void> saveDarkMode(bool value) async {
    darkWrites.add(value);
    if (darkWrites.length == 1) await firstDarkWrite.future;
  }

  @override
  Future<void> saveAudioDisplaySettings(AudioDisplaySettings settings) async {
    audioWrites.add(settings);
  }
}

class _CountingLyricsService extends LyricsService {
  int loadCalls = 0;

  @override
  Future<LyricsDocument?> loadLyrics(BrutalSong song) async {
    loadCalls++;
    return LyricsDocument(
      lines: <LyricsLine>[LyricsLine(text: song.title)],
      source: 'test',
      isSynced: false,
    );
  }
}

class _TrackingSettingStorage extends _MemoryStorage {
  final List<int> accentWrites = <int>[];
  final List<bool> onboardingWrites = <bool>[];

  @override
  Future<void> saveAccentIndex(int value) async {
    accentWrites.add(value);
  }

  @override
  Future<void> saveHasSeenOnboarding(bool value) async {
    onboardingWrites.add(value);
  }
}

class _MemoryStorage extends StorageService {
  _MemoryStorage({
    this.failFirstFavoritesLoad = false,
    this.failSavedSongWrites = false,
    Set<String>? favorites,
    List<String>? recent,
    List<PlaylistModel>? playlists,
    Map<String, BrutalSong>? savedSongs,
    List<String>? musicFolders,
    Map<String, SongListeningStats>? listeningStats,
    this.playbackSnapshot,
  }) : favorites = favorites ?? <String>{},
       recent = recent ?? <String>[],
       playlists = playlists ?? <PlaylistModel>[],
       savedSongs = savedSongs ?? <String, BrutalSong>{},
       musicFolders = musicFolders ?? <String>[],
       listeningStats = listeningStats ?? <String, SongListeningStats>{};

  final bool failFirstFavoritesLoad;
  final bool failSavedSongWrites;
  final Set<String> favorites;
  final List<String> recent;
  final List<PlaylistModel> playlists;
  final Map<String, BrutalSong> savedSongs;
  final List<String> musicFolders;
  final Map<String, SongListeningStats> listeningStats;
  final PlaybackSnapshot? playbackSnapshot;
  int favoriteLoadCalls = 0;
  int savedSongLoadCalls = 0;
  int savedSongSaveCalls = 0;
  int playbackSnapshotLoadCalls = 0;
  int listeningStatsSaveCalls = 0;
  int playbackQueueSaveCalls = 0;
  final List<List<String>> folderWrites = <List<String>>[];
  Map<String, SongListeningStats> lastSavedListeningStats =
      <String, SongListeningStats>{};
  Duration crossfadeDuration = Duration.zero;

  @override
  Future<Set<String>> loadFavorites() async {
    favoriteLoadCalls++;
    if (failFirstFavoritesLoad && favoriteLoadCalls == 1) {
      throw StateError('temporary preferences failure');
    }
    return Set<String>.of(favorites);
  }

  @override
  Future<List<String>> loadRecentlyPlayed() async => List<String>.of(recent);
  @override
  Future<List<PlaylistModel>> loadPlaylists() async =>
      List<PlaylistModel>.of(playlists);
  @override
  Future<Map<String, BrutalSong>> loadSavedSongs() async {
    savedSongLoadCalls++;
    return Map<String, BrutalSong>.of(savedSongs);
  }

  @override
  Future<Map<String, SongListeningStats>> loadListeningStats() async =>
      Map<String, SongListeningStats>.of(listeningStats);
  @override
  Future<bool> loadDarkMode() async => false;
  @override
  Future<int> loadAccentIndex() async => 0;
  @override
  Future<bool> loadShuffleDefault() async => false;
  @override
  Future<Duration> loadCrossfadeDuration() async => crossfadeDuration;
  @override
  Future<List<String>> loadMusicFolders() async =>
      List<String>.of(musicFolders);
  @override
  Future<AudioDisplaySettings> loadAudioDisplaySettings() async =>
      const AudioDisplaySettings();
  @override
  Future<bool> loadHasSeenOnboarding() async => false;
  @override
  Future<PlaybackSnapshot?> loadPlaybackSnapshot() async {
    playbackSnapshotLoadCalls++;
    return playbackSnapshot;
  }

  @override
  Future<void> saveSavedSongs(Map<String, BrutalSong> songs) async {
    savedSongSaveCalls++;
    if (failSavedSongWrites) throw StateError('saved-song write failed');
    savedSongs
      ..clear()
      ..addAll(songs);
  }

  @override
  Future<void> saveListeningStats(
    Map<String, SongListeningStats> statsBySongId,
  ) async {
    listeningStatsSaveCalls++;
    lastSavedListeningStats = Map<String, SongListeningStats>.of(statsBySongId);
  }

  @override
  Future<void> saveRecentlyPlayed(List<String> ids) async {}
  @override
  Future<void> saveCrossfadeDuration(Duration value) async {
    crossfadeDuration = value;
  }

  @override
  Future<void> savePlaybackSnapshot(PlaybackSnapshot snapshot) async {}
  @override
  Future<String> savePlaybackQueueSnapshot(
    PlaybackSnapshot snapshot, {
    required int queueRevision,
  }) async => 'memory-token-${++playbackQueueSaveCalls}';
  @override
  Future<void> savePlaybackSnapshotIndex({
    required int currentIndex,
    required int queueRevision,
    required String queueWriteToken,
  }) async {}
  @override
  Future<void> clearPlaybackSnapshot() async {}
  @override
  Future<bool> recoverInterruptedBackupRestore() async => false;
  @override
  Future<void> stageBackupRestore(AppBackupPayload previousPayload) async {}
  @override
  Future<void> clearBackupRestoreJournal() async {}
  @override
  Future<void> saveFavorites(Set<String> ids) async {}
  @override
  Future<void> savePlaylists(List<PlaylistModel> playlists) async {}
  @override
  Future<void> saveMusicFolders(List<String> paths) async {
    folderWrites.add(List<String>.of(paths));
    musicFolders
      ..clear()
      ..addAll(paths);
  }
}

class _StartupRecoveryStorage extends _MemoryStorage {
  _StartupRecoveryStorage({
    required super.favorites,
    required this.failRecovery,
  });

  bool failRecovery;
  int recoveryCalls = 0;

  @override
  Future<bool> recoverInterruptedBackupRestore() async {
    recoveryCalls++;
    if (failRecovery) throw StateError('simulated recovery failure');
    return true;
  }

  @override
  Future<Set<String>> loadFavorites() async {
    if (recoveryCalls == 0 || failRecovery) {
      throw StateError('persisted state loaded before recovery');
    }
    return super.loadFavorites();
  }
}
