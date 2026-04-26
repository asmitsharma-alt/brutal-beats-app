import 'dart:io';

import 'package:audio_service/audio_service.dart';
import 'package:audio_session/audio_session.dart';
import 'package:just_audio/just_audio.dart';
import 'package:on_audio_query/on_audio_query.dart' as query;

import '../models/song_model.dart';

class MusicService {
  MusicService()
    : _player = AudioPlayer(
        handleInterruptions: true,
        handleAudioSessionActivation: true,
        androidApplyAudioAttributes: true,
        // Gapless playback depends on the native engine preparing upcoming
        // items ahead of time, so we keep lazy preparation disabled.
        useLazyPreparation: false,
        shuffleOrder: DefaultShuffleOrder(),
      );

  static const Set<String> _supportedExtensions = {
    'aac',
    'aif',
    'aifc',
    'aiff',
    'alac',
    'dff',
    'dsf',
    'flac',
    'm4a',
    'mp3',
    'ogg',
    'opus',
    'wav',
  };

  final AudioPlayer _player;
  final query.OnAudioQuery _audioQuery = query.OnAudioQuery();

  // This single playlist object stays attached to the same player for the full
  // app session. Queue changes happen by mutating it in place only.
  // ignore: deprecated_member_use
  final ConcatenatingAudioSource _playlist = ConcatenatingAudioSource(
    useLazyPreparation: false,
    shuffleOrder: DefaultShuffleOrder(),
    children: <AudioSource>[],
  );

  final List<BrutalSong> _queue = <BrutalSong>[];

  Future<void>? _initializing;
  bool _playlistAttached = false;
  bool _disposed = false;
  double _volume = 1;
  LoopMode _loopMode = LoopMode.off;
  bool _shuffleEnabled = false;

  List<BrutalSong> get queue => List.unmodifiable(_queue);
  int? get currentQueueIndex => _queue.isEmpty ? null : _player.currentIndex;
  Duration get currentPosition => _player.position;
  Duration? get currentDuration {
    final duration = _player.duration;
    if (duration != null) return duration;

    final index = currentQueueIndex;
    if (index == null || index < 0 || index >= _queue.length) return null;

    final queuedDuration = _queue[index].duration;
    return queuedDuration == Duration.zero ? null : queuedDuration;
  }

  bool get isPlaying => _player.playing;
  double get currentVolume => _volume;
  LoopMode get currentLoopMode => _loopMode;
  bool get isShuffleEnabled => _shuffleEnabled;

  Stream<bool> get playingStream => _player.playingStream;
  Stream<Duration> get positionStream => _player.positionStream;
  Stream<Duration?> get durationStream => _player.durationStream;
  Stream<int?> get currentIndexStream => _player.currentIndexStream;
  Stream<PlayerState> get playerStateStream => _player.playerStateStream;
  Stream<LoopMode> get loopModeStream => _player.loopModeStream;
  Stream<bool> get shuffleModeEnabledStream => _player.shuffleModeEnabledStream;
  Stream<double> get volumeStream => _player.volumeStream;

  Future<void> initialize() => _initializing ??= _initializeInternal();

  Future<void> _initializeInternal() async {
    final session = await AudioSession.instance;
    await session.configure(const AudioSessionConfiguration.music());

    await _player.setLoopMode(_loopMode);
    await _player.setVolume(_volume);
  }

  Future<bool> requestAudioPermission() async {
    if (_disposed) return false;
    return _audioQuery.checkAndRequest(retryRequest: true);
  }

  Future<List<BrutalSong>> scanSongs({
    List<String> folderPaths = const <String>[],
  }) async {
    await initialize();

    if (folderPaths.isNotEmpty) {
      return _scanSelectedFolders(folderPaths);
    }

    final songs = await _audioQuery.querySongs();
    final mapped = <String, BrutalSong>{};

    for (final song in songs) {
      if (!_isSupportedAudioModel(song)) continue;
      final mappedSong = BrutalSong.fromAudio(song);
      if (mappedSong.uri.isEmpty && mappedSong.data.isEmpty) continue;
      mapped[mappedSong.id] = mappedSong;
    }

    final results = mapped.values.toList();
    results.sort(_compareSongs);
    return results;
  }

