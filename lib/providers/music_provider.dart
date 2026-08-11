import 'dart:async';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:on_audio_query/on_audio_query.dart' as query;
import 'package:palette_generator/palette_generator.dart';

import 'package:file_picker/file_picker.dart';

import '../models/audio_display_settings.dart';
import '../models/audio_file_info.dart';
import '../models/backup_payload.dart';
import '../models/output_device_info.dart';
import '../models/playback_snapshot.dart';
import '../models/playlist_model.dart';
import '../models/smart_playlist.dart';
import '../models/song_listening_stats.dart';
import '../models/song_model.dart';
import '../services/audio_info_service.dart';
import '../services/backup_service.dart';
import '../services/jiosaavn_service.dart';
import '../services/lyrics_service.dart';
import '../services/music_service.dart';
import '../services/storage_service.dart';
import '../theme/app_theme.dart';

enum LibraryCategory { all, favorites, recentlyPlayed, albums }

enum SearchFilter { song, artist, album, playlist }

/// Online music sources shown as tabs in the internet search screen.
enum OnlineSource { jioSaavn }

class MusicProvider extends ChangeNotifier {
  MusicProvider({
    MusicService? musicService,
    JioSaavnService? jioSaavnService,
    StorageService? storageService,
    LyricsService? lyricsService,
    AudioInfoService? audioInfoService,
    BackupService? backupService,
    SmartPlaylistEngine? smartPlaylistEngine,
    DateTime Function()? clock,
    Duration listeningStatsPersistenceInterval = const Duration(seconds: 30),
  }) : _musicService = musicService ?? MusicService(),
       _jioSaavnService = jioSaavnService ?? JioSaavnService(),
       _storageService = storageService ?? StorageService(),
       _lyricsService = lyricsService ?? LyricsService(),
       _audioInfoService = audioInfoService ?? AudioInfoService(),
       _backupService = backupService ?? BackupService(),
       _smartPlaylistEngine =
           smartPlaylistEngine ?? const SmartPlaylistEngine(),
       _clock = clock ?? DateTime.now,
       _listeningStatsPersistenceInterval = listeningStatsPersistenceInterval,
       assert(!listeningStatsPersistenceInterval.isNegative) {
    _musicService.sourceResolver = _resolvePlaybackSource;
  }

  final MusicService _musicService;
  final JioSaavnService _jioSaavnService;
  final StorageService _storageService;
  final LyricsService _lyricsService;
  final AudioInfoService _audioInfoService;
  final BackupService _backupService;
  final SmartPlaylistEngine _smartPlaylistEngine;
  final DateTime Function() _clock;
  final Duration _listeningStatsPersistenceInterval;
  final List<StreamSubscription<dynamic>> _subscriptions = [];
  final Map<String, Future<LyricsDocument?>> _lyricsRequests = {};
  final Map<String, LyricsDocument?> _lyricsCache = {};
  final Map<String, Future<AudioFileInfo?>> _audioInfoRequests = {};
  final Map<String, AudioFileInfo?> _audioInfoCache = {};
  final Map<String, Future<BrutalSong?>> _jioSaavnSourceRequests = {};
  final Map<String, BrutalSong> _savedSongsById = {};
  final Map<String, SongListeningStats> _listeningStatsBySongId = {};
  final Map<SmartPlaylistQuery, List<BrutalSong>> _smartPlaylistCache = {};
  List<String>? _smartPlaylistFoldersCache;
  Map<String, List<BrutalSong>>? _smartPlaylistFolderSongsCache;

  List<BrutalSong>? _songsView;
  List<PlaylistModel>? _playlistsView;
  Set<String>? _favoriteIdsView;
  List<String>? _recentlyPlayedIdsView;
  List<String>? _musicFoldersView;
  List<BrutalSong>? _jioSaavnSongsView;
  Map<String, SongListeningStats>? _listeningStatsView;
  List<BrutalSong>? _catalogReferencedSongsView;
  List<BrutalSong>? _favoriteSongsCache;
  List<BrutalSong>? _recentlyPlayedSongsCache;
  (LibraryCategory, String)? _visibleSongsCacheKey;
  List<BrutalSong>? _visibleSongsCache;
  (SearchFilter, String)? _searchSongResultsCacheKey;
  List<BrutalSong>? _searchSongResultsCache;
  String? _playlistSearchResultsCacheKey;
  List<PlaylistModel>? _playlistSearchResultsCache;

  Timer? _listeningStatsPersistenceTimer;
  Future<void> _listeningStatsWriteTail = Future<void>.value();
  Future<void> _recentlyPlayedMutationTail = Future<void>.value();
  Future<void> _favoriteMutationTail = Future<void>.value();
  Future<void> _playlistMutationTail = Future<void>.value();
  Future<void> _musicFolderMutationTail = Future<void>.value();
  Future<void> _settingsMutationTail = Future<void>.value();
  Future<void> _savedSongMutationTail = Future<void>.value();
  Future<void> _playbackSnapshotWriteTail = Future<void>.value();
  int? _persistedPlaybackQueueRevision;
  String? _persistedPlaybackQueueWriteToken;
  int _listeningStatsRevision = 0;
  int _playlistIdSuffix = 0;
  int _lastQueuedListeningStatsRevision = 0;
  int _persistedListeningStatsRevision = 0;
  int _mediaCatalogRevision = 0;
  String? _listeningSessionSongId;
  int? _listeningSessionPlaybackGeneration;
  Duration _lastObservedPlaybackPosition = Duration.zero;
  DateTime? _lastPlaybackPositionObservedAt;
  Duration _sessionListenedDuration = Duration.zero;
  bool _sessionPlayQualified = false;
  bool _sessionCompletionRecorded = false;
  bool _isPlaybackPlaying = false;
  bool _suspendListeningTracking = false;
  Duration? _pendingSeekPosition;

  static const int _maxAudioInfoCacheEntries = 256;
  static const int _maxLyricsCacheEntries = 16;
  static const Duration _qualifiedPlayDuration = Duration(seconds: 30);
  static const Duration _positionTickGrace = Duration(seconds: 2);
  static const Duration _minimumPositionTickAllowance = Duration(seconds: 5);

  List<BrutalSong> _songs = [];
  List<PlaylistModel> _playlists = [];
  Set<String> _favoriteIds = {};
  List<String> _recentlyPlayedIds = [];
  BrutalSong? _currentSong;
  LibraryCategory _category = LibraryCategory.all;
  String _searchQuery = '';
  SearchFilter _searchFilter = SearchFilter.song;
  bool _permissionGranted = true;
  bool _isLoading = true;
  bool _hasLoadedOnce = false;
  bool _isDarkMode = false;
  bool _shuffleDefault = false;
  List<String> _musicFolders = [];
  List<BrutalSong> _jioSaavnSongs = [];
  int _accentIndex = 0;
  int _selectedTab = 0;
  String? _errorMessage;
  String _jioSaavnQuery = '';
  String? _jioSaavnError;
  bool _isJioSaavnLoading = false;
  OnlineSource _onlineSource = OnlineSource.jioSaavn;
  String? _lastRecentId;
  bool _boundPlayer = false;
  bool _boundOutputInfo = false;
  bool _disposed = false;
  int _scanGeneration = 0;
  int _playRequestGeneration = 0;
  int _jioSaavnSearchGeneration = 0;
  bool _lastInitAttemptSucceeded = false;
  Future<void>? _initFuture;
  Future<void>? _persistedStateFuture;
  PlaybackSnapshot? _pendingPlaybackSnapshot;
  bool _hasSeenOnboarding = false;
  AudioDisplaySettings _audioDisplaySettings = const AudioDisplaySettings();
  AudioFileInfo? _currentAudioFileInfo;
  OutputDeviceInfo? _outputDeviceInfo;
  bool _hiResOutputSupported = false;
  Duration _crossfadeDuration = Duration.zero;
  bool _isBackupBusy = false;

  // --- Dynamic art colors ---
  Color? _dominantColor;
  Color? _ambientColor;
  String? _lastExtractedSongId;

  int _albumCount = 0;

  MusicService get musicService => _musicService;
  List<BrutalSong> get songs => _songsView ??= List.unmodifiable(_songs);
  List<PlaylistModel> get playlists =>
      _playlistsView ??= List.unmodifiable(_playlists);
  Set<String> get favoriteIds =>
      _favoriteIdsView ??= Set.unmodifiable(_favoriteIds);
  List<String> get recentlyPlayedIds =>
      _recentlyPlayedIdsView ??= List.unmodifiable(_recentlyPlayedIds);
  BrutalSong? get currentSong => _currentSong;
  LibraryCategory get category => _category;
  String get searchQuery => _searchQuery;
  SearchFilter get searchFilter => _searchFilter;
  bool get permissionGranted => _permissionGranted;
  bool get isLoading => _isLoading;
  bool get hasLoadedOnce => _hasLoadedOnce;
  bool get isDarkMode => _isDarkMode;
  bool get shuffleDefault => _shuffleDefault;
  List<String> get musicFolders =>
      _musicFoldersView ??= List.unmodifiable(_musicFolders);
  List<BrutalSong> get jioSaavnSongs =>
      _jioSaavnSongsView ??= List.unmodifiable(_jioSaavnSongs);
  int get accentIndex => _accentIndex;
  int get selectedTab => _selectedTab;
  String? get errorMessage => _errorMessage;
  String get jioSaavnQuery => _jioSaavnQuery;
  String? get jioSaavnError => _jioSaavnError;
  bool get isJioSaavnLoading => _isJioSaavnLoading;
  OnlineSource get onlineSource => _onlineSource;
  AudioDisplaySettings get audioDisplaySettings => _audioDisplaySettings;
  AudioFileInfo? get currentAudioFileInfo => _currentAudioFileInfo;
  OutputDeviceInfo? get outputDeviceInfo => _outputDeviceInfo;
  bool get hiResOutputSupported => _hiResOutputSupported;
  bool get hasSeenOnboarding => _hasSeenOnboarding;
  Duration get crossfadeDuration => _crossfadeDuration;
  bool get isCrossfadeAvailable => _musicService.isCrossfadeAvailable;
  bool get isBackupBusy => _isBackupBusy;
  int get mediaCatalogRevision => _mediaCatalogRevision;
  int get listeningStatsRevision => _listeningStatsRevision;
  Map<String, SongListeningStats> get listeningStatsBySongId =>
      _listeningStatsView ??= Map.unmodifiable(_listeningStatsBySongId);

  /// Stable raw catalog input. Smart collections are intentionally omitted so
  /// callers can derive them away from the UI isolate.
  List<BrutalSong> get catalogReferencedSongs =>
      _catalogReferencedSongsView ??= List.unmodifiable(_songLookup.values);

  SongListeningStats? listeningStatsFor(String songId) =>
      _listeningStatsBySongId[songId];

  List<String> get smartPlaylistFolders => _smartPlaylistFoldersCache ??=
      List<String>.unmodifiable(smartPlaylistSongsByFolder.keys);

  Map<String, List<BrutalSong>> get smartPlaylistSongsByFolder =>
      _smartPlaylistFolderSongsCache ??= _smartPlaylistEngine.songsByFolder(
        _songs,
      );

  List<BrutalSong> get recentlyAddedSongs =>
      smartPlaylistSongs(const SmartPlaylistQuery.recentlyAdded());

  List<BrutalSong> get mostPlayedSongs =>
      smartPlaylistSongs(const SmartPlaylistQuery.mostPlayed());

  List<BrutalSong> get neverPlayedSongs =>
      smartPlaylistSongs(const SmartPlaylistQuery.neverPlayed());

  List<BrutalSong> songsInFolder(String folderPath, {int? limit}) {
    return smartPlaylistSongs(
      SmartPlaylistQuery.byFolder(folderPath, limit: limit),
    );
  }

  List<BrutalSong> smartPlaylistSongs(SmartPlaylistQuery query) {
    return _smartPlaylistCache.putIfAbsent(
      query,
      () => _smartPlaylistEngine.resolve(
        query: query,
        songs: _songs,
        statsBySongId: _listeningStatsBySongId,
      ),
    );
  }

  /// Dominant color extracted from the current song's album art.
  Color? get dominantColor => _dominantColor;

  /// Secondary vibrant color for ambient glow effects.
  Color? get ambientColor => _ambientColor;

  /// Text/icon color that is guaranteed to be legible on [dominantColor].
  /// White on dark backgrounds, near-black on light ones.
  Color get playerTextColor {
    final bg = _dominantColor;
    if (bg == null) return activePalette.text;
    final lum = bg.computeLuminance();
    return lum > 0.179 ? const Color(0xFF111111) : Colors.white;
  }

