import 'dart:async';

import 'package:audio_service/audio_service.dart';
import 'package:just_audio/just_audio.dart';
import 'package:rxdart/rxdart.dart';

import '../models/song_model.dart';
import 'media_catalog.dart';
import 'music_service.dart';

/// Publishes the single-deck player to Android's MediaSession and routes system
/// transport controls back to the same player used by the Flutter UI.
class BackgroundMusicHandler extends BaseAudioHandler {
  BackgroundMusicHandler({MusicService? musicService, MediaCatalog? catalog})
    : musicService = musicService ?? MusicService(),
      catalog = catalog ?? MutableMediaCatalog() {
    _subscriptions.addAll([
      this.musicService.currentIndexStream.listen((_) {
        final previousQueueRevision = _publishedQueueRevision;
        _clearPlaybackErrorForNewGeneration();
        _publishQueueAndItem();
        _publishState();
        _notifyChildrenChanged(<String>{
          queueRootId,
          AudioService.recentRootId,
          if (previousQueueRevision != this.musicService.queueRevision)
            MediaCatalog.rootId,
        });
      }),
      this.musicService.playingStream.listen((_) => _publishState()),
      this.musicService.durationStream.listen(_publishDuration),
      this.musicService.playbackModeStream.listen((_) => _publishState()),
      this.musicService.processingStateStream.listen((_) {
        _clearPlaybackErrorForNewGeneration();
        _publishState();
      }),
      this.musicService.playbackErrorStream.listen((error) {
        _playbackError = error;
        _playbackErrorGeneration = this.musicService.activePlaybackGeneration;
        _publishState();
      }),
      this.catalog.revisionStream.listen((_) => _notifyChildrenChanged()),
    ]);
    _publishQueueAndItem();
    _publishState();
  }

  static const String queueRootId = 'brutalbeats:queue';
  static const String emptyMediaItemId = 'brutalbeats:empty';
  static const String _queueItemPrefix = 'brutalbeats:queue-item:';
  static const String _pageKey = 'android.media.browse.extra.PAGE';
  static const String _pageSizeKey = 'android.media.browse.extra.PAGE_SIZE';

  final MusicService musicService;
  final MediaCatalog catalog;
  final List<StreamSubscription<dynamic>> _subscriptions = [];
  final Map<String, BehaviorSubject<Map<String, dynamic>>>
  _childrenChangesByParent = <String, BehaviorSubject<Map<String, dynamic>>>{};
  final Map<String, int> _childrenRevisions = <String, int>{};
  bool _isDisposed = false;
  MusicPlaybackException? _playbackError;
  int? _playbackErrorGeneration;
  int? _publishedQueueRevision;
  List<MediaItem> _publishedQueueItems = const <MediaItem>[];
  Map<String, int> _queueIndexesByMediaId = const <String, int>{};

  @override
  ValueStream<Map<String, dynamic>> subscribeToChildren(String parentMediaId) {
    return _childrenChangesByParent
        .putIfAbsent(
          parentMediaId,
          () => BehaviorSubject<Map<String, dynamic>>.seeded(<String, dynamic>{
            'parentMediaId': parentMediaId,
            'revision': _childrenRevisions[parentMediaId] ?? 0,
          }),
        )
        .stream;
  }

  @override
  Future<List<MediaItem>> getChildren(
    String parentMediaId, [
    Map<String, dynamic>? options,
  ]) async {
    return switch (parentMediaId) {
      MediaCatalog.rootId => _rootBrowserItems(options),
      AudioService.recentRootId => _page(_recentBrowserItems(), options),
      queueRootId => _queueBrowserItems(options),
      _ => _catalogBrowserItems(parentMediaId, options),
    };
  }

  @override
  Future<MediaItem?> getMediaItem(String mediaId) async {
    if (mediaId == queueRootId) return _queueFolder();

    final songs = musicService.queue;
    final queueIndex = _queueIndexFromMediaId(mediaId, songs);
    if (queueIndex != null) return _queueBrowserItem(queueIndex, songs);
    if (mediaId.startsWith(_queueItemPrefix)) return null;

    final entry = catalog.itemById(mediaId);
    if (entry != null) return _catalogItem(entry);

    return null;
  }

