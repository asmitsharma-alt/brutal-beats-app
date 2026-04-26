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
import '../models/output_device_info.dart';
import '../models/playback_snapshot.dart';
import '../models/playlist_model.dart';
import '../models/song_model.dart';
import '../services/audio_info_service.dart';
import '../services/jiosaavn_service.dart';
import '../services/lyrics_service.dart';
import '../services/music_service.dart';
import '../services/storage_service.dart';
import '../theme/app_theme.dart';

enum LibraryCategory { all, favorites, recentlyPlayed, albums }

enum SearchFilter { song, artist, album, playlist }

class MusicProvider extends ChangeNotifier {
  MusicProvider({
    MusicService? musicService,
    StorageService? storageService,
    LyricsService? lyricsService,
    AudioInfoService? audioInfoService,
  }) : _musicService = musicService ?? MusicService(),
       _jioSaavnService = JioSaavnService(),
       _storageService = storageService ?? StorageService(),
       _lyricsService = lyricsService ?? LyricsService(),
       _audioInfoService = audioInfoService ?? AudioInfoService();

  final MusicService _musicService;
  final JioSaavnService _jioSaavnService;
  final StorageService _storageService;
  final LyricsService _lyricsService;
  final AudioInfoService _audioInfoService;
  final List<StreamSubscription<dynamic>> _subscriptions = [];
  final Map<String, Future<LyricsDocument?>> _lyricsRequests = {};
  final Map<String, LyricsDocument?> _lyricsCache = {};
  final Map<String, Future<AudioFileInfo?>> _audioInfoRequests = {};
  final Map<String, AudioFileInfo?> _audioInfoCache = {};
  final Map<String, BrutalSong> _savedSongsById = {};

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
  String? _lastRecentId;
  bool _boundPlayer = false;
  Future<void>? _initFuture;
  PlaybackSnapshot? _pendingPlaybackSnapshot;
  bool _hasSeenOnboarding = false;
  AudioDisplaySettings _audioDisplaySettings = const AudioDisplaySettings();
  AudioFileInfo? _currentAudioFileInfo;
  OutputDeviceInfo? _outputDeviceInfo;
  bool _hiResOutputSupported = false;

  // --- Dynamic art colors ---
  Color? _dominantColor;
  Color? _ambientColor;
  String? _lastExtractedSongId;

  int _albumCount = 0;