  /// Vibrant accent color (progress bar, active icons, highlights).
  /// Falls back to the active palette's pink if nothing is extracted yet.
  Color get playerAccentColor => _ambientColor ?? activePalette.pink;

  BrutalPalette get activePalette =>
      AppTheme.palettes[_accentIndex.clamp(0, AppTheme.palettes.length - 1)];

  List<BrutalSong> get visibleSongs {
    final cacheKey = (_category, _searchQuery);
    if (_visibleSongsCacheKey == cacheKey) return _visibleSongsCache!;
    final base = switch (_category) {
      LibraryCategory.all => _songs,
      LibraryCategory.favorites => favoriteSongs,
      LibraryCategory.recentlyPlayed => recentlyPlayedSongs,
      LibraryCategory.albums => albumSortedSongs,
    };
    _visibleSongsCacheKey = cacheKey;
    return _visibleSongsCache = List.unmodifiable(
      base.where((song) => song.matches(_searchQuery)),
    );
  }

  List<BrutalSong> get favoriteSongs => _favoriteSongsCache ??=
      List.unmodifiable(_resolveSongsByIds(_favoriteIds));

  int get albumCount => _albumCount;

  List<BrutalSong> get recentlyPlayedSongs => _recentlyPlayedSongsCache ??=
      List.unmodifiable(_resolveSongsByIds(_recentlyPlayedIds));

  List<BrutalSong>? _cachedAlbumSortedSongs;
  List<BrutalSong> get albumSortedSongs {
    if (_cachedAlbumSortedSongs != null) return _cachedAlbumSortedSongs!;
    final copy = [..._songs];
    copy.sort((a, b) {
      final album = a.album.toLowerCase().compareTo(b.album.toLowerCase());
      if (album != 0) return album;
      return a.title.toLowerCase().compareTo(b.title.toLowerCase());
    });
    return _cachedAlbumSortedSongs = List.unmodifiable(copy);
  }

  List<BrutalSong> get searchSongResults {
    final cacheKey = (_searchFilter, _searchQuery);
    if (_searchSongResultsCacheKey == cacheKey) {
      return _searchSongResultsCache!;
    }
    _searchSongResultsCacheKey = cacheKey;
    if (_searchFilter == SearchFilter.playlist) {
      return _searchSongResultsCache = const [];
    }
    return _searchSongResultsCache = List.unmodifiable(
      _songs.where(_matchesSearchFilter),
    );
  }

  List<PlaylistModel> get playlistSearchResults {
    if (_playlistSearchResultsCacheKey == _searchQuery) {
      return _playlistSearchResultsCache!;
    }
    _playlistSearchResultsCacheKey = _searchQuery;
    final needle = _searchQuery.trim().toLowerCase();
    if (needle.isEmpty) return _playlistSearchResultsCache = const [];
    return _playlistSearchResultsCache = List.unmodifiable(
      _playlists.where(
        (playlist) => playlist.name.toLowerCase().contains(needle),
      ),
    );
  }

  Future<void> init() {
    final existing = _initFuture;
    if (existing != null) return existing;
    final future = _initInternal();
    _initFuture = future;
    unawaited(
      future.whenComplete(() {
        if (!_lastInitAttemptSucceeded && identical(_initFuture, future)) {
          _initFuture = null;
        }
      }),
    );
    return future;
  }

  Future<void> _initInternal() async {
    _lastInitAttemptSucceeded = false;
    _isLoading = true;
    _errorMessage = null;
    notifyListeners();

    try {
      await preparePersistedState();
      if (_disposed) return;
      await Future.wait([_musicService.initialize(), _primeOutputInfo()]);
      if (_disposed) return;
      await _musicService.setCrossfadeDuration(_crossfadeDuration);
      if (_disposed) return;
      _bindPlayer();
      _bindOutputInfo();
      await rescanLibrary(setLoading: false);
      if (_disposed) return;
      await _restoreSavedPlaybackSnapshot();
      if (_disposed) return;
      _hasLoadedOnce = true;
      _lastInitAttemptSucceeded = true;
    } catch (error) {
      if (!_disposed) {
        _errorMessage =
            'Could not initialize the music library: $error. Please retry.';
      }
    } finally {
      if (!_disposed) {
        _isLoading = false;
        notifyListeners();
      }
    }
  }

  /// Hydrates preferences and the saved queue without touching Android media
  /// permissions or initializing an audio output session.
  ///
  /// Android Auto calls into the media browser during a cold start, before the
  /// Flutter UI can request permission. Keeping this phase separate lets the
  /// browser publish saved favorites, playlists, and remote tracks first. A
  /// successful preparation is reused by [init]; failures remain retryable.
  Future<void> preparePersistedState() {
    final existing = _persistedStateFuture;
    if (existing != null) return existing;
    if (_disposed) {
      return Future<void>.error(
        StateError('MusicProvider has already been disposed.'),
      );
    }

    late final Future<void> tracked;
    tracked = _preparePersistedStateInternal().then<void>(
      (_) {},
      onError: (Object error, StackTrace stackTrace) {
        if (identical(_persistedStateFuture, tracked)) {
          _persistedStateFuture = null;
        }
        Error.throwWithStackTrace(error, stackTrace);
      },
    );
    _persistedStateFuture = tracked;
    return tracked;
  }

  Future<void> _preparePersistedStateInternal() async {
    // A previous process may have stopped between the individual preference
    // writes of a restore. Roll that transaction back before any persisted
    // state is read into memory.
    await _storageService.recoverInterruptedBackupRestore();
    if (_disposed) return;
    await Future.wait<void>(<Future<void>>[
      _loadLocalState(),
      _loadSavedPlaybackSnapshot(),
    ]);
    if (!_disposed) notifyListeners();
  }

  Future<void> _loadLocalState() async {
    // SharedPreferences is cached after its first acquisition. Start all
    // independent reads together so cold-start hydration is bounded by the
    // slowest decode instead of the sum of every preference round trip.
    // Future.wait attaches an error handler to every read immediately. If one
    // preference fails, later failures cannot escape as unhandled Futures.
    final loaded = await Future.wait<Object?>(<Future<Object?>>[
      _storageService.loadFavorites(),
      _storageService.loadRecentlyPlayed(),
      _storageService.loadPlaylists(),
      _storageService.loadSavedSongs(),
      _storageService.loadListeningStats(),
      _storageService.loadDarkMode(),
      _storageService.loadAccentIndex(),
      _storageService.loadShuffleDefault(),
      _storageService.loadMusicFolders(),
      _storageService.loadAudioDisplaySettings(),
      _storageService.loadHasSeenOnboarding(),
      _storageService.loadCrossfadeDuration(),
    ]);

    final favorites = loaded[0]! as Set<String>;
    if (!setEquals(_favoriteIds, favorites)) {
      _favoriteIds = favorites;
      _favoriteIdsView = null;
      _markMediaCatalogChanged();
    }
    final recentlyPlayed = loaded[1]! as List<String>;
    if (!listEquals(_recentlyPlayedIds, recentlyPlayed)) {
      _recentlyPlayedIds = recentlyPlayed;
      _recentlyPlayedIdsView = null;
      _markMediaCatalogChanged();
    }
    final playlists = loaded[2]! as List<PlaylistModel>;
    if (!_samePlaylists(_playlists, playlists)) {
      _playlists = playlists;
      _playlistsView = null;
      _markMediaCatalogChanged();
    }
    final savedSongs = loaded[3]! as Map<String, BrutalSong>;
    if (!_sameSongMaps(_savedSongsById, savedSongs)) {
      _savedSongsById
        ..clear()
        ..addAll(savedSongs);
      _cachedSongLookup = null;
      _catalogReferencedSongsView = null;
      _markMediaCatalogChanged();
    }
    final listeningStats = loaded[4]! as Map<String, SongListeningStats>;
    if (!mapEquals(_listeningStatsBySongId, listeningStats)) {
      _listeningStatsBySongId
        ..clear()
        ..addAll(listeningStats);
      _listeningStatsView = null;
      _markMediaCatalogChanged();
    }
    await _purgeRemovedSourceSongs();
    _isDarkMode = loaded[5]! as bool;
    _accentIndex = loaded[6]! as int;
    _shuffleDefault = loaded[7]! as bool;
    final loadedMusicFolders = loaded[8]! as List<String>;
    _musicFolders = _sanitizeMusicFolders(loadedMusicFolders);
    _musicFoldersView = null;
    if (!listEquals(_musicFolders, loadedMusicFolders)) {
      await _storageService.saveMusicFolders(_musicFolders);
    }
    _audioDisplaySettings = loaded[9]! as AudioDisplaySettings;
    _hasSeenOnboarding = loaded[10]! as bool;
    _crossfadeDuration = loaded[11]! as Duration;
  }

  /// Drop songs saved from sources that no longer exist in the app
  /// (e.g. Audius `au:` and YouTube Music `yt:` tracks) so they can't
  /// reappear in queues, favorites, playlists, or the restored playback
  /// snapshot.
  Future<void> _purgeRemovedSourceSongs() async {
    final removedIds = _savedSongsById.keys.where(_isRemovedSourceId).toList();
    if (removedIds.isEmpty) return;
    for (final id in removedIds) {
      _savedSongsById.remove(id);
    }
    _favoriteIds = _favoriteIds.where((id) => !_isRemovedSourceId(id)).toSet();
    _recentlyPlayedIds = _recentlyPlayedIds
        .where((id) => !_isRemovedSourceId(id))
        .toList();
    _playlists = [
      for (final playlist in _playlists)
        playlist.copyWith(
          songIds: playlist.songIds
              .where((id) => !_isRemovedSourceId(id))
              .toList(),
        ),
    ];
    _favoriteIdsView = null;
    _recentlyPlayedIdsView = null;
    _playlistsView = null;
    _catalogReferencedSongsView = null;
    _cachedSongLookup = null;
    _markMediaCatalogChanged();
    await Future.wait<void>([
      _storageService.saveSavedSongs(Map.of(_savedSongsById)),
      _storageService.saveFavorites(Set.of(_favoriteIds)),
      _storageService.saveRecentlyPlayed(List.of(_recentlyPlayedIds)),
      _storageService.savePlaylists(List.of(_playlists)),
    ]);
  }

  bool _isRemovedSourceId(String id) =>
      id.startsWith('au:') || id.startsWith('yt:');

  Future<void> _loadSavedPlaybackSnapshot() async {
    _pendingPlaybackSnapshot = await _storageService.loadPlaybackSnapshot();
  }

  Future<void> _primeOutputInfo() async {
    _hiResOutputSupported = await _audioInfoService.isHiResOutputSupported();
    _outputDeviceInfo = await _audioInfoService.getOutputDeviceInfo();
  }

  Future<void> rescanLibrary({bool setLoading = true}) async {
    final scanGeneration = ++_scanGeneration;
    if (setLoading) {
      _isLoading = true;
      _errorMessage = null;
      notifyListeners();
    }

    try {
      final granted = await _musicService.requestAudioPermission();
      if (!_isCurrentScan(scanGeneration)) return;
      _permissionGranted = granted;
      if (!granted) {
        if (_songs.isNotEmpty) {
          _songsView = null;
          _catalogReferencedSongsView = null;
          _markMediaCatalogChanged();
        }
        _songs = [];
        _albumCount = 0;
        _cachedAlbumSortedSongs = null;
        _cachedSongLookup = null;
        _errorMessage =
            'Permission is still denied. You can enable it from Android app settings.';
        return;
      }

      final folders = List<String>.of(_musicFolders, growable: false);
      final scannedSongs = await _musicService.scanSongs(folderPaths: folders);
      if (!_isCurrentScan(scanGeneration)) return;
      if (!_sameSongs(_songs, scannedSongs)) {
        _songsView = null;
        _catalogReferencedSongsView = null;
        _markMediaCatalogChanged();
      }
      _songs = scannedSongs;
      _ensureListeningStatsForSongs(scannedSongs);
      _cachedAlbumSortedSongs = null;
      _cachedSongLookup = null;
      _errorMessage = _songs.isEmpty && _musicFolders.isNotEmpty
          ? 'No supported songs were found in the selected folder. Try selecting the direct Music folder, or tap Scan all to use Android media library results.'
          : null;
      _albumCount = _songs.map((song) => song.album).toSet().length;
    } catch (error) {
      if (_isCurrentScan(scanGeneration)) {
        _errorMessage = 'Could not scan songs: $error';
      }
    } finally {
      if (_isCurrentScan(scanGeneration) && setLoading) {
        _isLoading = false;
        _hasLoadedOnce = true;
      }
      if (_isCurrentScan(scanGeneration)) notifyListeners();
    }
  }