  @override
  Future<List<MediaItem>> search(
    String query, [
    Map<String, dynamic>? extras,
  ]) async {
    final pagination = _pagination(extras);
    if (pagination.limit == 0) return const <MediaItem>[];
    final results = <MediaItem>[];
    final seenSongIds = <String>{};
    var matchIndex = 0;
    final catalogLimit = pagination.limit == null
        ? null
        : pagination.offset + pagination.limit!;
    for (final entry in catalog.search(query, limit: catalogLimit)) {
      final song = entry.song;
      if (song == null || !seenSongIds.add(song.id)) continue;
      if (matchIndex >= pagination.offset) {
        results.add(_catalogItem(entry));
        if (pagination.limit != null && results.length == pagination.limit) {
          return List<MediaItem>.unmodifiable(results);
        }
      }
      matchIndex++;
    }
    final songs = musicService.queue;
    for (var index = 0; index < songs.length; index++) {
      final song = songs[index];
      if (!song.matches(query) || !seenSongIds.add(song.id)) continue;
      if (matchIndex >= pagination.offset) {
        results.add(_queueBrowserItem(index, songs));
        if (pagination.limit != null && results.length == pagination.limit) {
          break;
        }
      }
      matchIndex++;
    }
    return List<MediaItem>.unmodifiable(results);
  }

  @override
  Future<void> playFromMediaId(
    String mediaId, [
    Map<String, dynamic>? extras,
  ]) async {
    final songs = musicService.queue;
    final queueIndex = _queueIndexFromMediaId(mediaId, songs);
    if (queueIndex != null) {
      await _playQueueIndex(
        queueIndex,
        expectedQueueRevision: musicService.queueRevision,
        expectedSongId: songs[queueIndex].id,
      );
      return;
    }
    if (mediaId.startsWith(_queueItemPrefix)) return;

    final selection = catalog.resolve(mediaId);
    if (selection != null) {
      if (selection.songs.isEmpty ||
          selection.index < 0 ||
          selection.index >= selection.songs.length) {
        return;
      }
      await musicService.playQueue(
        selection.songs,
        initialIndex: selection.index,
      );
      _publishQueueAndItem();
      _publishState();
      return;
    }
  }

  @override
  Future<void> playFromSearch(
    String query, [
    Map<String, dynamic>? extras,
  ]) async {
    if (query.trim().isEmpty) {
      await play();
      return;
    }
    final matches = await search(query, extras);
    if (matches.isNotEmpty) await playFromMediaId(matches.first.id, extras);
  }

  @override
  Future<void> playMediaItem(MediaItem mediaItem) =>
      playFromMediaId(mediaItem.id, mediaItem.extras);

  @override
  Future<void> play() async {
    _clearPlaybackError();
    await musicService.play();
    _publishState();
  }

  @override
  Future<void> pause() async {
    await musicService.pause();
    _publishState();
  }

  @override
  Future<void> stop() async {
    _clearPlaybackError();
    await musicService.stop();
    _publishState();
  }

  @override
  Future<void> seek(Duration position) async {
    await musicService.seek(position);
    _publishState();
  }

  @override
  Future<void> skipToNext() async {
    await musicService.next();
    _publishQueueAndItem();
    _publishState();
  }

  @override
  Future<void> skipToPrevious() async {
    await musicService.previous();
    _publishQueueAndItem();
    _publishState();
  }

  @override
  Future<void> skipToQueueItem(int index) async {
    await musicService.seekToQueueIndex(index);
    _publishQueueAndItem();
    _publishState();
  }

  @override
  Future<void> setShuffleMode(AudioServiceShuffleMode shuffleMode) async {
    await musicService.setShuffle(shuffleMode != AudioServiceShuffleMode.none);
    _publishState();
  }

  @override
  Future<void> setRepeatMode(AudioServiceRepeatMode repeatMode) async {
    final target = switch (repeatMode) {
      AudioServiceRepeatMode.one => RepeatMode.one,
      AudioServiceRepeatMode.all ||
      AudioServiceRepeatMode.group => RepeatMode.all,
      AudioServiceRepeatMode.none => RepeatMode.off,
    };
    for (var i = 0; i < RepeatMode.values.length; i++) {
      if (musicService.repeatMode == target) break;
      await musicService.cycleRepeat();
    }
    _publishState();
  }

  /// Cancels this handler's stream listeners. The shared [MusicService]
  /// remains owned by the application and is intentionally not disposed here.
  Future<void> dispose() async {
    if (_isDisposed) return;
    _isDisposed = true;
    await Future.wait([
      for (final subscription in _subscriptions) subscription.cancel(),
    ]);
    _subscriptions.clear();
    await Future.wait([
      for (final subject in _childrenChangesByParent.values) subject.close(),
    ]);
    _childrenChangesByParent.clear();
  }

  void _notifyChildrenChanged([Set<String>? parentMediaIds]) {
    if (_isDisposed) return;
    final targets =
        parentMediaIds ?? _childrenChangesByParent.keys.toList(growable: false);
    for (final parentMediaId in targets) {
      final subject = _childrenChangesByParent[parentMediaId];
      if (subject == null || subject.isClosed) continue;
      final revision = (_childrenRevisions[parentMediaId] ?? 0) + 1;
      _childrenRevisions[parentMediaId] = revision;
      subject.add(<String, dynamic>{
        'parentMediaId': parentMediaId,
        'revision': revision,
      });
    }
  }