  MusicService get musicService => _musicService;
  List<BrutalSong> get songs => List.unmodifiable(_songs);
  List<PlaylistModel> get playlists => List.unmodifiable(_playlists);
  Set<String> get favoriteIds => Set.unmodifiable(_favoriteIds);
  BrutalSong? get currentSong => _currentSong;
  LibraryCategory get category => _category;
  String get searchQuery => _searchQuery;
  SearchFilter get searchFilter => _searchFilter;
  bool get permissionGranted => _permissionGranted;
  bool get isLoading => _isLoading;
  bool get hasLoadedOnce => _hasLoadedOnce;
  bool get isDarkMode => _isDarkMode;
  bool get shuffleDefault => _shuffleDefault;
  List<String> get musicFolders => List.unmodifiable(_musicFolders);
  List<BrutalSong> get jioSaavnSongs => List.unmodifiable(_jioSaavnSongs);
  int get accentIndex => _accentIndex;
  int get selectedTab => _selectedTab;
  String? get errorMessage => _errorMessage;
  String get jioSaavnQuery => _jioSaavnQuery;
  String? get jioSaavnError => _jioSaavnError;
  bool get isJioSaavnLoading => _isJioSaavnLoading;
  AudioDisplaySettings get audioDisplaySettings => _audioDisplaySettings;
  AudioFileInfo? get currentAudioFileInfo => _currentAudioFileInfo;
  OutputDeviceInfo? get outputDeviceInfo => _outputDeviceInfo;
  bool get hiResOutputSupported => _hiResOutputSupported;
  bool get hasSeenOnboarding => _hasSeenOnboarding;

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
    return lum > 0.35 ? const Color(0xFF111111) : Colors.white;
  }

  /// Vibrant accent color (progress bar, active icons, highlights).
  /// Falls back to the active palette's pink if nothing is extracted yet.
  Color get playerAccentColor => _ambientColor ?? activePalette.pink;

  BrutalPalette get activePalette =>
      AppTheme.palettes[_accentIndex.clamp(0, AppTheme.palettes.length - 1)];

  List<BrutalSong> get visibleSongs {
    final base = switch (_category) {
      LibraryCategory.all => _songs,
      LibraryCategory.favorites => favoriteSongs,
      LibraryCategory.recentlyPlayed => recentlyPlayedSongs,
      LibraryCategory.albums => albumSortedSongs,
    };
    return base.where((song) => song.matches(_searchQuery)).toList();
  }

  List<BrutalSong> get favoriteSongs {
    return [
      for (final id in _favoriteIds)
        if (_resolveSongById(id) != null) _resolveSongById(id)!,
    ];
  }

  int get albumCount => _albumCount;

  List<BrutalSong> get recentlyPlayedSongs {
    return [
      for (final id in _recentlyPlayedIds)
        if (_resolveSongById(id) != null) _resolveSongById(id)!,
    ];
  }

  List<BrutalSong> get albumSortedSongs {
    final copy = [..._songs];
    copy.sort((a, b) {
      final album = a.album.toLowerCase().compareTo(b.album.toLowerCase());
      if (album != 0) return album;
      return a.title.toLowerCase().compareTo(b.title.toLowerCase());
    });
    return copy;
  }

  List<BrutalSong> get searchSongResults {
    if (_searchFilter == SearchFilter.playlist) return const [];
    return _songs.where(_matchesSearchFilter).toList();
  }

  List<PlaylistModel> get playlistSearchResults {
    final needle = _searchQuery.trim().toLowerCase();
    if (needle.isEmpty) return const [];
    return _playlists
        .where((playlist) => playlist.name.toLowerCase().contains(needle))
        .toList();
  }

  Future<void> init() => _initFuture ??= _initInternal();

  Future<void> _initInternal() async {
    _isLoading = true;
    notifyListeners();

    await Future.wait([
      _musicService.initialize(),
      _loadLocalState(),
      _loadSavedPlaybackSnapshot(),
      _primeOutputInfo(),
    ]);
    _bindPlayer();
    _bindOutputInfo();
    await rescanLibrary(setLoading: false);
    await _restoreSavedPlaybackSnapshot();
    _isLoading = false;
    _hasLoadedOnce = true;
    notifyListeners();
  }

  Future<void> _loadLocalState() async {
    _favoriteIds = await _storageService.loadFavorites();
    _recentlyPlayedIds = await _storageService.loadRecentlyPlayed();
    _playlists = await _storageService.loadPlaylists();
    _savedSongsById
      ..clear()
      ..addAll(await _storageService.loadSavedSongs());
    _isDarkMode = await _storageService.loadDarkMode();
    _accentIndex = await _storageService.loadAccentIndex();
    _shuffleDefault = await _storageService.loadShuffleDefault();
    _musicFolders = await _storageService.loadMusicFolders();
    _audioDisplaySettings = await _storageService.loadAudioDisplaySettings();
    _hasSeenOnboarding = await _storageService.loadHasSeenOnboarding();
  }

  Future<void> _loadSavedPlaybackSnapshot() async {
    _pendingPlaybackSnapshot = await _storageService.loadPlaybackSnapshot();
  }

  Future<void> _primeOutputInfo() async {
    _hiResOutputSupported = await _audioInfoService.isHiResOutputSupported();
    _outputDeviceInfo = await _audioInfoService.getOutputDeviceInfo();
  }

  Future<void> rescanLibrary({bool setLoading = true}) async {
    if (setLoading) {
      _isLoading = true;
      _errorMessage = null;
      notifyListeners();
    }

    try {
      final granted = await _musicService.requestAudioPermission();
      _permissionGranted = granted;
      if (!granted) {
        _songs = [];
        _errorMessage =
            'Permission is still denied. You can enable it from Android app settings.';
        return;
      }

      _songs = await _musicService.scanSongs(folderPaths: _musicFolders);
      _errorMessage = _songs.isEmpty && _musicFolders.isNotEmpty
          ? 'No supported songs were found in the selected folder. Try selecting the direct Music folder, or tap Scan all to use Android media library results.'
          : null;
      _albumCount = _songs.map((song) => song.album).toSet().length;
      _dropMissingSongIds();
    } catch (error) {
      _errorMessage = 'Could not scan songs: $error';
    } finally {
      if (setLoading) {
        _isLoading = false;
        _hasLoadedOnce = true;
      }
      notifyListeners();
    }
  }

  Future<void> playSong(BrutalSong song, {List<BrutalSong>? queue}) async {
    var resolvedSong = song;

    // Lazy-resolve stream URL for JioSaavn songs that lack one.
    if (song.id.startsWith('js:') &&
        (song.data.isEmpty ||
            !song.data.startsWith('http://') &&
                !song.data.startsWith('https://'))) {
      _currentSong = song;
      notifyListeners();
      try {
        final fetched = await _jioSaavnService.fetchSongById(song.id);
        if (fetched != null && fetched.data.isNotEmpty) {
          resolvedSong = fetched;
        } else {
          _jioSaavnError =
              'Could not load stream for "${song.title}". '
              'The song may be region-locked or unavailable.';
          notifyListeners();
          return;
        }
      } catch (error) {
        _jioSaavnError = 'Stream fetch failed: $error';
        notifyListeners();
        return;
      }
    }

    final fallbackQueue = queue == null || queue.isEmpty ? visibleSongs : queue;
    final playQueue = await _resolvePlaybackQueue(
      resolvedSong,
      fallbackQueue: fallbackQueue,
    );
    // Replace the un-resolved song with the resolved one in the queue.
    final resolvedQueue = playQueue.map((s) {
      return s.id == resolvedSong.id ? resolvedSong : s;
    }).toList();
    final initialIndex = resolvedQueue.indexWhere(
      (item) => item.id == resolvedSong.id,
    );
    if (initialIndex == -1) return;

    await _rememberSong(resolvedSong);
    _currentSong = resolvedSong;
    _currentAudioFileInfo = _audioInfoCache[resolvedSong.id];
    notifyListeners();
    await _musicService.playQueue(resolvedQueue, initialIndex: initialIndex);
    if (_shuffleDefault) {
      await _musicService.setShuffle(true);
    }
    unawaited(loadAudioInfoForSong(resolvedSong));
    unawaited(_prefetchNextSong());
    unawaited(_extractArtColors(resolvedSong));
    await _persistPlaybackSnapshot();
    await _addRecentlyPlayed(resolvedSong);
  }

  Future<List<BrutalSong>> _resolvePlaybackQueue(
    BrutalSong song, {
    required List<BrutalSong> fallbackQueue,
  }) async {
    if (!song.id.startsWith('js:')) return fallbackQueue;

    final suggestions = await _jioSaavnService.fetchSongSuggestions(
      song.id,
      limit: 15,
    );
    if (suggestions.isEmpty) return fallbackQueue;

    final deduped = <String, BrutalSong>{
      song.id: song,
      for (final suggestion in suggestions)
        if (suggestion.id != song.id) suggestion.id: suggestion,
    };
    return deduped.values.toList();
  }

  Future<void> searchJioSaavn(String value) async {
    final cleanQuery = value.trim();
    _jioSaavnQuery = value;
    if (cleanQuery.isEmpty) {
      _jioSaavnSongs = [];
      _jioSaavnError = null;
      _isJioSaavnLoading = false;
      notifyListeners();
      return;
    }

    _isJioSaavnLoading = true;
    _jioSaavnError = null;
    notifyListeners();

    try {
      final songs = await _jioSaavnService.searchSongs(cleanQuery);
      if (_jioSaavnQuery.trim() != cleanQuery) return;
      _jioSaavnSongs = songs;
      _jioSaavnError = songs.isEmpty
          ? 'No JioSaavn results found. Try a shorter song name.'
          : null;
    } catch (error) {
      if (_jioSaavnQuery.trim() != cleanQuery) return;
      _jioSaavnSongs = [];
      _jioSaavnError = error is SocketException
          ? 'Could not reach JioSaavn. This is likely caused by:\n'
                '• Private DNS (e.g. dns.adguard.com) blocking the domain\n'
                '• No internet connection or unstable network\n'
                '• VPN required for your region\n\n'
                'Try disabling Private DNS, switching networks, or using a VPN.'
          : 'Could not search JioSaavn: $error';
    } finally {
      if (_jioSaavnQuery.trim() == cleanQuery) {
        _isJioSaavnLoading = false;
        notifyListeners();
      }
    }
  }

  Future<void> togglePlayPause() => _musicService.togglePlayPause();

  Future<void> next() => _musicService.next();

  Future<void> previous() => _musicService.previous();

  Future<void> seek(Duration position) => _musicService.seek(position);

  Future<void> jumpToQueueIndex(int index) async {
    if (index < 0 || index >= _musicService.queue.length) return;
    await _musicService.seekToQueueIndex(index);
    await _syncCurrentSongWithQueue(addRecent: true);
    await _persistPlaybackSnapshot();
  }

  Future<void> removeQueueItem(int index) async {
    await _musicService.removeQueueItem(index);
    await _syncCurrentSongWithQueue();
    await _persistPlaybackSnapshot();
  }

  Future<void> moveQueueItem(int oldIndex, int newIndex) async {
    await _musicService.moveQueueItem(oldIndex, newIndex);
    await _syncCurrentSongWithQueue();
    await _persistPlaybackSnapshot();
  }

  Future<void> setVolume(double value) => _musicService.setVolume(value);

  Future<LyricsDocument?> loadLyrics(BrutalSong song) {
    final cached = _lyricsCache[song.id];
    if (_lyricsCache.containsKey(song.id)) {
      return SynchronousFuture(cached);
    }

    final existing = _lyricsRequests[song.id];
    if (existing != null) return existing;

    final future = _lyricsService
        .loadLyrics(song)
        .then((document) {
          _lyricsCache[song.id] = document;
          _lyricsRequests.remove(song.id);
          return document;
        })
        .catchError((error) {
          _lyricsRequests.remove(song.id);
          throw error;
        });
    _lyricsRequests[song.id] = future;
    return future;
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

  Future<void> toggleFavorite(BrutalSong song) async {
    await _rememberSong(song);
    final songId = song.id;
    if (_favoriteIds.contains(songId)) {
      _favoriteIds.remove(songId);
    } else {
      _favoriteIds.add(songId);
    }
    notifyListeners();
    await _storageService.saveFavorites(_favoriteIds);
  }

  bool isFavorite(String songId) => _favoriteIds.contains(songId);

  Future<void> createPlaylist(String name) async {
    final cleanName = name.trim();
    if (cleanName.isEmpty) return;
    final playlist = PlaylistModel(
      id: DateTime.now().microsecondsSinceEpoch.toString(),
      name: cleanName,
      songIds: const [],
      createdAt: DateTime.now(),
    );
    _playlists = [..._playlists, playlist];
    notifyListeners();
    await _storageService.savePlaylists(_playlists);
  }

  Future<void> deletePlaylist(String playlistId) async {
    _playlists = _playlists.where((item) => item.id != playlistId).toList();
    notifyListeners();
    await _storageService.savePlaylists(_playlists);
  }

  Future<void> addSongToPlaylist(String playlistId, BrutalSong song) async {
    await _rememberSong(song);
    final songId = song.id;
    _playlists = [
      for (final playlist in _playlists)
        if (playlist.id == playlistId && !playlist.songIds.contains(songId))
          playlist.copyWith(songIds: [...playlist.songIds, songId])
        else
          playlist,
    ];
    notifyListeners();
    await _storageService.savePlaylists(_playlists);
  }

  Future<void> removeSongFromPlaylist(String playlistId, String songId) async {
    _playlists = [
      for (final playlist in _playlists)
        if (playlist.id == playlistId)
          playlist.copyWith(
            songIds: playlist.songIds.where((id) => id != songId).toList(),
          )
        else
          playlist,
    ];
    notifyListeners();
    await _storageService.savePlaylists(_playlists);
  }

  List<BrutalSong> songsForPlaylist(PlaylistModel playlist) {
    return [
      for (final id in playlist.songIds)
        if (_resolveSongById(id) != null) _resolveSongById(id)!,
    ];
  }

  Future<void> clearRecentlyPlayed() async {
    _recentlyPlayedIds = [];
    notifyListeners();
    await _storageService.saveRecentlyPlayed(_recentlyPlayedIds);
  }

  Future<void> setDarkMode(bool value) async {
    _isDarkMode = value;
    notifyListeners();
    await _storageService.saveDarkMode(value);
  }

  Future<void> setAccentIndex(int value) async {
    _accentIndex = value.clamp(0, AppTheme.palettes.length - 1);
    notifyListeners();
    await _storageService.saveAccentIndex(_accentIndex);
  }

  Future<void> setShuffleDefault(bool value) async {
    _shuffleDefault = value;
    notifyListeners();
    await _storageService.saveShuffleDefault(value);
  }

  Future<void> setShowAudioInfoPanel(bool value) async {
    await _updateAudioDisplaySettings(
      _audioDisplaySettings.copyWith(showAudioInfoPanel: value),
    );
  }

  Future<void> setShowHiResBadge(bool value) async {
    await _updateAudioDisplaySettings(
      _audioDisplaySettings.copyWith(showHiResBadge: value),
    );
  }

  Future<void> setShowFileFrequencyInfo(bool value) async {
    await _updateAudioDisplaySettings(
      _audioDisplaySettings.copyWith(showFileFrequencyInfo: value),
    );
  }

  Future<void> setShowOutputFrequencyInfo(bool value) async {
    await _updateAudioDisplaySettings(
      _audioDisplaySettings.copyWith(showOutputFrequencyInfo: value),
    );
  }

  Future<void> setShowSongListBadges(bool value) async {
    await _updateAudioDisplaySettings(
      _audioDisplaySettings.copyWith(showSongListBadges: value),
    );
  }

  Future<void> setShowBitPerfectWarning(bool value) async {
    await _updateAudioDisplaySettings(
      _audioDisplaySettings.copyWith(showBitPerfectWarning: value),
    );
  }

  Future<void> completeOnboarding() async {
    if (_hasSeenOnboarding) return;
    _hasSeenOnboarding = true;
    notifyListeners();
    await _storageService.saveHasSeenOnboarding(true);
  }

  Future<void> resetOnboarding() async {
    _hasSeenOnboarding = false;
    notifyListeners();
    await _storageService.saveHasSeenOnboarding(false);
  }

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

  Future<void> addMusicFolder(String path) async {
    final cleanPath = path.trim();
    if (cleanPath.isEmpty) return;
    _category = LibraryCategory.all;
    _searchQuery = '';
    _selectedTab = 0;
    final alreadyAdded = _musicFolders.any(
      (folder) => _normalizeFolder(folder) == _normalizeFolder(cleanPath),
    );
    if (!alreadyAdded) {
      _musicFolders = [..._musicFolders, cleanPath];
      notifyListeners();
      await _storageService.saveMusicFolders(_musicFolders);
    }
    await rescanLibrary();
  }

  Future<void> removeMusicFolder(String path) async {
    _musicFolders = _musicFolders
        .where((folder) => _normalizeFolder(folder) != _normalizeFolder(path))
        .toList();
    notifyListeners();
    await _storageService.saveMusicFolders(_musicFolders);
    await rescanLibrary();
  }

  Future<void> clearMusicFolders() async {
    _musicFolders = [];
    notifyListeners();
    await _storageService.saveMusicFolders(_musicFolders);
    await rescanLibrary();
  }

  void _bindPlayer() {
    if (_boundPlayer) return;
    _boundPlayer = true;
    _subscriptions.add(
      // currentIndexStream is the UI source of truth for gapless playback
      // because the native playlist advances tracks on its own.
      _musicService.currentIndexStream.listen((index) {
        if (index == null || index < 0 || index >= _musicService.queue.length) {
          if (_musicService.queue.isEmpty && _currentSong != null) {
            _currentSong = null;
            _currentAudioFileInfo = null;
            notifyListeners();
            unawaited(_storageService.clearPlaybackSnapshot());
          }
          return;
        }
        final song = _musicService.queue[index];
          if (_currentSong?.id != song.id) {
          _currentSong = song;
          _currentAudioFileInfo = _audioInfoCache[song.id];
          notifyListeners();
          unawaited(_addRecentlyPlayed(song));
          unawaited(loadAudioInfoForSong(song));
          unawaited(_prefetchNextSong());
          unawaited(_extractArtColors(song));
        }
        unawaited(_persistPlaybackSnapshot());
      }),
    );
  }

  Future<void> _prefetchNextSong() async {
    final queue = _musicService.queue;
    final currentIndex = _musicService.currentQueueIndex ?? 0;
    final nextIndex = currentIndex + 1;

    if (nextIndex >= queue.length) return;

    final nextSong = queue[nextIndex];
    if (nextSong.id.startsWith('js:') &&
        (nextSong.data.isEmpty ||
            (!nextSong.data.startsWith('http://') &&
                !nextSong.data.startsWith('https://')))) {
      try {
        final fetched = await _jioSaavnService.fetchSongById(nextSong.id);
        if (fetched != null && fetched.data.isNotEmpty) {
          await _musicService.updateQueueItem(nextIndex, fetched);
        }
      } catch (_) {
        // Ignore fetch errors during prefetch
      }
    }
  }

  void _bindOutputInfo() {
    _subscriptions.add(
      _audioInfoService.outputDeviceInfoStream.listen((info) {
        _outputDeviceInfo = info;
        notifyListeners();
      }),
    );
  }

  Future<void> _syncCurrentSongWithQueue({bool addRecent = false}) async {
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

  Future<void> _addRecentlyPlayed(BrutalSong song) async {
    await _rememberSong(song);
    if (_lastRecentId == song.id) return;
    _lastRecentId = song.id;
    _recentlyPlayedIds = [
      song.id,
      ..._recentlyPlayedIds.where((id) => id != song.id),
    ].take(30).toList();
    notifyListeners();
    await _storageService.saveRecentlyPlayed(_recentlyPlayedIds);
  }

  Future<void> _restoreSavedPlaybackSnapshot() async {
    final snapshot = _pendingPlaybackSnapshot;
    _pendingPlaybackSnapshot = null;
    if (snapshot == null || snapshot.queue.isEmpty) return;

    final libraryById = {for (final song in _songs) song.id: song};
    final restoredQueue = <BrutalSong>[];

    for (final savedSong in snapshot.queue) {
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
      await _storageService.clearPlaybackSnapshot();
      return;
    }

    final targetIndex = snapshot.currentIndex.clamp(
      0,
      restoredQueue.length - 1,
    );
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

  Future<void> _persistPlaybackSnapshot() async {
    final queue = _musicService.queue;
    final index = _musicService.currentQueueIndex;
    if (queue.isEmpty || index == null || index < 0 || index >= queue.length) {
      await _storageService.clearPlaybackSnapshot();
      return;
    }

    await _storageService.savePlaybackSnapshot(
      PlaybackSnapshot(queue: queue, currentIndex: index),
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
    final cached = _audioInfoCache[song.id];
    if (_audioInfoCache.containsKey(song.id)) {
      return SynchronousFuture(cached);
    }

    final existing = _audioInfoRequests[song.id];
    if (existing != null) return existing;

    final source = song.data.isNotEmpty ? song.data : song.uri;
    final future = _audioInfoService
        .getAudioFileInfo(source)
        .then((info) {
          _audioInfoCache[song.id] = info;
          _audioInfoRequests.remove(song.id);
          if (_currentSong?.id == song.id) {
            _currentAudioFileInfo = info;
            notifyListeners();
          }
          return info;
        })
        .catchError((error) {
          _audioInfoRequests.remove(song.id);
          _audioInfoCache[song.id] = AudioFileInfo(
            codec: song.fileExtension.toUpperCase(),
            container: song.fileExtension.toUpperCase(),
            fileSizeBytes: 0,
            isHiRes: false,
            isLossless: false,
            isDsd: false,
            isMqa: false,
            availabilityReason: 'Audio details unavailable: $error',
          );
          if (_currentSong?.id == song.id) {
            _currentAudioFileInfo = _audioInfoCache[song.id];
            notifyListeners();
          }
          return _audioInfoCache[song.id];
        });
    _audioInfoRequests[song.id] = future;
    return future;
  }

  Future<void> refreshOutputInfo() async {
    _outputDeviceInfo = await _audioInfoService.getOutputDeviceInfo();
    _hiResOutputSupported = await _audioInfoService.isHiResOutputSupported();
    notifyListeners();
  }

  Future<void> _updateAudioDisplaySettings(
    AudioDisplaySettings nextSettings,
  ) async {
    _audioDisplaySettings = nextSettings;
    notifyListeners();
    await _storageService.saveAudioDisplaySettings(nextSettings);
  }

  void _dropMissingSongIds() {
    final ids = {..._songs.map((song) => song.id), ..._savedSongsById.keys};
    _favoriteIds = _favoriteIds.intersection(ids);
    _recentlyPlayedIds = _recentlyPlayedIds
        .where((id) => ids.contains(id))
        .toList();
    _playlists = [
      for (final playlist in _playlists)
        playlist.copyWith(
          songIds: playlist.songIds.where((id) => ids.contains(id)).toList(),
        ),
    ];
    unawaited(_storageService.saveFavorites(_favoriteIds));
    unawaited(_storageService.saveRecentlyPlayed(_recentlyPlayedIds));
    unawaited(_storageService.savePlaylists(_playlists));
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

  BrutalSong? _resolveSongById(String id) {
    for (final song in _songs) {
      if (song.id == id) return song;
    }
    return _savedSongsById[id];
  }

  Future<void> _rememberSong(BrutalSong song) async {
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
        existing.imageUrl == song.imageUrl) {
      return;
    }
    _savedSongsById[song.id] = song;
    await _storageService.saveSavedSongs(_savedSongsById);
  }

  String _normalizeFolder(String value) {
    return value
        .replaceAll('\\', '/')
        .replaceAll(RegExp('/+'), '/')
        .replaceAll(RegExp(r'/$'), '')
        .toLowerCase();
  }

  // ---------------------------------------------------------------------------
  // Dynamic art color extraction
  // ---------------------------------------------------------------------------

  Future<void> _extractArtColors(BrutalSong song) async {
    if (_lastExtractedSongId == song.id) return;
    _lastExtractedSongId = song.id;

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
          final codec = await ui.instantiateImageCodec(
            artworkBytes,
            targetWidth: 200,
            targetHeight: 200,
          );
          final frame = await codec.getNextFrame();
          palette = await PaletteGenerator.fromImage(frame.image);
        }
      }

      if (palette == null || _lastExtractedSongId != song.id) return;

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
    }
  }

  @override
  void dispose() {
    for (final subscription in _subscriptions) {
      subscription.cancel();
    }
    _jioSaavnService.close();
    _lyricsService.close();
    unawaited(_musicService.dispose());
    super.dispose();
  }
}