  bool _isCurrentScan(int generation) =>
      !_disposed && generation == _scanGeneration;

  Future<BrutalSong?> _resolvePlaybackSource(BrutalSong song) async {
    if (!song.id.startsWith('js:')) return null;
    final request = _jioSaavnSourceRequests.putIfAbsent(
      song.id,
      () => _fetchPlayableJioSaavnSource(song),
    );
    try {
      return await request;
    } finally {
      if (identical(_jioSaavnSourceRequests[song.id], request)) {
        _jioSaavnSourceRequests.remove(song.id);
      }
    }
  }

  Future<BrutalSong?> _fetchPlayableJioSaavnSource(BrutalSong song) async {
    final fetched = await _jioSaavnService.fetchSongById(song.id);
    if (fetched == null ||
        fetched.id != song.id ||
        !_hasPlayableJioSaavnStream(fetched)) {
      return null;
    }
    return fetched;
  }

  bool _hasPlayableJioSaavnStream(BrutalSong song) {
    final uri = Uri.tryParse(song.data.trim());
    return uri != null && uri.scheme == 'https' && uri.host.isNotEmpty;
  }

  Future<void> playSong(BrutalSong song, {List<BrutalSong>? queue}) async {
    final requestGeneration = ++_playRequestGeneration;
    final fallbackQueue = List<BrutalSong>.of(
      queue == null || queue.isEmpty ? visibleSongs : queue,
      growable: true,
    );
    var resolvedSong = song;

    // Lazy-resolve stream URL for JioSaavn songs that lack one.
    if (song.id.startsWith('js:') && !_hasPlayableJioSaavnStream(song)) {
      try {
        final fetched = await _resolvePlaybackSource(song);
        if (!_isCurrentPlayRequest(requestGeneration)) return;
        if (fetched != null) {
          resolvedSong = fetched;
        } else {
          _jioSaavnError =
              'Could not load stream for "${song.title}". '
              'The song may be region-locked or unavailable.';
          notifyListeners();
          return;
        }
      } catch (error) {
        if (!_isCurrentPlayRequest(requestGeneration)) return;
        _jioSaavnError = 'Stream fetch failed: $error';
        notifyListeners();
        return;
      }
    }

    if (!_isCurrentPlayRequest(requestGeneration)) return;
    final resolvedQueue = fallbackQueue.map((s) {
      return s.id == resolvedSong.id ? resolvedSong : s;
    }).toList();
    var initialIndex = resolvedQueue.indexWhere(
      (item) => item.id == resolvedSong.id,
    );
    if (initialIndex == -1) {
      resolvedQueue.insert(0, resolvedSong);
      initialIndex = 0;
    }

    await _musicService.playQueue(resolvedQueue, initialIndex: initialIndex);
    if (!_isCurrentPlayRequest(requestGeneration)) return;
    if (_shuffleDefault) {
      await _musicService.setShuffle(true);
      if (!_isCurrentPlayRequest(requestGeneration)) return;
    }

    final activeIndex = _musicService.currentQueueIndex;
    final activeQueue = _musicService.queue;
    final activeSong =
        activeIndex != null &&
            activeIndex >= 0 &&
            activeIndex < activeQueue.length
        ? activeQueue[activeIndex]
        : resolvedSong;
    _currentSong = activeSong;
    _currentAudioFileInfo = _audioInfoCache[activeSong.id];
    _jioSaavnError = null;
    _beginListeningSession(
      activeSong,
      initialPosition: _musicService.currentPosition,
      force: true,
    );
    notifyListeners();

    unawaited(loadAudioInfoForSong(activeSong));
    unawaited(_prefetchNextSong());
    unawaited(_extractArtColors(activeSong));
    _ignoreBackgroundFailure(
      _addRecentlyPlayed(activeSong, playRequestGeneration: requestGeneration),
    );
    if (activeSong.id == resolvedSong.id && resolvedSong.id.startsWith('js:')) {
      unawaited(_appendRecommendations(resolvedSong, requestGeneration));
    }
    await _persistPlaybackSnapshot();
  }

  bool _isCurrentPlayRequest(int generation, {String? songId}) {
    return !_disposed &&
        generation == _playRequestGeneration &&
        (songId == null || _currentSong?.id == songId);
  }

  Future<void> _appendRecommendations(
    BrutalSong song,
    int requestGeneration,
  ) async {
    try {
      final suggestions = await _jioSaavnService.fetchSongSuggestions(
        song.id,
        limit: 15,
      );
      if (!_isCurrentPlayRequest(requestGeneration, songId: song.id)) return;

      final existingIds = _musicService.queue.map((item) => item.id).toSet();
      for (final suggestion in suggestions) {
        if (!_isCurrentPlayRequest(requestGeneration, songId: song.id)) return;
        if (!existingIds.add(suggestion.id)) continue;
        await _musicService.addQueueItem(suggestion);
      }
      if (_isCurrentPlayRequest(requestGeneration, songId: song.id)) {
        await _persistPlaybackSnapshot();
      }
    } catch (_) {
      // Recommendations are optional and must never interrupt playback.
    }
  }

  /// Switch the active tab in the online search screen.
  void setOnlineSource(OnlineSource source) {
    if (_onlineSource == source) return;
    _onlineSource = source;
    notifyListeners();
  }

  /// Search online sources (JioSaavn).
  Future<void> searchJioSaavn(String value) async {
    if (_isJioSaavnLoading) _jioSaavnService.cancelActiveSearch();
    final requestGeneration = ++_jioSaavnSearchGeneration;
    final cleanQuery = value.trim();
    _jioSaavnQuery = value;
    if (cleanQuery.isEmpty) {
      _jioSaavnSongs = [];
      _jioSaavnSongsView = null;
      _jioSaavnError = null;
      _isJioSaavnLoading = false;
      notifyListeners();
      return;
    }

    _isJioSaavnLoading = true;
    _jioSaavnError = null;
    notifyListeners();

    await _runJioSaavnSearch(cleanQuery, requestGeneration);
  }

  Future<void> _runJioSaavnSearch(
    String cleanQuery,
    int requestGeneration,
  ) async {
    try {
      final songs = await _jioSaavnService.searchSongs(cleanQuery);
      if (!_isCurrentJioSaavnSearch(requestGeneration)) return;
      _jioSaavnSongs = songs;
      _jioSaavnSongsView = null;
      _jioSaavnError = songs.isEmpty
          ? 'No JioSaavn results found. Try a shorter song name.'
          : null;
    } catch (error) {
      if (!_isCurrentJioSaavnSearch(requestGeneration)) return;
      _jioSaavnSongs = [];
      _jioSaavnSongsView = null;
      _jioSaavnError = error is SocketException
          ? 'Could not reach JioSaavn. This is likely caused by:\n'
                '• Private DNS (e.g. dns.adguard.com) blocking the domain\n'
                '• No internet connection or unstable network\n'
                '• VPN required for your region\n\n'
                'Try disabling Private DNS, switching networks, or using a VPN.'
          : 'Could not search JioSaavn: $error';
    } finally {
      if (_isCurrentJioSaavnSearch(requestGeneration)) {
        _isJioSaavnLoading = false;
        notifyListeners();
      }
    }
  }

  bool _isCurrentJioSaavnSearch(int generation) =>
      !_disposed && generation == _jioSaavnSearchGeneration;

  Future<void> togglePlayPause() => _musicService.togglePlayPause();

  Future<void> next() async {
    _playRequestGeneration++;
    await _musicService.next();
    _beginListeningSessionForCurrentSong(force: true);
  }

  Future<void> previous() async {
    _playRequestGeneration++;
    await _musicService.previous();
    _beginListeningSessionForCurrentSong(force: true);
  }

  Future<void> seek(Duration position) async {
    _pendingSeekPosition = position;
    try {
      await _musicService.seek(position);
    } catch (_) {
      if (_pendingSeekPosition == position) _pendingSeekPosition = null;
      rethrow;
    }
  }

  Future<void> jumpToQueueIndex(int index) async {
    if (index < 0 || index >= _musicService.queue.length) return;
    _playRequestGeneration++;
    await _musicService.seekToQueueIndex(index);
    await _syncCurrentSongWithQueue(
      addRecent: true,
      startListeningSession: true,
    );
    await _persistPlaybackSnapshot();
  }

  Future<bool> jumpToQueueOccurrence({
    required int expectedQueueRevision,
    required int index,
    required String expectedSongId,
  }) async {
    final selected = await _musicService.seekToQueueOccurrence(
      expectedQueueRevision: expectedQueueRevision,
      index: index,
      expectedSongId: expectedSongId,
    );
    if (!selected) return false;
    _playRequestGeneration++;
    await _syncCurrentSongWithQueue(
      addRecent: true,
      startListeningSession: true,
    );
    await _persistPlaybackSnapshot();
    return true;
  }

  Future<void> removeQueueItem(int index) async {
    _playRequestGeneration++;
    await _musicService.removeQueueItem(index);
    await _syncCurrentSongWithQueue();
    await _persistPlaybackSnapshot();
  }

  Future<bool> removeQueueOccurrence({
    required int expectedQueueRevision,
    required int index,
    required String expectedSongId,
  }) async {
    final removed = await _musicService.removeQueueOccurrence(
      expectedQueueRevision: expectedQueueRevision,
      index: index,
      expectedSongId: expectedSongId,
    );
    if (!removed) return false;
    _playRequestGeneration++;
    await _syncCurrentSongWithQueue();
    await _persistPlaybackSnapshot();
    return true;
  }

  Future<void> moveQueueItem(int oldIndex, int newIndex) async {
    await _musicService.moveQueueItem(oldIndex, newIndex);
    await _syncCurrentSongWithQueue();
    await _persistPlaybackSnapshot();
  }

  Future<bool> moveQueueOccurrence({
    required int expectedQueueRevision,
    required int oldIndex,
    required int newIndex,
    required String expectedSongId,
  }) async {
    final moved = await _musicService.moveQueueOccurrence(
      expectedQueueRevision: expectedQueueRevision,
      oldIndex: oldIndex,
      newIndex: newIndex,
      expectedSongId: expectedSongId,
    );
    if (!moved) return false;
    await _syncCurrentSongWithQueue();
    await _persistPlaybackSnapshot();
    return true;
  }

  Future<void> setVolume(double value) => _musicService.setVolume(value);

  Future<LyricsDocument?> loadLyrics(BrutalSong song) {
    if (_lyricsCache.containsKey(song.id)) {
      final cached = _lyricsCache.remove(song.id);
      _lyricsCache[song.id] = cached;
      return SynchronousFuture(cached);
    }

    final existing = _lyricsRequests[song.id];
    if (existing != null) return existing;

    final future = _lyricsService
        .loadLyrics(song)
        .then((document) {
          _cacheLyrics(song.id, document);
          return document;
        })
        .whenComplete(() {
          _lyricsRequests.remove(song.id);
        });
    _lyricsRequests[song.id] = future;
    return future;
  }

  void _cacheLyrics(String songId, LyricsDocument? document) {
    _lyricsCache.remove(songId);
    while (_lyricsCache.length >= _maxLyricsCacheEntries) {
      _lyricsCache.remove(_lyricsCache.keys.first);
    }
    _lyricsCache[songId] = document;
  }

  Future<void> toggleShuffle(bool enabled) => _musicService.setShuffle(enabled);

  Future<void> cycleRepeat() => _musicService.cycleRepeat();

  void setSelectedTab(int index) {
    _selectedTab = index;
    notifyListeners();
  }

  void setCategory(LibraryCategory category) {
    _category = category;
    notifyListeners();
  }

  void setSearchQuery(String value) {
    _searchQuery = value;
    notifyListeners();
  }

  void setSearchFilter(SearchFilter value) {
    if (_searchFilter == value) return;
    _searchFilter = value;
    notifyListeners();
  }

  Future<void> toggleFavorite(BrutalSong song) =>
      _queueFavoriteMutation(() async {
        await _rememberSong(song);
        final songId = song.id;
        final wasFavorite = _favoriteIds.contains(songId);
        if (wasFavorite) {
          _favoriteIds.remove(songId);
        } else {
          _favoriteIds.add(songId);
        }
        _favoriteIdsView = null;
        _markMediaCatalogChanged();
        notifyListeners();
        try {
          await _storageService.saveFavorites(Set.of(_favoriteIds));
        } catch (_) {
          if (_favoriteIds.contains(songId) != wasFavorite) {
            if (wasFavorite) {
              _favoriteIds.add(songId);
            } else {
              _favoriteIds.remove(songId);
            }
            _favoriteIdsView = null;
            _markMediaCatalogChanged();
            notifyListeners();
          }
          rethrow;
        }
      });