  Future<void> _playQueueIndex(
    int index, {
    required int expectedQueueRevision,
    required String expectedSongId,
  }) async {
    final played = await musicService.playQueueOccurrence(
      expectedQueueRevision: expectedQueueRevision,
      index: index,
      expectedSongId: expectedSongId,
    );
    if (!played) return;
    _publishQueueAndItem();
    _publishState();
  }

  MediaItem _queueFolder() => MediaItem(
    id: queueRootId,
    title: 'Queue',
    playable: false,
    extras: {'childCount': musicService.queue.length},
  );

  List<MediaItem> _rootBrowserItems(Map<String, dynamic>? options) {
    final entries = catalog.childrenOf(MediaCatalog.rootId);
    final window = _pageWindow(entries.length + 1, options);
    return List<MediaItem>.unmodifiable(<MediaItem>[
      for (var index = window.start; index < window.end; index++)
        index == 0 ? _queueFolder() : _catalogItem(entries[index - 1]),
    ]);
  }

  List<MediaItem> _queueBrowserItems(Map<String, dynamic>? options) {
    final songs = musicService.queue;
    _ensureQueueProjection(songs);
    final window = _pageWindow(songs.length, options);
    return List<MediaItem>.unmodifiable(<MediaItem>[
      for (var index = window.start; index < window.end; index++)
        _queueBrowserItem(index, songs),
    ]);
  }

  List<MediaItem> _catalogBrowserItems(
    String parentMediaId,
    Map<String, dynamic>? options,
  ) {
    final entries = catalog.childrenOf(parentMediaId);
    final window = _pageWindow(entries.length, options);
    return List<MediaItem>.unmodifiable(<MediaItem>[
      for (var index = window.start; index < window.end; index++)
        _catalogItem(entries[index]),
    ]);
  }

  List<MediaItem> _recentBrowserItems() {
    final songs = musicService.queue;
    final currentIndex = musicService.currentQueueIndex;
    if (currentIndex == null ||
        currentIndex < 0 ||
        currentIndex >= songs.length) {
      return const <MediaItem>[];
    }
    return <MediaItem>[_queueBrowserItem(currentIndex, songs)];
  }

  MediaItem _queueBrowserItem(int index, List<BrutalSong> songs) {
    _ensureQueueProjection(songs);
    final item = _publishedQueueItems[index];
    if (index != musicService.currentQueueIndex) return item;
    final duration = musicService.currentDuration;
    if (duration == null || duration <= Duration.zero) return item;
    return item.duration == duration ? item : item.copyWith(duration: duration);
  }

  int? _queueIndexFromMediaId(String mediaId, List<BrutalSong> songs) {
    if (!mediaId.startsWith(_queueItemPrefix)) return null;
    _ensureQueueProjection(songs);
    return _queueIndexesByMediaId[mediaId];
  }

  String _queueMediaId(int revision, int index, String songId) =>
      MediaCatalog.opaqueId('queue-item', <String>[
        revision.toString(),
        index.toString(),
        songId,
      ]);

  MediaItem _catalogItem(MediaCatalogEntry entry) {
    final song = entry.song;
    if (song == null) {
      return MediaItem(
        id: entry.id,
        title: entry.title,
        playable: false,
        extras: {if (entry.childCount != null) 'childCount': entry.childCount!},
      );
    }
    return _toMediaItem(song, id: entry.id);
  }

  List<MediaItem> _page(List<MediaItem> items, Map<String, dynamic>? options) {
    final window = _pageWindow(items.length, options);
    if (window.start == 0 && window.end == items.length) {
      return List<MediaItem>.unmodifiable(items);
    }
    return List<MediaItem>.unmodifiable(
      items.sublist(window.start, window.end),
    );
  }

  ({int start, int end}) _pageWindow(
    int length,
    Map<String, dynamic>? options,
  ) {
    final pagination = _pagination(options);
    final limit = pagination.limit;
    if (limit == null) return (start: 0, end: length);
    if (limit == 0 || pagination.offset >= length) {
      return (start: 0, end: 0);
    }
    return (
      start: pagination.offset,
      end: (pagination.offset + limit).clamp(0, length),
    );
  }

  ({int offset, int? limit}) _pagination(Map<String, dynamic>? options) {
    if (options == null) return (offset: 0, limit: null);
    final page = options[_pageKey];
    final pageSize = options[_pageSizeKey];
    if (page is! int || pageSize is! int) {
      return (offset: 0, limit: null);
    }
    if (page < 0 || pageSize <= 0) return (offset: 0, limit: 0);
    return (offset: page * pageSize, limit: pageSize);
  }