  Future<List<BrutalSong>> _scanSelectedFolders(
    List<String> folderPaths,
  ) async {
    final mapped = <String, BrutalSong>{};

    for (final folderPath in folderPaths) {
      final directory = Directory(folderPath);
      if (!await directory.exists()) continue;

      await for (final entity in directory.list(
        recursive: true,
        followLinks: false,
      )) {
        if (entity is! File) continue;
        if (!_isSupportedAudioPath(entity.path)) continue;
        final song = BrutalSong.fromFilePath(entity.path);
        mapped[song.id] = song;
      }
    }

    final results = mapped.values.toList();
    results.sort(_compareSongs);
    return results;
  }

  Future<void> playQueue(List<BrutalSong> songs, {int initialIndex = 0}) async {
    await loadQueue(songs, initialIndex: initialIndex, autoPlay: true);
  }

  Future<void> loadQueue(
    List<BrutalSong> songs, {
    int initialIndex = 0,
    bool autoPlay = false,
  }) async {
    await initialize();
    if (songs.isEmpty) {
      await clearQueue();
      return;
    }

    final targetIndex = initialIndex.clamp(0, songs.length - 1);
    final sources = [for (final song in songs) _audioSourceFor(song)];

    _queue
      ..clear()
      ..addAll(songs);

    if (_playlistAttached) {
      // We never replace the playlist object after it is attached. The queue is
      // refreshed by mutating the existing ConcatenatingAudioSource in place.
      await _player.pause();
      if (_playlist.children.isNotEmpty) {
        await _playlist.clear();
      }
      await _playlist.addAll(sources);
      await _player.seek(Duration.zero, index: targetIndex);
    } else {
      await _playlist.addAll(sources);
      await _player.setAudioSource(
        _playlist,
        preload: true,
        initialIndex: targetIndex,
        initialPosition: Duration.zero,
      );
      _playlistAttached = true;
    }

    await _player.setLoopMode(_loopMode);
    if (_shuffleEnabled && _queue.length > 1) {
      await _player.shuffle();
      await _player.setShuffleModeEnabled(true);
    } else {
      await _player.setShuffleModeEnabled(false);
    }

    if (autoPlay) {
      await _player.play();
    } else {
      await _player.pause();
    }
  }

  Future<void> togglePlayPause() async {
    await initialize();
    if (_queue.isEmpty) return;

    if (_player.playing) {
      await _player.pause();
      return;
    }

    if (_player.processingState == ProcessingState.completed) {
      await _player.seek(Duration.zero, index: currentQueueIndex ?? 0);
    }

    await _player.play();
  }

  Future<void> next() async {
    await initialize();
    if (_queue.isEmpty) return;

    if (_player.hasNext) {
      await _player.seekToNext();
    } else if (_loopMode == LoopMode.all && _queue.isNotEmpty) {
      await _player.seek(Duration.zero, index: 0);
    } else {
      return;
    }

    if (!_player.playing) {
      await _player.play();
    }
  }

  Future<void> previous() async {
    await initialize();
    if (_queue.isEmpty) return;

    if (_player.hasPrevious) {
      await _player.seekToPrevious();
    } else {
      await _player.seek(Duration.zero, index: currentQueueIndex ?? 0);
    }

    if (!_player.playing) {
      await _player.play();
    }
  }

  Future<void> seek(Duration position) async {
    await initialize();
    if (_queue.isEmpty) return;
    await _player.seek(position);
  }

  Future<void> seekToQueueIndex(int index) async {
    await initialize();
    if (index < 0 || index >= _queue.length) return;

    await _player.seek(Duration.zero, index: index);
    if (!_player.playing) {
      await _player.play();
    }
  }

  Future<void> addQueueItem(BrutalSong song) async {
    await insertQueueItem(_queue.length, song);
  }

  Future<void> insertQueueItem(int index, BrutalSong song) async {
    await initialize();

    if (!_playlistAttached && _queue.isEmpty) {
      await playQueue([song]);
      return;
    }

    final targetIndex = index.clamp(0, _queue.length);
    _queue.insert(targetIndex, song);
    await _playlist.insert(targetIndex, _audioSourceFor(song));
  }