  bool isFavorite(String songId) => _favoriteIds.contains(songId);

  Future<void> createPlaylist(String name) => _queuePlaylistMutation(() async {
    final cleanName = name.trim();
    if (cleanName.isEmpty) return;
    final playlist = PlaylistModel(
      id: _nextPlaylistId(),
      name: cleanName,
      songIds: const [],
      createdAt: _clock(),
    );
    await _persistPlaylistMutation(<PlaylistModel>[..._playlists, playlist]);
  });

  Future<void> deletePlaylist(String playlistId) =>
      _queuePlaylistMutation(() async {
        final next = _playlists.where((item) => item.id != playlistId).toList();
        await _persistPlaylistMutation(next);
      });

  Future<void> addSongToPlaylist(String playlistId, BrutalSong song) =>
      _queuePlaylistMutation(() async {
        final playlistExists = _playlists.any(
          (playlist) => playlist.id == playlistId,
        );
        if (!playlistExists) return;
        await _rememberSong(song);
        final songId = song.id;
        final next = [
          for (final playlist in _playlists)
            if (playlist.id == playlistId && !playlist.songIds.contains(songId))
              playlist.copyWith(songIds: [...playlist.songIds, songId])
            else
              playlist,
        ];
        await _persistPlaylistMutation(next);
      });

  Future<void> removeSongFromPlaylist(String playlistId, String songId) =>
      _queuePlaylistMutation(() async {
        final next = [
          for (final playlist in _playlists)
            if (playlist.id == playlistId)
              playlist.copyWith(
                songIds: playlist.songIds.where((id) => id != songId).toList(),
              )
            else
              playlist,
        ];
        await _persistPlaylistMutation(next);
      });

  List<BrutalSong> songsForPlaylist(PlaylistModel playlist) {
    return _resolveSongsByIds(playlist.songIds);
  }

  Future<void> clearRecentlyPlayed() => _queueRecentlyPlayedMutation(() async {
    await _persistRecentlyPlayedMutation(const <String>[], lastRecentId: null);
  });

  Future<void> setDarkMode(bool value) => _queueSettingsMutation(() async {
    if (_isDarkMode == value) return;
    final previous = _isDarkMode;
    _isDarkMode = value;
    notifyListeners();
    try {
      await _storageService.saveDarkMode(value);
    } catch (_) {
      if (_isDarkMode == value) {
        _isDarkMode = previous;
        notifyListeners();
      }
      rethrow;
    }
  });

  Future<void> setAccentIndex(int value) => _queueSettingsMutation(() async {
    final normalized = value.clamp(0, AppTheme.palettes.length - 1);
    if (_accentIndex == normalized) return;
    final previous = _accentIndex;
    _accentIndex = normalized;
    notifyListeners();
    try {
      await _storageService.saveAccentIndex(normalized);
    } catch (_) {
      if (_accentIndex == normalized) {
        _accentIndex = previous;
        notifyListeners();
      }
      rethrow;
    }
  });

  Future<void> setShuffleDefault(bool value) =>
      _queueSettingsMutation(() async {
        if (_shuffleDefault == value) return;
        final previous = _shuffleDefault;
        _shuffleDefault = value;
        notifyListeners();
        try {
          await _storageService.saveShuffleDefault(value);
        } catch (_) {
          if (_shuffleDefault == value) {
            _shuffleDefault = previous;
            notifyListeners();
          }
          rethrow;
        }
      });

  Future<void> setCrossfadeDuration(Duration value) =>
      _queueSettingsMutation(() async {
        final normalized = value <= Duration.zero
            ? Duration.zero
            : Duration(seconds: value.inSeconds.clamp(2, 8));
        if (normalized == _crossfadeDuration) return;
        final previous = _crossfadeDuration;
        await _musicService.setCrossfadeDuration(normalized);
        try {
          await _storageService.saveCrossfadeDuration(normalized);
        } catch (_) {
          await _musicService.setCrossfadeDuration(previous);
          rethrow;
        }
        _crossfadeDuration = _musicService.crossfadeDuration;
        notifyListeners();
      });

  Future<String?> exportBackup() async {
    _throwIfBackupBusy();
    _setBackupBusy(true);
    try {
      await _waitForPendingStateMutations();
      await flushListeningStats();
      return await _backupService.exportPayload(_createBackupPayload());
    } finally {
      _setBackupBusy(false);
    }
  }

  /// Restores a fully validated archive, replacing each backed-up section.
  /// Persistent writes happen before live state changes; any failure triggers
  /// a best-effort rollback to the pre-restore snapshot.
  Future<bool> restoreBackup() async {
    _throwIfBackupBusy();
    _setBackupBusy(true);
    AppBackupPayload? previous;
    var journalStaged = false;
    var trackingSuspended = false;
    try {
      await _waitForPendingStateMutations();
      final selectedPayload = await _backupService.importPayload();
      if (selectedPayload == null) return false;
      final imported = _normalizeBackupPayload(selectedPayload);

      _suspendListeningTracking = true;
      trackingSuspended = true;
      await flushListeningStats();
      previous = _createBackupPayload();
      await _storageService.stageBackupRestore(previous);
      journalStaged = true;
      await _storageService.saveBackupPayload(imported);
      await _musicService.setCrossfadeDuration(
        imported.settings.crossfadeDuration,
      );
      _applyBackupPayload(imported);

      await rescanLibrary();
      await _reconcileRestoredSongIds(imported.savedSongs);
      await _storageService.clearBackupRestoreJournal();
      return true;
    } catch (error, stackTrace) {
      final rollback = previous;
      if (rollback == null || !journalStaged) {
        Error.throwWithStackTrace(error, stackTrace);
      }

      Object? rollbackError;
      try {
        await _storageService.saveBackupPayload(rollback);
        await _musicService.setCrossfadeDuration(
          rollback.settings.crossfadeDuration,
        );
        _applyBackupPayload(rollback);
        await rescanLibrary();
        await _storageService.clearBackupRestoreJournal();
      } catch (error) {
        rollbackError = error;
      }
      if (rollbackError != null) {
        Error.throwWithStackTrace(
          BackupRestoreException(
            restoreError: error,
            rollbackError: rollbackError,
          ),
          stackTrace,
        );
      }
      Error.throwWithStackTrace(error, stackTrace);
    } finally {
      _suspendListeningTracking = false;
      if (trackingSuspended) {
        _beginListeningSessionForCurrentSong(force: true);
      }
      _setBackupBusy(false);
    }
  }

  Future<void> setShowAudioInfoPanel(bool value) => _queueSettingsMutation(
    () => _persistAudioDisplaySettings(
      _audioDisplaySettings.copyWith(showAudioInfoPanel: value),
    ),
  );

  Future<void> setShowHiResBadge(bool value) => _queueSettingsMutation(
    () => _persistAudioDisplaySettings(
      _audioDisplaySettings.copyWith(showHiResBadge: value),
    ),
  );

  Future<void> setShowFileFrequencyInfo(bool value) => _queueSettingsMutation(
    () => _persistAudioDisplaySettings(
      _audioDisplaySettings.copyWith(showFileFrequencyInfo: value),
    ),
  );

  Future<void> setShowOutputFrequencyInfo(bool value) => _queueSettingsMutation(
    () => _persistAudioDisplaySettings(
      _audioDisplaySettings.copyWith(showOutputFrequencyInfo: value),
    ),
  );

  Future<void> setShowSongListBadges(bool value) => _queueSettingsMutation(
    () => _persistAudioDisplaySettings(
      _audioDisplaySettings.copyWith(showSongListBadges: value),
    ),
  );

  Future<void> setShowBitPerfectWarning(bool value) => _queueSettingsMutation(
    () => _persistAudioDisplaySettings(
      _audioDisplaySettings.copyWith(showBitPerfectWarning: value),
    ),
  );

  Future<void> completeOnboarding() => _queueSettingsMutation(() async {
    if (_hasSeenOnboarding) return;
    _hasSeenOnboarding = true;
    notifyListeners();
    try {
      await _storageService.saveHasSeenOnboarding(true);
    } catch (_) {
      if (_hasSeenOnboarding) {
        _hasSeenOnboarding = false;
        notifyListeners();
      }
      rethrow;
    }
  });

  Future<void> resetOnboarding() => _queueSettingsMutation(() async {
    if (!_hasSeenOnboarding) return;
    _hasSeenOnboarding = false;
    notifyListeners();
    try {
      await _storageService.saveHasSeenOnboarding(false);
    } catch (_) {
      if (!_hasSeenOnboarding) {
        _hasSeenOnboarding = true;
        notifyListeners();
      }
      rethrow;
    }
  });

  Future<void> pickAndAddMusicFolder() async {
    try {
      final selectedPath = await FilePicker.getDirectoryPath(
        dialogTitle: 'Choose a music folder',
      );
      if (selectedPath == null || selectedPath.trim().isEmpty) return;
      await addMusicFolder(selectedPath);
    } catch (error) {
      _errorMessage = 'Could not open folder picker: $error';
      notifyListeners();
    }
  }

  Future<void> addMusicFolder(String path) => _queueMusicFolderMutation(
    () async {
      final cleanPath = path.trim();
      if (cleanPath.isEmpty) return;
      if (!BackupSettings.isRestorableMusicFolder(cleanPath)) {
        throw ArgumentError.value(
          path,
          'path',
          'Choose a specific absolute music folder.',
        );
      }
      _category = LibraryCategory.all;
      _searchQuery = '';
      _selectedTab = 0;
      final alreadyAdded = _musicFolders.any(
        (folder) => _normalizeFolder(folder) == _normalizeFolder(cleanPath),
      );
      final overlapsExisting = _musicFolders.any(
        (folder) => _folderTreesOverlap(folder, cleanPath),
      );
      if (!alreadyAdded && overlapsExisting) {
        throw StateError(
          'Choose a folder outside the folders that are already selected.',
        );
      }
      if (!alreadyAdded) {
        if (_musicFolders.length >= BackupSettings.maxMusicFolderCount) {
          throw StateError(
            'No more than ${BackupSettings.maxMusicFolderCount} music folders '
            'can be added.',
          );
        }
        await _persistMusicFolders(<String>[..._musicFolders, cleanPath]);
      }
      await rescanLibrary();
    },
  );

  Future<void> removeMusicFolder(String path) => _queueMusicFolderMutation(
    () async {
      final next = _musicFolders
          .where((folder) => _normalizeFolder(folder) != _normalizeFolder(path))
          .toList();
      if (listEquals(_musicFolders, next)) return;
      await _persistMusicFolders(next);
      await rescanLibrary();
    },
  );

  Future<void> clearMusicFolders() => _queueMusicFolderMutation(() async {
    if (_musicFolders.isEmpty) return;
    await _persistMusicFolders(const <String>[]);
    await rescanLibrary();
  });

  void _bindPlayer() {
    if (_boundPlayer) return;
    _boundPlayer = true;
    _isPlaybackPlaying = _musicService.isPlaying;
    _subscriptions.add(
      _musicService.playbackErrorStream.listen((error) {
        final songId = error.song?.id ?? '';
        if (songId.startsWith('js:')) {
          _jioSaavnError = error.message;
        } else {
          _errorMessage = error.message;
        }
        notifyListeners();
      }),
    );
    _subscriptions.add(
      // currentIndexStream is the UI source of truth for gapless playback
      // because the native playlist advances tracks on its own.
      _musicService.currentIndexStream.listen((index) {
        final queue = _musicService.queue;
        if (index == null || index < 0 || index >= queue.length) {
          if (queue.isEmpty && _currentSong != null) {
            _clearListeningSession();
            _currentSong = null;
            _currentAudioFileInfo = null;
            notifyListeners();
            _ignoreBackgroundFailure(_clearPlaybackSnapshot());
          }
          return;
        }
        final song = queue[index];
        _beginListeningSession(
          song,
          initialPosition: _musicService.currentPosition,
        );
        if (_currentSong?.id != song.id) {
          _currentSong = song;
          _currentAudioFileInfo = _audioInfoCache[song.id];
          notifyListeners();
          _ignoreBackgroundFailure(_addRecentlyPlayed(song));
          unawaited(loadAudioInfoForSong(song));
          unawaited(_prefetchNextSong());
          unawaited(_extractArtColors(song));
        }
        _ignoreBackgroundFailure(_persistPlaybackSnapshot());
      }),
    );
    _subscriptions.add(
      _musicService.playingStream.listen((playing) {
        _isPlaybackPlaying = playing;
        if (!playing &&
            _listeningStatsRevision > _persistedListeningStatsRevision) {
          unawaited(
            flushListeningStats().then<void>(
              (_) {},
              onError: (Object _, StackTrace _) {},
            ),
          );
        }
      }),
    );
    _subscriptions.add(
      _musicService.positionStream.listen(_handlePlaybackPosition),
    );
    _subscriptions.add(
      // Seeks can originate from Android Auto, notification controls, or
      // another MediaSession client and therefore may bypass [seek].
      _musicService.seekStream.listen((position) {
        _pendingSeekPosition = position;
      }),
    );
  }