  void _publishQueueAndItem() {
    final songs = musicService.queue;
    final currentIndex = musicService.currentQueueIndex;
    _ensureQueueProjection(songs);
    mediaItem.add(
      currentIndex != null && currentIndex >= 0 && currentIndex < songs.length
          ? _queueBrowserItem(currentIndex, songs)
          : _emptyMediaItem(),
    );
  }

  MediaItem _emptyMediaItem() => const MediaItem(
    id: emptyMediaItemId,
    title: 'Brutal Beats',
    playable: false,
    extras: <String, dynamic>{'empty': true},
  );

  void _ensureQueueProjection(List<BrutalSong> songs) {
    final queueRevision = musicService.queueRevision;
    if (_publishedQueueRevision == queueRevision &&
        _publishedQueueItems.length == songs.length) {
      return;
    }

    final items = <MediaItem>[];
    final indexes = <String, int>{};
    for (var index = 0; index < songs.length; index++) {
      final song = songs[index];
      final item = _toMediaItem(
        song,
        id: _queueMediaId(queueRevision, index, song.id),
        duration: song.duration,
        additionalExtras: <String, dynamic>{'queueIndex': index},
      );
      items.add(item);
      indexes[item.id] = index;
    }

    _publishedQueueItems = List<MediaItem>.unmodifiable(items);
    _queueIndexesByMediaId = Map<String, int>.unmodifiable(indexes);
    _publishedQueueRevision = queueRevision;
    queue.add(_publishedQueueItems);
  }

  void _publishDuration(Duration? duration) {
    if (duration == null || duration <= Duration.zero) return;
    final current = mediaItem.value;
    if (current == null || current.duration == duration) return;
    mediaItem.add(current.copyWith(duration: duration));
    _publishState();
  }

  void _publishState() {
    final songs = musicService.queue;
    final error = _playbackError;
    final controls = <MediaControl>[
      if (songs.length > 1) MediaControl.skipToPrevious,
      musicService.isPlaying ? MediaControl.pause : MediaControl.play,
      if (songs.length > 1) MediaControl.skipToNext,
    ];
    playbackState.add(
      PlaybackState(
        controls: controls,
        systemActions: const {MediaAction.seek},
        androidCompactActionIndices: [
          for (var i = 0; i < controls.length && i < 3; i++) i,
        ],
        processingState: _audioProcessingState(songs),
        errorCode: error == null ? null : 1,
        errorMessage: error?.message,
        playing: musicService.isPlaying,
        updatePosition: musicService.currentPosition,
        speed: 1,
        queueIndex: musicService.currentQueueIndex,
        shuffleMode: musicService.isShuffleEnabled
            ? AudioServiceShuffleMode.all
            : AudioServiceShuffleMode.none,
        repeatMode: switch (musicService.repeatMode) {
          RepeatMode.off => AudioServiceRepeatMode.none,
          RepeatMode.all => AudioServiceRepeatMode.all,
          RepeatMode.one => AudioServiceRepeatMode.one,
        },
      ),
    );
  }

  MediaItem _toMediaItem(
    BrutalSong song, {
    required String id,
    Duration? duration,
    Map<String, dynamic> additionalExtras = const <String, dynamic>{},
  }) {
    final artUri = Uri.tryParse(song.imageUrl);
    final safeArtUri =
        artUri != null &&
            artUri.scheme.toLowerCase() == 'https' &&
            artUri.host.isNotEmpty &&
            artUri.userInfo.isEmpty
        ? artUri
        : null;
    return MediaItem(
      id: id,
      title: song.title,
      album: song.album,
      artist: song.artist,
      duration: duration == null || duration <= Duration.zero ? null : duration,
      artUri: safeArtUri,
      // MediaBrowserService is exported so Android Auto can connect. Never
      // expose local filesystem paths or source URLs to arbitrary clients.
      extras: additionalExtras.isEmpty
          ? null
          : <String, dynamic>{...additionalExtras},
    );
  }

  AudioProcessingState _audioProcessingState(List<BrutalSong> songs) {
    if (_playbackError != null) return AudioProcessingState.error;
    if (songs.isEmpty || musicService.isStopped) {
      return AudioProcessingState.idle;
    }
    return switch (musicService.processingState) {
      ProcessingState.idle ||
      ProcessingState.loading => AudioProcessingState.loading,
      ProcessingState.buffering => AudioProcessingState.buffering,
      ProcessingState.ready => AudioProcessingState.ready,
      ProcessingState.completed => AudioProcessingState.completed,
    };
  }

  void _clearPlaybackErrorForNewGeneration() {
    if (_playbackError != null &&
        _playbackErrorGeneration != musicService.activePlaybackGeneration) {
      _clearPlaybackError();
    }
  }

  void _clearPlaybackError() {
    _playbackError = null;
    _playbackErrorGeneration = null;
  }
}