  Future<void> removeQueueItem(int index) async {
    await initialize();
    if (index < 0 || index >= _queue.length) return;

    if (_queue.length == 1) {
      await clearQueue();
      return;
    }

    _queue.removeAt(index);
    await _playlist.removeAt(index);
  }

  Future<void> updateQueueItem(int index, BrutalSong song) async {
    await initialize();
    if (index < 0 || index >= _queue.length) return;

    _queue[index] = song;
    // Remove the old source and insert the new one
    await _playlist.removeAt(index);
    await _playlist.insert(index, _audioSourceFor(song));
  }

  Future<void> moveQueueItem(int oldIndex, int newIndex) async {
    await initialize();
    if (oldIndex < 0 || oldIndex >= _queue.length) return;
    if (newIndex < 0 || newIndex >= _queue.length) return;
    if (oldIndex == newIndex) return;

    final song = _queue.removeAt(oldIndex);
    _queue.insert(newIndex, song);
    await _playlist.move(oldIndex, newIndex);
  }

  Future<void> clearQueue() async {
    await initialize();

    await _player.stop();
    _queue.clear();

    if (_playlist.children.isNotEmpty) {
      await _playlist.clear();
    }
  }

  Future<void> setVolume(double value) async {
    await initialize();
    final nextVolume = value.clamp(0, 1).toDouble();
    _volume = nextVolume;
    await _player.setVolume(nextVolume);
  }

  Future<void> setShuffle(bool enabled) async {
    await initialize();

    final nextValue = enabled && _queue.length > 1;
    _shuffleEnabled = nextValue;

    if (nextValue) {
      // just_audio owns the shuffle order internally. We only ask it to build
      // and enable that order instead of managing indices ourselves.
      await _player.shuffle();
    }

    await _player.setShuffleModeEnabled(nextValue);
  }

  Future<void> cycleRepeat() async {
    await initialize();

    _loopMode = switch (_loopMode) {
      LoopMode.off => LoopMode.all,
      LoopMode.all => LoopMode.one,
      LoopMode.one => LoopMode.off,
    };

    await _player.setLoopMode(_loopMode);
  }

  Future<void> dispose() async {
    if (_disposed) return;
    _disposed = true;
    await _player.dispose();
  }

  AudioSource _audioSourceFor(BrutalSong song) {
    return AudioSource.uri(
      _playbackUriFor(song),
      tag: MediaItem(
        id: song.id,
        title: song.title,
        album: song.album,
        artist: song.artist,
        duration: song.duration == Duration.zero ? null : song.duration,
        artUri: _artUriFor(song),
        extras: <String, dynamic>{'data': song.data, 'imageUrl': song.imageUrl},
      ),
    );
  }

  Uri _playbackUriFor(BrutalSong song) {
    final preferred = song.data.isNotEmpty ? song.data : song.uri;
    final parsed = Uri.tryParse(preferred);
    if (parsed != null && parsed.hasScheme) {
      return parsed;
    }

    final fallback = Uri.tryParse(song.uri);
    if (fallback != null && fallback.hasScheme) {
      return fallback;
    }

    return Uri.file(preferred);
  }

  Uri? _artUriFor(BrutalSong song) {
    if (song.imageUrl.isEmpty) return null;
    final parsed = Uri.tryParse(song.imageUrl);
    return parsed != null && parsed.hasScheme ? parsed : null;
  }

  bool _isSupportedAudioModel(query.SongModel song) {
    final extension = song.fileExtension.toLowerCase();
    if (_supportedExtensions.contains(extension)) return true;
    return _isSupportedAudioPath(song.data);
  }

  bool _isSupportedAudioPath(String path) {
    final dotIndex = path.lastIndexOf('.');
    if (dotIndex < 0 || dotIndex == path.length - 1) return false;
    final extension = path.substring(dotIndex + 1).toLowerCase();
    return _supportedExtensions.contains(extension);
  }

  int _compareSongs(BrutalSong left, BrutalSong right) {
    final titleCompare = left.title.toLowerCase().compareTo(
      right.title.toLowerCase(),
    );
    if (titleCompare != 0) return titleCompare;
    return left.artist.toLowerCase().compareTo(right.artist.toLowerCase());
  }
}