  Future<void> _prefetchNextSong() async {
    final queue = _musicService.queue;
    // Honors shuffle order and repeat-all wrap-around, unlike a naive +1.
    final nextIndex = _musicService.nextQueueIndex;
    if (nextIndex == null || nextIndex < 0 || nextIndex >= queue.length) {
      return;
    }

    final nextSong = queue[nextIndex];
    final needsStream =
        nextSong.data.isEmpty ||
        (!nextSong.data.startsWith('http://') &&
            !nextSong.data.startsWith('https://'));
    if (nextSong.id.startsWith('js:') && needsStream) {
      try {
        final fetched = await _resolvePlaybackSource(nextSong);
        if (fetched != null) {
          await _musicService.updateQueueItem(nextIndex, fetched);
        }
      } catch (_) {
        // Ignore fetch errors during prefetch
      }
    }
  }

  void _bindOutputInfo() {
    if (_boundOutputInfo) return;
    _boundOutputInfo = true;
    _subscriptions.add(
      _audioInfoService.outputDeviceInfoStream.listen((info) {
        _outputDeviceInfo = info;
        notifyListeners();
      }),
    );
  }

  Future<void> _syncCurrentSongWithQueue({
    bool addRecent = false,
    bool startListeningSession = false,
  }) async {
    final queue = _musicService.queue;
    final index = _musicService.currentQueueIndex;
    final nextSong = index != null && index >= 0 && index < queue.length
        ? queue[index]
        : null;

    final changed = _currentSong?.id != nextSong?.id;
    _currentSong = nextSong;
    _currentAudioFileInfo = nextSong == null
        ? null
        : _audioInfoCache[nextSong.id];
    notifyListeners();

    if (nextSong == null) {
      _clearListeningSession();
    } else if (startListeningSession || changed) {
      _beginListeningSession(
        nextSong,
        initialPosition: _musicService.currentPosition,
        force: startListeningSession,
      );
    }

    if (addRecent &&
        nextSong != null &&
        (changed || _lastRecentId != nextSong.id)) {
      await _addRecentlyPlayed(nextSong);
    }
    if (nextSong != null) {
      unawaited(loadAudioInfoForSong(nextSong));
      unawaited(_prefetchNextSong());
    }
  }

  Future<void> _addRecentlyPlayed(
    BrutalSong song, {
    int? playRequestGeneration,
  }) => _queueRecentlyPlayedMutation(() async {
    if (_disposed) return;
    await _rememberSong(song);
    if (_disposed) return;
    if (playRequestGeneration != null &&
        !_isCurrentPlayRequest(playRequestGeneration, songId: song.id)) {
      return;
    }
    if (_lastRecentId == song.id) return;
    await _persistRecentlyPlayedMutation(
      <String>[
        song.id,
        ..._recentlyPlayedIds.where((id) => id != song.id),
      ].take(30).toList(),
      lastRecentId: song.id,
    );
  });

  Future<void> _queueRecentlyPlayedMutation(Future<void> Function() mutation) {
    if (_isBackupBusy) return _backupBusyMutationFailure();
    final operation = _recentlyPlayedMutationTail.then((_) => mutation());
    _recentlyPlayedMutationTail = operation.then<void>(
      (_) {},
      onError: (Object _, StackTrace _) {},
    );
    return operation;
  }

  Future<void> _persistRecentlyPlayedMutation(
    List<String> next, {
    required String? lastRecentId,
  }) async {
    if (listEquals(_recentlyPlayedIds, next) && _lastRecentId == lastRecentId) {
      return;
    }
    final previous = _recentlyPlayedIds;
    final previousLastRecentId = _lastRecentId;
    final candidate = List<String>.of(next, growable: false);
    _recentlyPlayedIds = candidate;
    _lastRecentId = lastRecentId;
    _recentlyPlayedIdsView = null;
    _markMediaCatalogChanged();
    notifyListeners();
    try {
      await _storageService.saveRecentlyPlayed(candidate);
    } catch (_) {
      if (identical(_recentlyPlayedIds, candidate)) {
        _recentlyPlayedIds = previous;
        _lastRecentId = previousLastRecentId;
        _recentlyPlayedIdsView = null;
        _markMediaCatalogChanged();
        notifyListeners();
      }
      rethrow;
    }
  }

  Future<void> _queueFavoriteMutation(Future<void> Function() mutation) {
    if (_isBackupBusy) return _backupBusyMutationFailure();
    final operation = _favoriteMutationTail.then((_) => mutation());
    _favoriteMutationTail = operation.then<void>(
      (_) {},
      onError: (Object _, StackTrace _) {},
    );
    return operation;
  }

  Future<void> _queuePlaylistMutation(Future<void> Function() mutation) {
    if (_isBackupBusy) return _backupBusyMutationFailure();
    final operation = _playlistMutationTail.then((_) => mutation());
    _playlistMutationTail = operation.then<void>(
      (_) {},
      onError: (Object _, StackTrace _) {},
    );
    return operation;
  }

  Future<void> _persistPlaylistMutation(List<PlaylistModel> next) async {
    if (_samePlaylists(_playlists, next)) return;
    final previous = _playlists;
    final candidate = List<PlaylistModel>.of(next, growable: false);
    _playlists = candidate;
    _playlistsView = null;
    _markMediaCatalogChanged();
    notifyListeners();
    try {
      await _storageService.savePlaylists(candidate);
    } catch (_) {
      if (identical(_playlists, candidate)) {
        _playlists = previous;
        _playlistsView = null;
        _markMediaCatalogChanged();
        notifyListeners();
      }
      rethrow;
    }
  }

  String _nextPlaylistId() {
    final base = _clock().microsecondsSinceEpoch.toString();
    var candidate = base;
    while (_playlists.any((playlist) => playlist.id == candidate)) {
      candidate = '$base-${++_playlistIdSuffix}';
    }
    return candidate;
  }

  Future<void> _queueMusicFolderMutation(Future<void> Function() mutation) {
    if (_isBackupBusy) return _backupBusyMutationFailure();
    final operation = _musicFolderMutationTail.then((_) => mutation());
    _musicFolderMutationTail = operation.then<void>(
      (_) {},
      onError: (Object _, StackTrace _) {},
    );
    return operation;
  }

  Future<void> _queueSettingsMutation(Future<void> Function() mutation) {
    if (_isBackupBusy) return _backupBusyMutationFailure();
    final operation = _settingsMutationTail.then((_) => mutation());
    _settingsMutationTail = operation.then<void>(
      (_) {},
      onError: (Object _, StackTrace _) {},
    );
    return operation;
  }

  Future<void> _backupBusyMutationFailure() => Future<void>.error(
    StateError('Wait for the current backup or restore to finish.'),
  );

  Future<void> _waitForPendingStateMutations() =>
      Future.wait<void>(<Future<void>>[
        _recentlyPlayedMutationTail,
        _favoriteMutationTail,
        _playlistMutationTail,
        _musicFolderMutationTail,
        _settingsMutationTail,
        _savedSongMutationTail,
      ]);

  Future<void> _persistMusicFolders(List<String> next) async {
    if (listEquals(_musicFolders, next)) return;
    final previous = _musicFolders;
    final candidate = List<String>.of(next, growable: false);
    _musicFolders = candidate;
    _musicFoldersView = null;
    notifyListeners();
    try {
      await _storageService.saveMusicFolders(candidate);
    } catch (_) {
      if (identical(_musicFolders, candidate)) {
        _musicFolders = previous;
        _musicFoldersView = null;
        notifyListeners();
      }
      rethrow;
    }
  }

  Future<void> _restoreSavedPlaybackSnapshot() async {
    final snapshot = _pendingPlaybackSnapshot;
    _pendingPlaybackSnapshot = null;
    if (snapshot == null || snapshot.queue.isEmpty) return;

    final savedTargetIndex = snapshot.currentIndex.clamp(
      0,
      snapshot.queue.length - 1,
    );
    final targetSongId = snapshot.queue[savedTargetIndex].id;
    final libraryById = {for (final song in _songs) song.id: song};
    final restoredQueue = <BrutalSong>[];

    for (final savedSong in snapshot.queue) {
      // Skip songs from removed sources (e.g. Audius, YouTube Music).
      if (_isRemovedSourceId(savedSong.id)) continue;

      final freshSong = libraryById[savedSong.id];
      if (freshSong != null) {
        restoredQueue.add(freshSong);
        continue;
      }

      if (_canRestoreStandaloneSong(savedSong)) {
        restoredQueue.add(savedSong);
      }
    }

    if (restoredQueue.isEmpty) {
      await _clearPlaybackSnapshot();
      return;
    }

    final restoredTargetIndex = restoredQueue.indexWhere(
      (song) => song.id == targetSongId,
    );
    final targetIndex = restoredTargetIndex >= 0
        ? restoredTargetIndex
        : snapshot.currentIndex.clamp(0, restoredQueue.length - 1);
    _currentSong = restoredQueue[targetIndex];
    _currentAudioFileInfo = _audioInfoCache[_currentSong!.id];
    notifyListeners();
    await _musicService.loadQueue(restoredQueue, initialIndex: targetIndex);
    if (_shuffleDefault) {
      await _musicService.setShuffle(true);
    }
    unawaited(loadAudioInfoForSong(_currentSong!));
    unawaited(_prefetchNextSong());
  }

  Future<void> _persistPlaybackSnapshot() {
    final queue = _musicService.queue;
    final index = _musicService.currentQueueIndex;
    if (queue.isEmpty || index == null || index < 0 || index >= queue.length) {
      return _clearPlaybackSnapshot();
    }

    final snapshot = PlaybackSnapshot(queue: queue, currentIndex: index);
    final queueRevision = _musicService.queueRevision;
    return _queuePlaybackSnapshotWrite(() async {
      final queueWriteToken = _persistedPlaybackQueueWriteToken;
      if (_persistedPlaybackQueueRevision == queueRevision &&
          queueWriteToken != null) {
        await _storageService.savePlaybackSnapshotIndex(
          currentIndex: index,
          queueRevision: queueRevision,
          queueWriteToken: queueWriteToken,
        );
        return;
      }
      final persistedQueueWriteToken = await _storageService
          .savePlaybackQueueSnapshot(snapshot, queueRevision: queueRevision);
      _persistedPlaybackQueueRevision = queueRevision;
      _persistedPlaybackQueueWriteToken = persistedQueueWriteToken;
    });
  }

  Future<void> _clearPlaybackSnapshot() {
    return _queuePlaybackSnapshotWrite(() async {
      await _storageService.clearPlaybackSnapshot();
      _persistedPlaybackQueueRevision = null;
      _persistedPlaybackQueueWriteToken = null;
    });
  }

  Future<void> _queuePlaybackSnapshotWrite(Future<void> Function() write) {
    final operation = _playbackSnapshotWriteTail.then((_) => write());
    _playbackSnapshotWriteTail = operation.then<void>(
      (_) {},
      onError: (Object _, StackTrace _) {},
    );
    return operation;
  }

  void _ignoreBackgroundFailure(Future<void> operation) {
    unawaited(
      operation.then<void>((_) {}, onError: (Object _, StackTrace _) {}),
    );
  }

  bool _canRestoreStandaloneSong(BrutalSong song) {
    if (_looksRemote(song.data) || _looksRemote(song.uri)) {
      return true;
    }

    final dataPath = song.data.trim();
    if (dataPath.isNotEmpty && File(dataPath).existsSync()) {
      return true;
    }

    final fileUri = Uri.tryParse(song.uri);
    if (fileUri != null && fileUri.scheme == 'file') {
      return File.fromUri(fileUri).existsSync();
    }

    return false;
  }

  bool _looksRemote(String value) {
    return value.startsWith('http://') || value.startsWith('https://');
  }

  Future<AudioFileInfo?> loadAudioInfoForSong(BrutalSong song) {
    if (_audioInfoCache.containsKey(song.id)) {
      final cached = _audioInfoCache.remove(song.id);
      _audioInfoCache[song.id] = cached;
      return SynchronousFuture(cached);
    }

    final existing = _audioInfoRequests[song.id];
    if (existing != null) return existing;

    final source = song.data.isNotEmpty ? song.data : song.uri;
    if (_looksRemote(source)) {
      final fallback = _fallbackAudioInfo(
        song,
        reason: 'Detailed audio metadata is unavailable for streamed audio.',
      );
      _cacheAudioInfo(song.id, fallback);
      if (_currentSong?.id == song.id) {
        _currentAudioFileInfo = fallback;
        notifyListeners();
      }
      return SynchronousFuture(fallback);
    }

    final future = _audioInfoService
        .getAudioFileInfo(source)
        .then((info) {
          _cacheAudioInfo(song.id, info);
          if (_currentSong?.id == song.id) {
            _currentAudioFileInfo = info;
            notifyListeners();
          }
          return info;
        })
        .onError((Object error, StackTrace _) {
          final fallback = _fallbackAudioInfo(
            song,
            reason: 'Audio details unavailable: $error',
          );
          _cacheAudioInfo(song.id, fallback);
          if (_currentSong?.id == song.id) {
            _currentAudioFileInfo = fallback;
            notifyListeners();
          }
          return fallback;
        })
        .whenComplete(() {
          _audioInfoRequests.remove(song.id);
        });
    _audioInfoRequests[song.id] = future;
    return future;
  }

  AudioFileInfo _fallbackAudioInfo(BrutalSong song, {required String reason}) {
    final extension = song.fileExtension.trim().toUpperCase();
    final format = extension.isEmpty ? 'UNKNOWN' : extension;
    return AudioFileInfo(
      codec: format,
      container: format,
      fileSizeBytes: 0,
      isHiRes: false,
      isLossless: const {'ALAC', 'DFF', 'DSF', 'FLAC', 'WAV'}.contains(format),
      isDsd: const {'DFF', 'DSF'}.contains(format),
      isMqa: false,
      availabilityReason: reason,
    );
  }

  void _cacheAudioInfo(String songId, AudioFileInfo? info) {
    _audioInfoCache.remove(songId);
    _audioInfoCache[songId] = info;
    while (_audioInfoCache.length > _maxAudioInfoCacheEntries) {
      _audioInfoCache.remove(_audioInfoCache.keys.first);
    }
  }

  Future<void> refreshOutputInfo() async {
    _outputDeviceInfo = await _audioInfoService.getOutputDeviceInfo();
    _hiResOutputSupported = await _audioInfoService.isHiResOutputSupported();
    notifyListeners();
  }

  void _beginListeningSessionForCurrentSong({bool force = false}) {
    final queue = _musicService.queue;
    final index = _musicService.currentQueueIndex;
    if (index == null || index < 0 || index >= queue.length) {
      _clearListeningSession();
      return;
    }
    _beginListeningSession(
      queue[index],
      initialPosition: _musicService.currentPosition,
      force: force,
    );
  }

  void _beginListeningSession(
    BrutalSong song, {
    required Duration initialPosition,
    bool force = false,
  }) {
    final playbackGeneration = _musicService.activePlaybackGeneration;
    if (!force &&
        _listeningSessionSongId == song.id &&
        _listeningSessionPlaybackGeneration == playbackGeneration) {
      return;
    }
    _listeningSessionSongId = song.id;
    _listeningSessionPlaybackGeneration = playbackGeneration;
    _lastObservedPlaybackPosition = initialPosition.isNegative
        ? Duration.zero
        : initialPosition;
    _lastPlaybackPositionObservedAt = _clock().toUtc();
    final leadIn = _musicService.activeSourceLeadIn;
    _sessionListenedDuration = leadIn.isNegative ? Duration.zero : leadIn;
    _sessionPlayQualified =
        _sessionListenedDuration >= _qualifiedThresholdFor(song);
    _sessionCompletionRecorded =
        _sessionPlayQualified && _isNearTrackEnd(initialPosition, song);
    _pendingSeekPosition = null;
    if (_sessionListenedDuration > Duration.zero) {
      recordListening(
        songId: song.id,
        listenedDuration: _sessionListenedDuration,
        qualifiedPlay: _sessionPlayQualified,
        completed: _sessionCompletionRecorded,
        occurredAt: _lastPlaybackPositionObservedAt,
      );
    }
  }

  void _clearListeningSession() {
    _listeningSessionSongId = null;
    _listeningSessionPlaybackGeneration = null;
    _lastObservedPlaybackPosition = Duration.zero;
    _lastPlaybackPositionObservedAt = null;
    _sessionListenedDuration = Duration.zero;
    _sessionPlayQualified = false;
    _sessionCompletionRecorded = false;
    _pendingSeekPosition = null;
  }

  void _handlePlaybackPosition(Duration position) {
    if (_disposed || _suspendListeningTracking || position.isNegative) return;
    final queue = _musicService.queue;
    final index = _musicService.currentQueueIndex;
    final song = index != null && index >= 0 && index < queue.length
        ? queue[index]
        : _currentSong;
    if (song == null) {
      _clearListeningSession();
      return;
    }
    if (_listeningSessionSongId != song.id ||
        _listeningSessionPlaybackGeneration !=
            _musicService.activePlaybackGeneration) {
      _beginListeningSession(song, initialPosition: position);
      return;
    }

    final observedAt = _clock().toUtc();
    final previousPosition = _lastObservedPlaybackPosition;
    final previousObservedAt = _lastPlaybackPositionObservedAt;
    _lastObservedPlaybackPosition = position;
    _lastPlaybackPositionObservedAt = observedAt;

    if (_pendingSeekPosition != null) {
      _pendingSeekPosition = null;
      return;
    }

    if (position < previousPosition) {
      if (_sessionCompletionRecorded && position <= _positionTickGrace) {
        _beginListeningSession(song, initialPosition: position, force: true);
      }
      return;
    }
    if (!_isPlaybackPlaying) return;

    final delta = position - previousPosition;
    if (delta <= Duration.zero) return;
    var maximumDelta = _minimumPositionTickAllowance;
    if (previousObservedAt != null) {
      final elapsed = observedAt.difference(previousObservedAt);
      if (!elapsed.isNegative) {
        final wallClockAllowance = elapsed + _positionTickGrace;
        if (wallClockAllowance > maximumDelta) {
          maximumDelta = wallClockAllowance;
        }
      }
    }
    if (delta > maximumDelta) return;

    _sessionListenedDuration += delta;
    final threshold = _qualifiedThresholdFor(song);
    final newlyQualified =
        !_sessionPlayQualified && _sessionListenedDuration >= threshold;
    if (newlyQualified) _sessionPlayQualified = true;

    final newlyCompleted =
        !_sessionCompletionRecorded &&
        _sessionPlayQualified &&
        _isNearTrackEnd(position, song);
    if (newlyCompleted) _sessionCompletionRecorded = true;

    recordListening(
      songId: song.id,
      listenedDuration: delta,
      qualifiedPlay: newlyQualified,
      completed: newlyCompleted,
      occurredAt: observedAt,
    );
  }

  Duration _qualifiedThresholdFor(BrutalSong song) {
    final duration = _musicService.currentDuration ?? song.duration;
    if (duration <= Duration.zero) return _qualifiedPlayDuration;
    final halfway = Duration(microseconds: duration.inMicroseconds ~/ 2);
    if (halfway <= Duration.zero) return duration;
    return halfway < _qualifiedPlayDuration ? halfway : _qualifiedPlayDuration;
  }

  bool _isNearTrackEnd(Duration position, BrutalSong song) {
    final duration = _musicService.currentDuration ?? song.duration;
    if (duration <= Duration.zero) return false;
    var tolerance = Duration(microseconds: duration.inMicroseconds ~/ 20);
    const minimumTolerance = Duration(milliseconds: 100);
    if (tolerance < minimumTolerance) tolerance = minimumTolerance;
    if (tolerance > _positionTickGrace) tolerance = _positionTickGrace;
    if (tolerance > duration) tolerance = duration;
    return position >= duration - tolerance;
  }

  /// Records one listening event. [listenedDuration] must be a delta, not the
  /// player's absolute position. Counter flags should be sent at most once per
  /// playback session by the caller.
  void recordListening({
    required String songId,
    Duration listenedDuration = Duration.zero,
    bool qualifiedPlay = false,
    bool completed = false,
    DateTime? occurredAt,
  }) {
    if (_disposed || songId.trim().isEmpty) return;
    if (listenedDuration <= Duration.zero && !qualifiedPlay && !completed) {
      return;
    }

    final eventTime = (occurredAt ?? _clock()).toUtc();
    final current =
        _listeningStatsBySongId[songId] ??
        SongListeningStats.initial(eventTime);
    final next = current.record(
      listenedDuration: listenedDuration,
      qualifiedPlay: qualifiedPlay,
      completed: completed,
      occurredAt: eventTime,
    );
    if (identical(current, next)) return;
    _listeningStatsBySongId[songId] = next;
    _markListeningStatsChanged(mediaCatalogChanged: qualifiedPlay);
  }

  void recordListeningDuration(
    String songId,
    Duration listenedDuration, {
    DateTime? occurredAt,
  }) {
    recordListening(
      songId: songId,
      listenedDuration: listenedDuration,
      occurredAt: occurredAt,
    );
  }

  void recordQualifiedPlay(
    String songId, {
    Duration listenedDuration = Duration.zero,
    bool completed = false,
    DateTime? playedAt,
  }) {
    recordListening(
      songId: songId,
      listenedDuration: listenedDuration,
      qualifiedPlay: true,
      completed: completed,
      occurredAt: playedAt,
    );
  }

  /// Typed restore hook for a future backup importer. Imported records replace
  /// matching ids, while [merge] controls whether unrelated local history is
  /// retained.
  Future<void> restoreListeningStats(
    Map<String, SongListeningStats> statsBySongId, {
    bool merge = true,
  }) async {
    if (_disposed) return;
    final next = merge
        ? Map<String, SongListeningStats>.of(_listeningStatsBySongId)
        : <String, SongListeningStats>{};
    for (final entry in statsBySongId.entries) {
      if (entry.key.trim().isEmpty) continue;
      next[entry.key] = entry.value;
    }
    final firstSeenAt = _clock().toUtc();
    for (final song in _songs) {
      next.putIfAbsent(song.id, () => SongListeningStats.initial(firstSeenAt));
    }
    if (mapEquals(next, _listeningStatsBySongId)) return;

    _listeningStatsBySongId
      ..clear()
      ..addAll(next);
    _markListeningStatsChanged();
    await flushListeningStats();
  }

  /// Forces pending statistics to durable storage. Normal recording uses a
  /// non-resetting timer, bounding persistence to one write per interval even
  /// when duration deltas arrive on every player position tick.
  Future<void> flushListeningStats() {
    _listeningStatsPersistenceTimer?.cancel();
    _listeningStatsPersistenceTimer = null;
    if (!_disposed &&
        _listeningStatsRevision > _persistedListeningStatsRevision) {
      notifyListeners();
    }
    return _queueListeningStatsPersistence();
  }

  void _ensureListeningStatsForSongs(Iterable<BrutalSong> songs) {
    final firstSeenAt = _clock().toUtc();
    var changed = false;
    for (final song in songs) {
      if (song.id.isEmpty || _listeningStatsBySongId.containsKey(song.id)) {
        continue;
      }
      _listeningStatsBySongId[song.id] = SongListeningStats.initial(
        song.dateAdded ?? firstSeenAt,
      );
      changed = true;
    }
    if (changed) _markListeningStatsChanged();
  }

  void _markListeningStatsChanged({bool mediaCatalogChanged = true}) {
    _listeningStatsRevision++;
    _listeningStatsView = null;
    // Duration ticks do not change generated playlist membership/order.
    // Most Played is ranked by play count, so preserve all smart caches until
    // a qualified play or a library/stat restore changes the catalog.
    if (mediaCatalogChanged) {
      _smartPlaylistCache.clear();
      _mediaCatalogRevision++;
    }
    if (_disposed || _listeningStatsPersistenceTimer != null) return;
    _listeningStatsPersistenceTimer = Timer(
      _listeningStatsPersistenceInterval,
      () {
        _listeningStatsPersistenceTimer = null;
        if (!_disposed) notifyListeners();
        unawaited(
          _queueListeningStatsPersistence().then<void>(
            (_) {},
            onError: (Object _, StackTrace _) {},
          ),
        );
      },
    );
  }

  Future<void> _queueListeningStatsPersistence() {
    final revision = _listeningStatsRevision;
    if (revision <= _lastQueuedListeningStatsRevision) {
      return _listeningStatsWriteTail;
    }

    _lastQueuedListeningStatsRevision = revision;
    final snapshot = Map<String, SongListeningStats>.unmodifiable(
      Map<String, SongListeningStats>.of(_listeningStatsBySongId),
    );
    final operation = _listeningStatsWriteTail.then(
      (_) => _storageService.saveListeningStats(snapshot),
    );
    _listeningStatsWriteTail = operation.then<void>(
      (_) {
        if (revision > _persistedListeningStatsRevision) {
          _persistedListeningStatsRevision = revision;
        }
      },
      onError: (Object _, StackTrace _) {
        if (_lastQueuedListeningStatsRevision == revision) {
          _lastQueuedListeningStatsRevision = _persistedListeningStatsRevision;
        }
      },
    );
    return operation;
  }

  Future<void> _persistAudioDisplaySettings(
    AudioDisplaySettings nextSettings,
  ) async {
    if (_audioDisplaySettings == nextSettings) return;
    final previous = _audioDisplaySettings;
    _audioDisplaySettings = nextSettings;
    notifyListeners();
    try {
      await _storageService.saveAudioDisplaySettings(nextSettings);
    } catch (_) {
      if (_audioDisplaySettings == nextSettings) {
        _audioDisplaySettings = previous;
        notifyListeners();
      }
      rethrow;
    }
  }

  AppBackupPayload _createBackupPayload() {
    final favoriteIds = _favoriteIds
        .where((songId) => songId.trim().isNotEmpty)
        .toSet();
    final recentlyPlayedIds = <String>[];
    final seenRecentIds = <String>{};
    for (final songId in _recentlyPlayedIds) {
      if (songId.trim().isNotEmpty && seenRecentIds.add(songId)) {
        recentlyPlayedIds.add(songId);
      }
      if (recentlyPlayedIds.length == 30) break;
    }
    final playlists = _restorablePlaylists();
    final listeningStats = _restorableListeningStats();
    final referencedSongIds = <String>{
      ...favoriteIds,
      ...recentlyPlayedIds,
      for (final playlist in playlists) ...playlist.songIds,
      // Statistics are keyed by platform song ids. Keep an identity snapshot
      // for every statistics record so restore can reconcile MediaStore ids
      // that changed across devices or library re-indexing.
      ...listeningStats.keys,
    };
    final songs = <String, BrutalSong>{};
    for (final entry in _savedSongsById.entries) {
      if (entry.key != entry.value.id) continue;
      final restorable = _restorableBackupSong(entry.value);
      if (restorable != null) songs[entry.key] = restorable;
    }
    for (final songId in referencedSongIds) {
      final song = _songLookup[songId];
      if (song == null) continue;
      final restorable = _restorableBackupSong(song);
      if (restorable != null) songs[songId] = restorable;
    }
    final backedFavoriteIds = favoriteIds.where(songs.containsKey).toSet();
    final backedRecentlyPlayedIds = recentlyPlayedIds
        .where(songs.containsKey)
        .toList();
    final backedPlaylists = <PlaylistModel>[
      for (final playlist in playlists)
        playlist.copyWith(
          songIds: playlist.songIds.where(songs.containsKey).toList(),
        ),
    ];
    final backedListeningStats = <String, SongListeningStats>{
      for (final entry in listeningStats.entries)
        if (songs.containsKey(entry.key)) entry.key: entry.value,
    };

    return AppBackupPayload(
      favoriteIds: backedFavoriteIds,
      recentlyPlayedIds: backedRecentlyPlayedIds,
      playlists: backedPlaylists,
      savedSongs: songs,
      listeningStats: backedListeningStats,
      settings: BackupSettings(
        isDarkMode: _isDarkMode,
        accentIndex: _accentIndex,
        shuffleDefault: _shuffleDefault,
        musicFolders: _restorableMusicFolders(),
        audioDisplaySettings: _audioDisplaySettings,
        hasSeenOnboarding: _hasSeenOnboarding,
        crossfadeDuration: _crossfadeDuration,
      ),
    );
  }

  List<PlaylistModel> _restorablePlaylists() {
    final playlistIds = <String>{};
    final result = <PlaylistModel>[];
    for (final playlist in _playlists) {
      if (playlist.id.trim().isEmpty ||
          playlist.name.trim().isEmpty ||
          !playlistIds.add(playlist.id)) {
        continue;
      }
      final songIds = <String>[];
      final seenSongIds = <String>{};
      for (final songId in playlist.songIds) {
        if (songId.trim().isNotEmpty && seenSongIds.add(songId)) {
          songIds.add(songId);
        }
      }
      result.add(
        playlist.copyWith(
          songIds: songIds,
          createdAt: playlist.createdAt.toUtc(),
        ),
      );
    }
    return result;
  }

  BrutalSong? _restorableBackupSong(BrutalSong song) {
    final artworkUri = Uri.tryParse(song.imageUrl.trim());
    final hasSafeArtwork =
        song.imageUrl.trim().isEmpty ||
        (artworkUri != null &&
            artworkUri.scheme.toLowerCase() == 'https' &&
            artworkUri.host.isNotEmpty &&
            artworkUri.userInfo.isEmpty);
    final candidate = hasSafeArtwork ? song : song.copyWith(imageUrl: '');
    return AppBackupPayload.isRestorableSongSnapshot(candidate)
        ? candidate
        : null;
  }

  AppBackupPayload _normalizeBackupPayload(AppBackupPayload payload) {
    final settings = payload.settings;
    final safeAccentIndex = settings.accentIndex.clamp(
      0,
      AppTheme.palettes.length - 1,
    );
    bool keepSongId(String songId) => !_isRemovedSourceId(songId);
    final savedSongs = <String, BrutalSong>{
      for (final entry in payload.savedSongs.entries)
        if (keepSongId(entry.key)) entry.key: entry.value,
    };
    return AppBackupPayload(
      favoriteIds: payload.favoriteIds.where(keepSongId).toSet(),
      recentlyPlayedIds: payload.recentlyPlayedIds.where(keepSongId).toList(),
      playlists: <PlaylistModel>[
        for (final playlist in payload.playlists)
          playlist.copyWith(
            songIds: playlist.songIds.where(keepSongId).toList(),
          ),
      ],
      savedSongs: savedSongs,
      listeningStats: <String, SongListeningStats>{
        for (final entry in payload.listeningStats.entries)
          if (keepSongId(entry.key)) entry.key: entry.value,
      },
      settings: BackupSettings(
        isDarkMode: settings.isDarkMode,
        accentIndex: safeAccentIndex,
        shuffleDefault: settings.shuffleDefault,
        musicFolders: settings.musicFolders,
        audioDisplaySettings: settings.audioDisplaySettings,
        hasSeenOnboarding: settings.hasSeenOnboarding,
        crossfadeDuration: settings.crossfadeDuration,
      ),
    );
  }

  List<String> _restorableMusicFolders() =>
      _sanitizeMusicFolders(_musicFolders);

  List<String> _sanitizeMusicFolders(Iterable<String> folders) {
    final result = <String>[];
    final normalizedPaths = <String>[];
    for (final folder in folders) {
      if (!BackupSettings.isRestorableMusicFolder(folder)) continue;
      final key = _normalizeFolder(folder);
      if (normalizedPaths.contains(key) ||
          normalizedPaths.any((parent) => key.startsWith('$parent/'))) {
        continue;
      }
      for (var index = normalizedPaths.length - 1; index >= 0; index--) {
        if (normalizedPaths[index].startsWith('$key/')) {
          normalizedPaths.removeAt(index);
          result.removeAt(index);
        }
      }
      if (result.length == BackupSettings.maxMusicFolderCount) continue;
      normalizedPaths.add(key);
      result.add(folder);
    }
    return result;
  }

  Map<String, SongListeningStats> _restorableListeningStats() {
    return <String, SongListeningStats>{
      for (final entry in _listeningStatsBySongId.entries)
        if (entry.key.trim().isNotEmpty)
          entry.key: SongListeningStats(
            playCount: entry.value.playCount < 0 ? 0 : entry.value.playCount,
            completedCount: entry.value.completedCount.clamp(
              0,
              entry.value.playCount < 0 ? 0 : entry.value.playCount,
            ),
            totalListenedDuration: entry.value.totalListenedDuration.isNegative
                ? Duration.zero
                : entry.value.totalListenedDuration,
            firstSeenAt: entry.value.firstSeenAt.toUtc(),
            lastPlayedAt:
                entry.value.lastPlayedAt?.isBefore(entry.value.firstSeenAt) ??
                    false
                ? entry.value.firstSeenAt.toUtc()
                : entry.value.lastPlayedAt?.toUtc(),
          ),
    };
  }

  void _applyBackupPayload(AppBackupPayload payload) {
    _favoriteIds = Set<String>.of(payload.favoriteIds);
    _recentlyPlayedIds = List<String>.of(payload.recentlyPlayedIds);
    _playlists = [
      for (final playlist in payload.playlists)
        playlist.copyWith(songIds: List<String>.of(playlist.songIds)),
    ];
    _savedSongsById
      ..clear()
      ..addAll(payload.savedSongs);
    _listeningStatsBySongId
      ..clear()
      ..addAll(payload.listeningStats);
    _favoriteIdsView = null;
    _recentlyPlayedIdsView = null;
    _playlistsView = null;
    _listeningStatsView = null;
    _catalogReferencedSongsView = null;

    _listeningStatsPersistenceTimer?.cancel();
    _listeningStatsPersistenceTimer = null;
    _listeningStatsRevision++;
    _lastQueuedListeningStatsRevision = _listeningStatsRevision;
    _persistedListeningStatsRevision = _listeningStatsRevision;
    _listeningStatsWriteTail = Future<void>.value();

    final settings = payload.settings;
    _isDarkMode = settings.isDarkMode;
    _accentIndex = settings.accentIndex.clamp(0, AppTheme.palettes.length - 1);
    _shuffleDefault = settings.shuffleDefault;
    _musicFolders = List<String>.of(settings.musicFolders);
    _musicFoldersView = null;
    _audioDisplaySettings = settings.audioDisplaySettings;
    _hasSeenOnboarding = settings.hasSeenOnboarding;
    _crossfadeDuration = _musicService.crossfadeDuration;
    _lastRecentId = null;
    _cachedSongLookup = null;
    _markMediaCatalogChanged();
    notifyListeners();
  }

  Future<void> _reconcileRestoredSongIds(
    Map<String, BrutalSong> importedSongs,
  ) async {
    if (importedSongs.isEmpty || _songs.isEmpty) return;
    final currentById = <String, BrutalSong>{
      for (final song in _songs) song.id: song,
    };
    final bySource = _uniqueSongIndex(_songs, _backupSourceKey);
    final byMetadata = _uniqueSongIndex(_songs, _backupMetadataKey);
    final byLooseMetadata = _uniqueSongIndex(_songs, _backupLooseMetadataKey);
    final importedBySource = _uniqueSongIndex(
      importedSongs.values,
      _backupSourceKey,
    );
    final importedByMetadata = _uniqueSongIndex(
      importedSongs.values,
      _backupMetadataKey,
    );
    final importedByLooseMetadata = _uniqueSongIndex(
      importedSongs.values,
      _backupLooseMetadataKey,
    );
    final replacements = <String, String>{};

    for (final entry in importedSongs.entries) {
      if (currentById.containsKey(entry.key)) continue;
      final oldSong = entry.value;
      final sourceKey = _backupSourceKey(oldSong);
      final metadataKey = _backupMetadataKey(oldSong);
      final looseMetadataKey = _backupLooseMetadataKey(oldSong);

      BrutalSong? candidateFor(
        String key,
        Map<String, BrutalSong> importedIndex,
        Map<String, BrutalSong> currentIndex,
      ) {
        if (key.isEmpty || importedIndex[key]?.id != oldSong.id) return null;
        return currentIndex[key];
      }

      final candidate =
          candidateFor(sourceKey, importedBySource, bySource) ??
          candidateFor(metadataKey, importedByMetadata, byMetadata) ??
          candidateFor(
            looseMetadataKey,
            importedByLooseMetadata,
            byLooseMetadata,
          );
      if (candidate != null && candidate.id != entry.key) {
        replacements[entry.key] = candidate.id;
      }
    }
    if (replacements.isEmpty) return;

    String remap(String songId) => replacements[songId] ?? songId;
    _favoriteIds = _favoriteIds.map(remap).toSet();
    _recentlyPlayedIds = <String>[
      for (final songId in _recentlyPlayedIds) remap(songId),
    ];
    _recentlyPlayedIds = _recentlyPlayedIds.toSet().take(30).toList();
    _playlists = <PlaylistModel>[
      for (final playlist in _playlists)
        playlist.copyWith(
          songIds: playlist.songIds.map(remap).toSet().toList(),
        ),
    ];
    _favoriteIdsView = null;
    _recentlyPlayedIdsView = null;
    _playlistsView = null;

    for (final replacement in replacements.entries) {
      final oldStats = _listeningStatsBySongId.remove(replacement.key);
      if (oldStats != null) {
        final currentStats = _listeningStatsBySongId[replacement.value];
        _listeningStatsBySongId[replacement.value] = currentStats == null
            ? oldStats
            : _mergeListeningStats(currentStats, oldStats);
      }
      _savedSongsById.remove(replacement.key);
    }
    _cachedSongLookup = null;
    _listeningStatsView = null;
    _catalogReferencedSongsView = null;
    _listeningStatsRevision++;
    final reconciliationRevision = _listeningStatsRevision;
    _markMediaCatalogChanged();
    notifyListeners();

    // Persist the remap as one logical backup transaction. The outer restore
    // transaction rolls the entire app state back if any platform write fails.
    await _storageService.saveBackupPayload(_createBackupPayload());
    _lastQueuedListeningStatsRevision = reconciliationRevision;
    _persistedListeningStatsRevision = reconciliationRevision;
  }

  Map<String, BrutalSong> _uniqueSongIndex(
    Iterable<BrutalSong> songs,
    String Function(BrutalSong) keyFor,
  ) {
    final unique = <String, BrutalSong>{};
    final ambiguous = <String>{};
    for (final song in songs) {
      final key = keyFor(song);
      if (key.isEmpty || ambiguous.contains(key)) continue;
      if (unique.containsKey(key)) {
        unique.remove(key);
        ambiguous.add(key);
      } else {
        unique[key] = song;
      }
    }
    return unique;
  }

  String _backupSourceKey(BrutalSong song) {
    final raw = (song.data.isNotEmpty ? song.data : song.uri).trim();
    if (raw.isEmpty || _looksRemote(raw)) return '';
    final uri = Uri.tryParse(raw);
    final path = uri != null && uri.scheme == 'file'
        ? Uri.decodeComponent(uri.path)
        : raw;
    var normalized = path
        .replaceAll('\\', '/')
        .replaceAll(RegExp('/+'), '/')
        .toLowerCase();
    if (RegExp(r'^/[a-z]:/').hasMatch(normalized)) {
      normalized = normalized.substring(1);
    }
    return normalized;
  }

  String _backupMetadataKey(BrutalSong song) {
    String fold(String value) => value.trim().toLowerCase();
    return '${fold(song.title)}\u0000${fold(song.artist)}\u0000'
        '${fold(song.album)}\u0000${song.duration.inSeconds}\u0000'
        '${fold(song.fileExtension)}';
  }

  String _backupLooseMetadataKey(BrutalSong song) {
    String fold(String value) => value.trim().toLowerCase();
    return '${fold(song.title)}\u0000${fold(song.artist)}\u0000'
        '${song.duration.inSeconds}\u0000${fold(song.fileExtension)}';
  }

  SongListeningStats _mergeListeningStats(
    SongListeningStats first,
    SongListeningStats second,
  ) {
    final firstSeenAt = first.firstSeenAt.isBefore(second.firstSeenAt)
        ? first.firstSeenAt
        : second.firstSeenAt;
    final lastPlayedAt = switch ((first.lastPlayedAt, second.lastPlayedAt)) {
      (null, final value) => value,
      (final value, null) => value,
      (final left?, final right?) => left.isAfter(right) ? left : right,
    };
    return SongListeningStats(
      playCount: first.playCount + second.playCount,
      completedCount: first.completedCount + second.completedCount,
      totalListenedDuration:
          first.totalListenedDuration + second.totalListenedDuration,
      firstSeenAt: firstSeenAt,
      lastPlayedAt: lastPlayedAt,
    );
  }

  void _throwIfBackupBusy() {
    if (_isBackupBusy) {
      throw StateError('A backup or restore operation is already running.');
    }
  }

  void _setBackupBusy(bool value) {
    if (_isBackupBusy == value) return;
    _isBackupBusy = value;
    notifyListeners();
  }

  bool _matchesSearchFilter(BrutalSong song) {
    final needle = _searchQuery.trim().toLowerCase();
    if (needle.isEmpty) return true;
    return switch (_searchFilter) {
      SearchFilter.song => song.title.toLowerCase().contains(needle),
      SearchFilter.artist => song.artist.toLowerCase().contains(needle),
      SearchFilter.album => song.album.toLowerCase().contains(needle),
      SearchFilter.playlist => false,
    };
  }

  Map<String, BrutalSong>? _cachedSongLookup;
  Map<String, BrutalSong> get _songLookup {
    if (_cachedSongLookup != null) return _cachedSongLookup!;
    _cachedSongLookup = {
      ..._savedSongsById,
      for (final song in _songs) song.id: song,
    };
    return _cachedSongLookup!;
  }

  List<BrutalSong> _resolveSongsByIds(Iterable<String> ids) {
    return [
      for (final id in ids)
        if (_songLookup[id] != null) _songLookup[id]!,
    ];
  }

  Future<void> _rememberSong(BrutalSong song) {
    final operation = _savedSongMutationTail.then(
      (_) => _rememberSongInternal(song),
    );
    _savedSongMutationTail = operation.then<void>(
      (_) {},
      onError: (Object _, StackTrace _) {},
    );
    return operation;
  }

  Future<void> _rememberSongInternal(BrutalSong song) async {
    _ensureListeningStatsForSongs(<BrutalSong>[song]);
    if (_songs.any((item) => item.id == song.id)) return;
    final existing = _savedSongsById[song.id];
    if (existing != null &&
        existing.title == song.title &&
        existing.artist == song.artist &&
        existing.album == song.album &&
        existing.duration == song.duration &&
        existing.uri == song.uri &&
        existing.data == song.data &&
        existing.artworkId == song.artworkId &&
        existing.fileExtension == song.fileExtension &&
        existing.imageUrl == song.imageUrl &&
        existing.dateAdded == song.dateAdded) {
      return;
    }
    _savedSongsById[song.id] = song;
    _cachedSongLookup = null;
    _catalogReferencedSongsView = null;
    _markMediaCatalogChanged();
    // Metadata-only refreshes can otherwise be invisible when the surrounding
    // recent/playlist mutation is a no-op. Notify the catalog synchronizer at
    // the point where its source data changes.
    notifyListeners();
    try {
      await _storageService.saveSavedSongs(Map.of(_savedSongsById));
    } catch (_) {
      if (identical(_savedSongsById[song.id], song)) {
        if (existing == null) {
          _savedSongsById.remove(song.id);
        } else {
          _savedSongsById[song.id] = existing;
        }
        _cachedSongLookup = null;
        _catalogReferencedSongsView = null;
        _markMediaCatalogChanged();
        notifyListeners();
      }
      rethrow;
    }
  }

  void _markMediaCatalogChanged() {
    _mediaCatalogRevision++;
    _favoriteSongsCache = null;
    _recentlyPlayedSongsCache = null;
    _visibleSongsCacheKey = null;
    _visibleSongsCache = null;
    _searchSongResultsCacheKey = null;
    _searchSongResultsCache = null;
    _playlistSearchResultsCacheKey = null;
    _playlistSearchResultsCache = null;
    _smartPlaylistCache.clear();
    _smartPlaylistFoldersCache = null;
    _smartPlaylistFolderSongsCache = null;
  }

  bool _sameSongs(List<BrutalSong> left, List<BrutalSong> right) {
    if (left.length != right.length) return false;
    for (var index = 0; index < left.length; index++) {
      if (!_sameSong(left[index], right[index])) return false;
    }
    return true;
  }

  bool _sameSongMaps(
    Map<String, BrutalSong> left,
    Map<String, BrutalSong> right,
  ) {
    if (!setEquals(left.keys.toSet(), right.keys.toSet())) return false;
    for (final entry in left.entries) {
      final other = right[entry.key];
      if (other == null || !_sameSong(entry.value, other)) return false;
    }
    return true;
  }

  bool _sameSong(BrutalSong left, BrutalSong right) {
    return left.id == right.id &&
        left.title == right.title &&
        left.artist == right.artist &&
        left.album == right.album &&
        left.duration == right.duration &&
        left.uri == right.uri &&
        left.data == right.data &&
        left.artworkId == right.artworkId &&
        left.fileExtension == right.fileExtension &&
        left.imageUrl == right.imageUrl &&
        left.dateAdded == right.dateAdded;
  }

  bool _samePlaylists(List<PlaylistModel> left, List<PlaylistModel> right) {
    if (left.length != right.length) return false;
    for (var index = 0; index < left.length; index++) {
      final first = left[index];
      final second = right[index];
      if (first.id != second.id ||
          first.name != second.name ||
          first.createdAt != second.createdAt ||
          !listEquals(first.songIds, second.songIds)) {
        return false;
      }
    }
    return true;
  }

  String _normalizeFolder(String value) {
    return value
        .replaceAll('\\', '/')
        .replaceAll(RegExp('/+'), '/')
        .replaceAll(RegExp(r'/$'), '')
        .toLowerCase();
  }

  bool _folderTreesOverlap(String first, String second) {
    final normalizedFirst = _normalizeFolder(first);
    final normalizedSecond = _normalizeFolder(second);
    return normalizedFirst == normalizedSecond ||
        normalizedFirst.startsWith('$normalizedSecond/') ||
        normalizedSecond.startsWith('$normalizedFirst/');
  }

  // ---------------------------------------------------------------------------
  // Dynamic art color extraction
  // ---------------------------------------------------------------------------

  Future<void> _extractArtColors(BrutalSong song) async {
    if (_lastExtractedSongId == song.id &&
        (_dominantColor != null || _ambientColor != null)) {
      return;
    }
    _lastExtractedSongId = song.id;

    if (_currentSong?.id == song.id) {
      _dominantColor = null;
      _ambientColor = null;
      notifyListeners();
    }

    ui.Codec? codec;
    ui.Image? image;
    try {
      PaletteGenerator? palette;

      if (song.imageUrl.isNotEmpty) {
        // Network image (JioSaavn)
        final provider = NetworkImage(song.imageUrl);
        palette = await PaletteGenerator.fromImageProvider(
          provider,
          size: const Size(200, 200),
          maximumColorCount: 16,
        );
      } else if (song.artworkId > 0) {
        // Local artwork — query bytes then decode
        final artworkBytes = await query.OnAudioQuery().queryArtwork(
          song.artworkId,
          query.ArtworkType.AUDIO,
          size: 200,
          quality: 80,
          format: query.ArtworkFormat.JPEG,
        );
        if (artworkBytes != null && artworkBytes.isNotEmpty) {
          final decodedCodec = await ui.instantiateImageCodec(
            artworkBytes,
            targetWidth: 200,
            targetHeight: 200,
          );
          codec = decodedCodec;
          final frame = await decodedCodec.getNextFrame();
          final decodedImage = frame.image;
          image = decodedImage;
          palette = await PaletteGenerator.fromImage(decodedImage);
        }
      }

      if (palette == null ||
          _lastExtractedSongId != song.id ||
          _currentSong?.id != song.id) {
        return;
      }

      final dominant =
          palette.dominantColor?.color ??
          palette.vibrantColor?.color ??
          palette.mutedColor?.color;
      final vibrant =
          palette.vibrantColor?.color ??
          palette.lightVibrantColor?.color ??
          palette.darkVibrantColor?.color ??
          dominant;

      _dominantColor = dominant;
      _ambientColor = vibrant;
      notifyListeners();
    } catch (_) {
      // Silently ignore — fallback to palette colors
    } finally {
      image?.dispose();
      codec?.dispose();
    }
  }

  @override
  void notifyListeners() {
    if (!_disposed) super.notifyListeners();
  }

  @override
  void dispose() {
    if (_disposed) return;
    _listeningStatsPersistenceTimer?.cancel();
    _listeningStatsPersistenceTimer = null;
    unawaited(
      _queueListeningStatsPersistence().then<void>(
        (_) {},
        onError: (Object _, StackTrace _) {},
      ),
    );
    _disposed = true;
    _scanGeneration++;
    _playRequestGeneration++;
    _jioSaavnSearchGeneration++;
    for (final subscription in _subscriptions) {
      subscription.cancel();
    }
    _jioSaavnService.close();
    _lyricsService.close();
    unawaited(_musicService.dispose());
    super.dispose();
  }
}
