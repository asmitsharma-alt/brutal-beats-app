import 'dart:async';
import 'dart:io';
import 'dart:isolate';
import 'dart:math' as math;

import 'package:audio_session/audio_session.dart';
import 'package:just_audio/just_audio.dart';
import 'package:on_audio_query/on_audio_query.dart' as query;

import '../models/song_model.dart';

/// Repeat behavior for the Dart-managed queue.
enum RepeatMode { off, all, one }

typedef PlaybackModeState = ({RepeatMode repeatMode, bool shuffleEnabled});

/// Observable transition configuration and live preload state.
typedef SeamlessPlaybackState = ({
  Duration crossfadeDuration,
  bool crossfadeAvailable,
  bool nativeGaplessActive,
  int? preloadedQueueIndex,
  bool stopAfterCurrent,
  bool crossfadeInProgress,
});

/// Minimal player boundary used by [MusicService].
///
/// Keeping the queue engine independent from [AudioPlayer] makes its async
/// transition behavior deterministic in tests while production still uses
/// just_audio through [_JustAudioDeck].
abstract interface class MusicDeck {
  Stream<Duration> get positionStream;
  Stream<Duration?> get durationStream;
  Stream<bool> get playingStream;
  Stream<ProcessingState> get processingStateStream;
  Stream<Object> get errorStream;

  Duration get position;
  Duration? get duration;
  bool get playing;
  ProcessingState get processingState;

  Future<void> setSource(Uri uri);
  Future<void> setVolume(double volume);
  Future<void> seek(Duration position);
  Future<void> play();
  Future<void> pause();
  Future<void> stop();
  Future<void> dispose();
}

/// Optional native playlist capability.
///
/// A deck implementing this interface can hand an ordered queue to its native
/// audio engine. The engine can then preload and advance without waiting for a
/// Dart completion callback, which is the only true gapless path exposed by
/// just_audio.
abstract interface class MusicSequenceDeck implements MusicDeck {
  Stream<int?> get sequenceIndexStream;
  int? get sequenceIndex;

  Future<void> setSequence(
    List<Uri> uris, {
    required int initialIndex,
    Duration initialPosition = Duration.zero,
  });

  Future<void> setSequenceLoopMode(LoopMode mode);
}

/// Optional in-place playlist editing supported by just_audio 0.10+.
abstract interface class MutableMusicSequenceDeck implements MusicSequenceDeck {
  Future<void> seekToSequenceIndex(
    int index, {
    Duration position = Duration.zero,
  });

  Future<void> insertSequenceSource(int index, Uri uri);
  Future<void> removeSequenceSourceAt(int index);
  Future<void> moveSequenceSource(int oldIndex, int newIndex);
  Future<void> replaceSequenceSource(int index, Uri uri);
}

class _JustAudioDeck implements MutableMusicSequenceDeck {
  _JustAudioDeck() : _player = AudioPlayer(useLazyPreparation: true);

  final AudioPlayer _player;

  @override
  Stream<Duration> get positionStream => _player.positionStream;
  @override
  Stream<Duration?> get durationStream => _player.durationStream;
  @override
  Stream<bool> get playingStream => _player.playingStream;
  @override
  Stream<ProcessingState> get processingStateStream =>
      _player.processingStateStream;
  @override
  Stream<Object> get errorStream => _player.errorStream;
  @override
  Duration get position => _player.position;
  @override
  Duration? get duration => _player.duration;
  @override
  bool get playing => _player.playing;
  @override
  ProcessingState get processingState => _player.processingState;
  @override
  Stream<int?> get sequenceIndexStream => _player.currentIndexStream;
  @override
  int? get sequenceIndex => _player.currentIndex;

  @override
  Future<void> setSource(Uri uri) async {
    await _player.setAudioSource(AudioSource.uri(uri), preload: true);
  }

  @override
  Future<void> setSequence(
    List<Uri> uris, {
    required int initialIndex,
    Duration initialPosition = Duration.zero,
  }) async {
    await _player.setAudioSources(
      [for (final uri in uris) AudioSource.uri(uri)],
      initialIndex: initialIndex,
      initialPosition: initialPosition,
      preload: true,
    );
  }

  @override
  Future<void> setSequenceLoopMode(LoopMode mode) => _player.setLoopMode(mode);

  @override
  Future<void> seekToSequenceIndex(
    int index, {
    Duration position = Duration.zero,
  }) => _player.seek(position, index: index);

  @override
  Future<void> insertSequenceSource(int index, Uri uri) =>
      _player.insertAudioSource(index, AudioSource.uri(uri));

  @override
  Future<void> removeSequenceSourceAt(int index) =>
      _player.removeAudioSourceAt(index);

  @override
  Future<void> moveSequenceSource(int oldIndex, int newIndex) =>
      _player.moveAudioSource(oldIndex, newIndex);

  @override
  Future<void> replaceSequenceSource(int index, Uri uri) async {
    await _player.removeAudioSourceAt(index);
    await _player.insertAudioSource(index, AudioSource.uri(uri));
  }

  @override
  Future<void> setVolume(double volume) => _player.setVolume(volume);
  @override
  Future<void> seek(Duration position) => _player.seek(position);
  @override
  Future<void> play() => _player.play();
  @override
  Future<void> pause() => _player.pause();
  @override
  Future<void> stop() => _player.stop();
  @override
  Future<void> dispose() => _player.dispose();
}

/// A playback failure surfaced by [MusicService.playbackErrorStream].
class MusicPlaybackException implements Exception {
  const MusicPlaybackException({
    required this.message,
    this.song,
    this.cause,
    this.stackTrace,
  });

  final String message;
  final BrutalSong? song;
  final Object? cause;
  final StackTrace? stackTrace;

  @override
  String toString() => message;
}

enum _TransportIntent { playing, paused, stopped }

typedef _CrossfadePreload = ({
  int epoch,
  int queueIndex,
  BrutalSong song,
  MusicDeck deck,
});

typedef _CrossfadeSession = ({
  int epoch,
  int queueIndex,
  BrutalSong song,
  MusicDeck fromDeck,
  MusicDeck toDeck,
  Duration fadeDuration,
});

/// Queue engine with native gapless sequencing and optional two-deck overlap.
///
/// Queue, shuffle, repeat and intent state remain authoritative in Dart. At
/// zero crossfade, sequence-capable decks receive the ordered native playlist
/// so track boundaries do not wait on Dart. Crossfade uses an independently
/// preloaded standby deck and atomically promotes it when the overlap ends.
class MusicService {
  MusicService({
    MusicDeck? deck,
    MusicDeck? crossfadeDeck,
    Future<void> Function()? sessionInitializer,
  }) : _deck = deck ?? _JustAudioDeck(),
       _standbyDeck = crossfadeDeck,
       _canCreateStandbyDeck = deck == null && crossfadeDeck == null,
       _sessionInitializer = sessionInitializer;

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

  MusicDeck _deck;
  MusicDeck? _standbyDeck;
  final bool _canCreateStandbyDeck;
  Future<MusicDeck?>? _standbyDeckInitialization;
  final Future<void> Function()? _sessionInitializer;
  final query.OnAudioQuery _audioQuery = query.OnAudioQuery();
  final math.Random _random = math.Random();

  /// Resolves a playable stream URL for online songs that carry none, and is
  /// retried once when a previously valid-looking URL fails to load. Returning
  /// null (or throwing) makes the track fail and be skipped normally.
  Future<BrutalSong?> Function(BrutalSong song)? sourceResolver;

  // --- Dart-owned queue state -----------------------------------------------
  final List<BrutalSong> _queue = <BrutalSong>[];
  List<BrutalSong>? _publicQueue = const <BrutalSong>[];
  int _queueRevision = 0;

  /// Play order as indices into [_queue]. Linear when shuffle is off,
  /// shuffled otherwise. `_order[_orderPos]` is the current queue index.
  List<int> _order = <int>[];
  int _orderPos = 0;

  bool _playing = false;
  double _volume = 1.0;
  RepeatMode _repeatMode = RepeatMode.off;
  bool _shuffleEnabled = false;
  Duration _crossfadeDuration = Duration.zero;
  bool _stopAfterCurrent = false;
  int _crossfadeConfigurationGeneration = 0;
  int _stopAfterCurrentGeneration = 0;

  bool _nativeGaplessActive = false;
  bool _nativeSequenceNarrowed = false;
  List<int> _nativeSequenceQueueIndexes = <int>[];
  int? _nativeSequenceDeckIndex;
  int? _nativeSequenceEpoch;
  int? _nativeSequenceInstallEpoch;
  int _nativeSequenceMutationDepth = 0;
  int _nativeSequenceMappingGeneration = 0;
  Future<void> _nativeIndexTail = Future<void>.value();

  /// Queue edits are complete transactions: Dart state, the native mutation,
  /// and the committed index mapping must become visible in the same order.
  Future<void> _queueMutationTail = Future<void>.value();

  _CrossfadePreload? _crossfadePreload;
  _CrossfadeSession? _crossfadeSession;
  int? _finishingCrossfadeEpoch;
  double _crossfadeProgress = 0;
  int _preloadGeneration = 0;
  StreamSubscription<Object>? _standbyErrorSubscription;
  Future<void> _standbyMutationTail = Future<void>.value();
  Future<void> _crossfadeVolumeTail = Future<void>.value();
  Timer? _crossfadeRampTimer;
  double? _pendingCrossfadeProgress;
  bool _crossfadeVolumePumpRunning = false;

  _TransportIntent _transportIntent = _TransportIntent.paused;
  int _transportGeneration = 0;

  /// The source generation currently allowed to react to completion/errors.
  int? _activeSourceEpoch;
  Duration _activeSourceLeadIn = Duration.zero;
  int? _loadedSourceEpoch;
  StreamSubscription<ProcessingState>? _processingStateSubscription;
  StreamSubscription<Duration?>? _sourceDurationSubscription;
  StreamSubscription<Object>? _errorSubscription;

  /// Prevents duplicate transport work when a command and a completed source
  /// load both apply the same latest intent.
  int? _lastAppliedSourceEpoch;
  int _lastAppliedTransportGeneration = -1;
  _TransportIntent? _lastAppliedTransportIntent;
  int? _lastFailedSourceEpoch;
  int? _lastFailureTransportGeneration;
  int? _sourceRefreshRetriedEpoch;
  int? _sourceRefreshInFlightEpoch;

  /// Source loads and stops must never overlap.
  Future<void> _deckMutationTail = Future<void>.value();

  /// Monotonic token: every load/skip invalidates in-flight async callbacks.
  int _epoch = 0;

  final Set<int> _handlingCompletions = <int>{};

  Future<void>? _initializing;
  Future<void>? _disposing;
  bool _initialized = false;
  bool _disposed = false;

  // --- Outbound streams ------------------------------------------------------
  final StreamController<int?> _indexController =
      StreamController<int?>.broadcast();
  final StreamController<bool> _playingController =
      StreamController<bool>.broadcast();
  final StreamController<Duration> _positionController =
      StreamController<Duration>.broadcast();
  final StreamController<Duration?> _durationController =
      StreamController<Duration?>.broadcast();
  final StreamController<Duration> _seekController =
      StreamController<Duration>.broadcast(sync: true);
  final StreamController<ProcessingState> _processingStateController =
      StreamController<ProcessingState>.broadcast();
  final StreamController<MusicPlaybackException> _errorController =
      StreamController<MusicPlaybackException>.broadcast();
  final StreamController<PlaybackModeState> _playbackModeController =
      StreamController<PlaybackModeState>.broadcast();
  final StreamController<SeamlessPlaybackState> _seamlessPlaybackController =
      StreamController<SeamlessPlaybackState>.broadcast();

  final List<StreamSubscription<dynamic>> _deckSubscriptions =
      <StreamSubscription<dynamic>>[];

  // --- Public surface --------------------------------------------------------
  /// Stable immutable queue view, rebuilt lazily after a logical mutation.
  List<BrutalSong> get queue =>
      _publicQueue ??= List<BrutalSong>.unmodifiable(_queue);

  /// Monotonic revision for queue content, list order, or song metadata.
  ///
  /// Transport/index changes deliberately do not affect this value, allowing
  /// persistence and MediaSession clients to update only their small index
  /// records while the queue itself is unchanged.
  int get queueRevision => _queueRevision;

  int? get currentQueueIndex =>
      _order.isEmpty ? null : _order[_orderPos.clamp(0, _order.length - 1)];

  /// The queue index that will play after the current track (honors shuffle
  /// and repeat-all), or null at the end of the queue.
  int? get nextQueueIndex => _peekNextQueueIndex();

  /// Changes for each independently loaded or automatically advanced source.
  /// Queue edits that keep the decoder on the same source do not change it.
  int? get activePlaybackGeneration => _activeSourceEpoch;

  /// Audio already heard from the active source before it became current.
  ///
  /// This is normally zero, but includes the incoming overlap after a
  /// crossfade (and a small native gapless lead-in) so listening statistics do
  /// not silently discard audible playback.
  Duration get activeSourceLeadIn => _activeSourceLeadIn;

  Duration get currentPosition => _deck.position;
  Duration? get currentDuration {
    final duration = _deck.duration;
    if (duration != null) return duration;
    final index = currentQueueIndex;
    if (index == null || index < 0 || index >= _queue.length) return null;
    final queued = _queue[index].duration;
    return queued == Duration.zero ? null : queued;
  }

  bool get isPlaying => _playing;
  bool get isStopped => _transportIntent == _TransportIntent.stopped;
  ProcessingState get processingState => _deck.processingState;
  double get currentVolume => _volume;
  RepeatMode get repeatMode => _repeatMode;
  bool get isShuffleEnabled => _shuffleEnabled;
  Duration get crossfadeDuration => _crossfadeDuration;
  bool get isCrossfadeAvailable =>
      _standbyDeck != null || _canCreateStandbyDeck;
  bool get isNativeGaplessActive => _nativeGaplessActive;
  bool get stopAfterCurrent => _stopAfterCurrent;
  int? get preloadedQueueIndex => _crossfadePreload?.queueIndex;

  SeamlessPlaybackState get seamlessPlaybackState => (
    crossfadeDuration: _crossfadeDuration,
    crossfadeAvailable: isCrossfadeAvailable,
    nativeGaplessActive: _nativeGaplessActive,
    preloadedQueueIndex: preloadedQueueIndex,
    stopAfterCurrent: _stopAfterCurrent,
    crossfadeInProgress: _crossfadeSession != null,
  );

  Stream<int?> get currentIndexStream => _indexController.stream;
  Stream<bool> get playingStream => _playingController.stream;
  Stream<Duration> get positionStream => _positionController.stream;
  Stream<Duration?> get durationStream => _durationController.stream;
  Stream<Duration> get seekStream => _seekController.stream;
  Stream<ProcessingState> get processingStateStream =>
      _processingStateController.stream;
  Stream<MusicPlaybackException> get playbackErrorStream =>
      _errorController.stream;
  Stream<PlaybackModeState> get playbackModeStream =>
      _playbackModeController.stream;
  Stream<SeamlessPlaybackState> get seamlessPlaybackStateStream =>
      _seamlessPlaybackController.stream;

  Future<void> initialize() {
    if (_disposed) {
      return Future<void>.error(
        StateError('MusicService has already been disposed.'),
      );
    }
    if (_initialized) return Future<void>.value();
    return _initializing ??= _runInitialization();
  }

  Future<void> _runInitialization() async {
    try {
      await _initializeInternal();
      _throwIfDisposed();
      _initialized = true;
    } finally {
      // A failed audio-session activation is normally transient (for example,
      // another app briefly owns focus). Do not permanently cache its failure.
      _initializing = null;
    }
  }

  Future<void> _initializeInternal() async {
    _throwIfDisposed();
    final initializer = _sessionInitializer;
    if (initializer != null) {
      await initializer();
    } else {
      final session = await AudioSession.instance;
      await session.configure(const AudioSessionConfiguration.music());
    }

    _throwIfDisposed();
    await _deck.setVolume(_volume);
    _throwIfDisposed();
    final standby = _standbyDeck;
    if (standby != null) {
      await standby.setVolume(0);
      _throwIfDisposed();
    }
    _bindDeck(_deck);
  }

  void _bindDeck(MusicDeck deck) {
    _deckSubscriptions.add(
      deck.positionStream.listen((position) {
        if (_disposed || !identical(deck, _deck)) return;
        _positionController.add(position);
        _handleCrossfadePosition(position);
      }),
    );
    _deckSubscriptions.add(
      deck.playingStream.listen((playing) {
        if (_disposed || !identical(deck, _deck)) return;
        if (deck.playing != playing) return;
        // A delayed `playing: true` notification must not undo a newer pause
        // or stop request.
        if (playing && _transportIntent != _TransportIntent.playing) return;
        if (!playing && _crossfadeSession != null) return;
        _setPlaying(playing);
      }),
    );
    if (deck case final MusicSequenceDeck sequenceDeck) {
      _deckSubscriptions.add(
        sequenceDeck.sequenceIndexStream.listen((index) {
          if (_disposed || !identical(deck, _deck)) return;
          final mappingGeneration = _nativeSequenceMappingGeneration;
          final next = _nativeIndexTail.then(
            (_) => _onNativeSequenceIndexChanged(
              sequenceDeck,
              index,
              mappingGeneration: mappingGeneration,
            ),
          );
          _nativeIndexTail = next.then<void>(
            (_) {},
            onError: (Object error, StackTrace stackTrace) {
              _reportPlaybackError(
                'Native queue transition failed.',
                cause: error,
                stackTrace: stackTrace,
              );
            },
          );
        }),
      );
    }
    _setPlaying(deck.playing);
  }

  Future<void> _unbindDeck() async {
    final subscriptions = List<StreamSubscription<dynamic>>.of(
      _deckSubscriptions,
    );
    _deckSubscriptions.clear();
    Object? firstError;
    StackTrace? firstStackTrace;
    for (final subscription in subscriptions) {
      try {
        await subscription.cancel();
      } catch (error, stackTrace) {
        firstError ??= error;
        firstStackTrace ??= stackTrace;
      }
    }
    if (firstError != null) {
      Error.throwWithStackTrace(firstError, firstStackTrace!);
    }
  }

  Future<bool> _switchActiveDeck(
    MusicDeck deck, {
    required MusicDeck expectedActiveDeck,
    required int expectedEpoch,
  }) async {
    if (identical(deck, _deck)) return expectedEpoch == _epoch;
    if (!identical(_deck, expectedActiveDeck) || expectedEpoch != _epoch) {
      return false;
    }
    try {
      await _unbindDeck();
    } catch (_) {
      if (!_disposed && identical(_deck, expectedActiveDeck)) {
        _bindDeck(expectedActiveDeck);
      }
      rethrow;
    }
    if (_disposed ||
        expectedEpoch != _epoch ||
        !identical(_deck, expectedActiveDeck)) {
      if (!_disposed && identical(_deck, expectedActiveDeck)) {
        _bindDeck(expectedActiveDeck);
      }
      return false;
    }
    _deck = deck;
    _bindDeck(deck);
    return true;
  }

  void _throwIfDisposed() {
    if (_disposed) {
      throw StateError('MusicService has already been disposed.');
    }
  }

  // --- Library scanning ------------------------------------------------------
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
    return Isolate.run(() => MusicService._mapQueriedSongs(songs));
  }

  static List<BrutalSong> _mapQueriedSongs(List<query.SongModel> songs) {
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

  Future<List<BrutalSong>> _scanSelectedFolders(List<String> folderPaths) {
    final roots = List<String>.of(folderPaths, growable: false);
    return Isolate.run(() => MusicService._scanSelectedFoldersOffMain(roots));
  }

  static Future<List<BrutalSong>> _scanSelectedFoldersOffMain(
    List<String> folderPaths,
  ) async {
    final mapped = <String, BrutalSong>{};

    for (final folderPath in folderPaths) {
      final directory = Directory(folderPath);
      try {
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
      } on FileSystemException {
        // An unreadable root must not prevent other selected folders from
        // contributing their playable files.
      }
    }

    final results = mapped.values.toList();
    results.sort(_compareSongs);
    return results;
  }

  // --- Queue control ---------------------------------------------------------
  Future<void> playQueue(List<BrutalSong> songs, {int initialIndex = 0}) =>
      loadQueue(songs, initialIndex: initialIndex, autoPlay: true);

  Future<void> loadQueue(
    List<BrutalSong> songs, {
    int initialIndex = 0,
    bool autoPlay = false,
  }) => _serializeQueueMutation(
    () => _loadQueue(songs, initialIndex: initialIndex, autoPlay: autoPlay),
  );

  Future<void> _loadQueue(
    List<BrutalSong> songs, {
    required int initialIndex,
    required bool autoPlay,
  }) async {
    await initialize();

    if (songs.isEmpty) {
      await _clearQueue();
      return;
    }

    final epoch = ++_epoch;
    _requestTransportIntent(
      autoPlay ? _TransportIntent.playing : _TransportIntent.paused,
    );
    final targetIndex = initialIndex.clamp(0, songs.length - 1);
    _queue
      ..clear()
      ..addAll(songs);
    _rebuildOrder(startAtQueueIndex: targetIndex);
    _markQueueChanged();

    await _startTrack(currentQueueIndex!, epoch: epoch);
  }

  /// Loads [queueIndex] and applies whichever transport intent is newest when
  /// the source finishes loading.
  Future<void> _startTrack(
    int queueIndex, {
    required int epoch,
    Set<int>? attemptedQueueIndexes,
    Duration initialPosition = Duration.zero,
    bool sourceRefreshAttempted = false,
  }) async {
    if (!_isTransitionCurrent(epoch)) return;
    if (queueIndex < 0 || queueIndex >= _queue.length) return;
    await _resetStandbyForTransition(waitForStandby: false);
    if (!_isTransitionCurrent(epoch)) return;
    await _cancelSourceSubscriptions();
    if (!_isTransitionCurrent(epoch)) return;

    final attempted = attemptedQueueIndexes ?? <int>{};
    if (!attempted.add(queueIndex)) return;

    if (attemptedQueueIndexes == null &&
        _crossfadeDuration == Duration.zero &&
        _deck is MusicSequenceDeck) {
      final installed = await _tryStartNativeSequence(
        queueIndex,
        epoch: epoch,
        initialPosition: initialPosition,
        sourceRefreshAttempted: sourceRefreshAttempted,
      );
      if (installed || !_isTransitionCurrent(epoch)) return;
    }

    _deactivateNativeGapless();
    var song = _queue[queueIndex];

    try {
      song = await _resolveSong(queueIndex, epoch: epoch);
      if (!_isTransitionCurrent(epoch)) return;
      try {
        await _setDeckSource(_deck, song, epoch);
      } catch (_) {
        if (sourceRefreshAttempted || sourceResolver == null) rethrow;
        song = await _resolveSong(queueIndex, epoch: epoch, force: true);
        if (!_isTransitionCurrent(epoch)) return;
        sourceRefreshAttempted = true;
        await _setDeckSource(_deck, song, epoch);
      }
      if (initialPosition > Duration.zero && _isTransitionCurrent(epoch)) {
        await _serializeDeckMutation(() => _deck.seek(initialPosition));
      }
    } catch (error, stackTrace) {
      if (epoch != _epoch) return;
      _reportPlaybackError(
        'Could not play "${song.title}". Skipping this track.',
        song: song,
        cause: error,
        stackTrace: stackTrace,
      );
      final nextIndex = _peekNextQueueIndex();
      if (nextIndex != null && !attempted.contains(nextIndex)) {
        _advanceOrderPos();
        _emitIndex();
        await _startTrack(
          nextIndex,
          epoch: epoch,
          attemptedQueueIndexes: attempted,
        );
      } else {
        final generation = _requestTransportIntent(_TransportIntent.stopped);
        _setPlaying(false);
        await _applyTransportIntent(
          generation,
          targetSourceEpoch: epoch,
          permitInactivePauseOrStop: true,
        );
      }
      return;
    }
    if (!_isTransitionCurrent(epoch)) return;

    await _serializeDeckMutation(() => _deck.setVolume(_volume));
    if (!_isTransitionCurrent(epoch)) return;
    _bindSourceCallbacks(
      epoch,
      song,
      sourceRefreshAttempted: sourceRefreshAttempted,
    );
    _emitIndex();
    if (!_disposed) {
      _durationController.add(_deck.duration);
      _positionController.add(Duration.zero);
    }
    await _applyTransportIntent(_transportGeneration, targetSourceEpoch: epoch);
    if (_isTransitionCurrent(epoch)) _scheduleCrossfadePreload(epoch);
  }

  Future<BrutalSong> _resolveSong(
    int queueIndex, {
    required int epoch,
    bool force = false,
  }) async {
    var song = _queue[queueIndex];
    // Online songs may carry no stream URL yet (links expire, so they are
    // resolved immediately before being handed to a native deck).
    final needsResolve = _songNeedsResolution(song);
    final resolver = sourceResolver;
    if ((!force && !needsResolve) || resolver == null) return song;

    final resolved = await resolver(song);
    if (!_isTransitionCurrent(epoch)) return song;
    if (resolved == null || resolved.data.isEmpty) {
      throw MusicPlaybackException(
        message: 'No stream for "${song.title}"',
        song: song,
      );
    }
    song = resolved;
    if (queueIndex < _queue.length && _queue[queueIndex].id == resolved.id) {
      _queue[queueIndex] = resolved;
      _markQueueChanged();
    }
    return song;
  }

  Future<bool> _tryStartNativeSequence(
    int queueIndex, {
    required int epoch,
    required Duration initialPosition,
    bool sourceRefreshAttempted = false,
  }) async {
    final deck = _deck;
    if (deck is! MusicSequenceDeck || !_isTransitionCurrent(epoch)) {
      return false;
    }

    final sequenceQueueIndexes = _stopAfterCurrent
        ? <int>[queueIndex]
        : List<int>.of(_order);
    final initialSequenceIndex = sequenceQueueIndexes.indexOf(queueIndex);
    if (initialSequenceIndex < 0) return false;

    // Expiring/indirect URLs must remain lazy so they are refreshed near the
    // moment of playback. Such queues use the guarded single-source fallback
    // instead of resolving an entire playlist prematurely.
    if (sourceResolver != null &&
        sequenceQueueIndexes.any(
          (index) => _songNeedsResolution(_queue[index]),
        )) {
      return false;
    }

    // currentIndex may emit synchronously while setSequence is still loading.
    // Publish the prospective mapping under an inactive install guard first so
    // no event can be interpreted against the previous playlist.
    _deactivateNativeGapless();
    final installMappingGeneration = ++_nativeSequenceMappingGeneration;
    _nativeSequenceInstallEpoch = epoch;
    _nativeSequenceMutationDepth++;
    _nativeSequenceQueueIndexes = sequenceQueueIndexes;
    _nativeSequenceDeckIndex = initialSequenceIndex;
    _nativeSequenceEpoch = epoch;
    try {
      final uris = <Uri>[];
      for (final index in sequenceQueueIndexes) {
        final song = await _resolveSong(index, epoch: epoch);
        if (!_isTransitionCurrent(epoch)) return false;
        uris.add(_playbackUriFor(song));
      }

      await _serializeDeckMutation(() async {
        await deck.setSequence(
          uris,
          initialIndex: initialSequenceIndex,
          initialPosition: initialPosition,
        );
        if (!_isTransitionCurrent(epoch) || !identical(deck, _deck)) return;
        await deck.setSequenceLoopMode(_nativeLoopMode);
      });
      if (!_isTransitionCurrent(epoch) || !identical(deck, _deck)) {
        return false;
      }

      _nativeGaplessActive = true;
      _nativeSequenceNarrowed = _stopAfterCurrent;
      _loadedSourceEpoch = epoch;
      await _serializeDeckMutation(() => deck.setVolume(_volume));
      if (!_isTransitionCurrent(epoch)) return false;
      _bindSourceCallbacks(
        epoch,
        _queue[queueIndex],
        sourceRefreshAttempted: sourceRefreshAttempted,
      );
      _emitIndex();
      if (!_disposed) {
        _durationController.add(deck.duration);
        _positionController.add(initialPosition);
      }
      _emitSeamlessState();
      await _applyTransportIntent(
        _transportGeneration,
        targetSourceEpoch: epoch,
      );
      _scheduleNativeIndexReconciliation(
        deck,
        expectedEpoch: epoch,
        mappingGeneration: installMappingGeneration,
      );
      return true;
    } catch (_) {
      if (_isTransitionCurrent(epoch)) _deactivateNativeGapless();
      return false;
    } finally {
      _nativeSequenceMutationDepth--;
      if (_nativeSequenceInstallEpoch == epoch) {
        _nativeSequenceInstallEpoch = null;
      }
    }
  }

  LoopMode get _nativeLoopMode {
    if (_stopAfterCurrent) return LoopMode.off;
    return switch (_repeatMode) {
      RepeatMode.off => LoopMode.off,
      RepeatMode.all => LoopMode.all,
      RepeatMode.one => LoopMode.one,
    };
  }

  bool _songNeedsResolution(BrutalSong song) {
    final source = song.data;
    if (source.isEmpty) return true;
    if (_looksLikeRawFilePath(source)) return false;
    final scheme = Uri.tryParse(source)?.scheme.toLowerCase();
    return !const {
      'http',
      'https',
      'file',
      'content',
      'asset',
    }.contains(scheme);
  }

  void _deactivateNativeGapless() {
    if (!_nativeGaplessActive && _nativeSequenceQueueIndexes.isEmpty) return;
    _nativeSequenceMappingGeneration++;
    _nativeGaplessActive = false;
    _nativeSequenceNarrowed = false;
    _nativeSequenceQueueIndexes = <int>[];
    _nativeSequenceDeckIndex = null;
    _nativeSequenceEpoch = null;
    _emitSeamlessState();
  }

  void _scheduleNativeIndexReconciliation(
    MusicSequenceDeck deck, {
    required int expectedEpoch,
    required int mappingGeneration,
  }) {
    scheduleMicrotask(() {
      if (_disposed ||
          expectedEpoch != _epoch ||
          mappingGeneration != _nativeSequenceMappingGeneration ||
          !identical(deck, _deck)) {
        return;
      }
      final observedIndex = deck.sequenceIndex;
      if (observedIndex == null || observedIndex == _nativeSequenceDeckIndex) {
        return;
      }
      final next = _nativeIndexTail.then(
        (_) => _onNativeSequenceIndexChanged(
          deck,
          observedIndex,
          mappingGeneration: mappingGeneration,
        ),
      );
      _nativeIndexTail = next.then<void>(
        (_) {},
        onError: (Object _, StackTrace _) {},
      );
    });
  }

  Future<void> _onNativeSequenceIndexChanged(
    MusicSequenceDeck deck,
    int? sequenceIndex, {
    required int mappingGeneration,
  }) async {
    if (_disposed ||
        !_nativeGaplessActive ||
        mappingGeneration != _nativeSequenceMappingGeneration ||
        _nativeSequenceInstallEpoch != null ||
        _nativeSequenceMutationDepth > 0 ||
        !identical(deck, _deck) ||
        sequenceIndex == null ||
        sequenceIndex == _nativeSequenceDeckIndex ||
        sequenceIndex < 0 ||
        sequenceIndex >= _nativeSequenceQueueIndexes.length) {
      return;
    }
    final installedEpoch = _nativeSequenceEpoch;
    if (installedEpoch == null || installedEpoch != _epoch) return;

    final queueIndex = _nativeSequenceQueueIndexes[sequenceIndex];
    final orderPosition = _order.indexOf(queueIndex);
    if (orderPosition < 0 || queueIndex >= _queue.length) {
      _deactivateNativeGapless();
      return;
    }
    final previousMapping = List<int>.of(_nativeSequenceQueueIndexes);
    final wrapsShuffledLap =
        _shuffleEnabled &&
        _repeatMode == RepeatMode.all &&
        _nativeSequenceDeckIndex == previousMapping.length - 1 &&
        sequenceIndex == 0 &&
        orderPosition == 0;

    await _cancelSourceSubscriptions();
    if (_disposed || !identical(deck, _deck)) return;
    final sourceEpoch = ++_epoch;
    if (wrapsShuffledLap) {
      _rebuildOrder(startAtQueueIndex: queueIndex);
    } else {
      _orderPos = orderPosition;
    }
    _nativeSequenceDeckIndex = sequenceIndex;
    _nativeSequenceEpoch = sourceEpoch;
    _loadedSourceEpoch = sourceEpoch;
    _lastAppliedSourceEpoch = sourceEpoch;
    _lastAppliedTransportGeneration = _transportGeneration;
    _lastAppliedTransportIntent = _transportIntent;
    _bindSourceCallbacks(
      sourceEpoch,
      _queue[queueIndex],
      leadIn: deck.position,
    );
    _emitIndex();
    if (!_disposed) {
      _durationController.add(deck.duration);
      _positionController.add(deck.position);
    }
    if (_transportIntent == _TransportIntent.playing) {
      _setPlaying(deck.playing);
    }
    _emitSeamlessState();
    if (wrapsShuffledLap && _isActiveSource(sourceEpoch)) {
      await _realignNativeSequenceAfterShuffle(
        deck,
        previousMapping: previousMapping,
        sourceEpoch: sourceEpoch,
      );
    }
  }

  Future<void> _realignNativeSequenceAfterShuffle(
    MusicSequenceDeck deck, {
    required List<int> previousMapping,
    required int sourceEpoch,
  }) async {
    final targetMapping = List<int>.of(_order);
    final position = deck.position;
    final mutated = await _tryMutateNativeSequence((mutableDeck) async {
      final workingMapping = List<int>.of(previousMapping);
      for (
        var targetPosition = 1;
        targetPosition < targetMapping.length;
        targetPosition++
      ) {
        final sourcePosition = workingMapping.indexOf(
          targetMapping[targetPosition],
          targetPosition,
        );
        if (sourcePosition < 0 || sourcePosition == targetPosition) continue;
        await mutableDeck.moveSequenceSource(sourcePosition, targetPosition);
        final moved = workingMapping.removeAt(sourcePosition);
        workingMapping.insert(targetPosition, moved);
      }
    });
    if (mutated || !_isActiveSource(sourceEpoch)) return;

    // Non-mutable sequence implementations still honor fresh shuffle laps by
    // reinstalling once at the boundary. Production's just_audio deck takes
    // the incremental path above and leaves the current source untouched.
    final current = currentQueueIndex;
    if (current == null) return;
    final epoch = ++_epoch;
    await _startTrack(current, epoch: epoch, initialPosition: position);
  }

  void _scheduleCrossfadePreload(int sourceEpoch) {
    unawaited(_prepareCrossfadePreload(sourceEpoch));
  }

  Future<void> _prepareCrossfadePreload(int sourceEpoch) async {
    final standby = _standbyDeck;
    final nextIndex = _repeatMode == RepeatMode.one
        ? null
        : _peekNextQueueIndex();
    if (!_isActiveSource(sourceEpoch) ||
        _crossfadeDuration == Duration.zero ||
        _stopAfterCurrent ||
        standby == null ||
        identical(standby, _deck) ||
        nextIndex == null) {
      return;
    }

    final generation = ++_preloadGeneration;
    _crossfadePreload = null;
    _emitSeamlessState();
    try {
      await _cancelStandbyErrorSubscription();
      final song = await _resolveSong(nextIndex, epoch: sourceEpoch);
      if (!_isActiveSource(sourceEpoch) ||
          generation != _preloadGeneration ||
          nextIndex != _peekNextQueueIndex()) {
        return;
      }
      await _serializeStandbyMutation(() async {
        if (!_isActiveSource(sourceEpoch) ||
            generation != _preloadGeneration ||
            !identical(standby, _standbyDeck)) {
          return;
        }
        await standby.setVolume(0);
        await standby.setSource(_playbackUriFor(song));
      });
      if (!_isActiveSource(sourceEpoch) ||
          generation != _preloadGeneration ||
          !identical(standby, _standbyDeck) ||
          nextIndex != _peekNextQueueIndex()) {
        return;
      }
      _crossfadePreload = (
        epoch: sourceEpoch,
        queueIndex: nextIndex,
        song: song,
        deck: standby,
      );
      _standbyErrorSubscription = standby.errorStream.listen((error) {
        unawaited(
          _handleStandbyDeckError(
            error,
            StackTrace.current,
            sourceEpoch: sourceEpoch,
            preloadGeneration: generation,
            standby: standby,
            song: song,
          ),
        );
      });
      _emitSeamlessState();
    } catch (_) {
      // Preloading is an optimization. Completion falls back to the normal
      // checked source-load path, where a real playback failure is surfaced.
      if (generation == _preloadGeneration) {
        _crossfadePreload = null;
        _emitSeamlessState();
      }
    }
  }

  Future<void> _handleStandbyDeckError(
    Object error,
    StackTrace stackTrace, {
    required int sourceEpoch,
    required int preloadGeneration,
    required MusicDeck standby,
    required BrutalSong song,
  }) async {
    if (_disposed ||
        sourceEpoch != _epoch ||
        preloadGeneration != _preloadGeneration) {
      return;
    }
    final session = _crossfadeSession;
    if (session != null &&
        session.epoch == sourceEpoch &&
        identical(session.toDeck, standby)) {
      await _abortCrossfade(
        session,
        message: 'Crossfade standby failed.',
        cause: error,
        stackTrace: stackTrace,
      );
      return;
    }

    final preload = _crossfadePreload;
    if (preload == null ||
        preload.epoch != sourceEpoch ||
        !identical(preload.deck, standby)) {
      return;
    }
    _preloadGeneration++;
    _crossfadePreload = null;
    try {
      await _cancelStandbyErrorSubscription();
    } catch (_) {
      // The standby decoder error remains the useful failure signal.
    }
    try {
      await standby.stop();
      await standby.setVolume(0);
    } catch (_) {
      // The active deck remains authoritative even if standby cleanup fails.
    }
    _reportPlaybackError(
      'Could not preload "${song.title}" for crossfade.',
      song: song,
      cause: error,
      stackTrace: stackTrace,
    );
    _emitSeamlessState();
  }

  Future<void> _cancelStandbyErrorSubscription() async {
    final subscription = _standbyErrorSubscription;
    _standbyErrorSubscription = null;
    if (subscription != null) await subscription.cancel();
  }

  void _handleCrossfadePosition(Duration position) {
    if (_disposed ||
        _crossfadeDuration == Duration.zero ||
        _stopAfterCurrent ||
        _transportIntent != _TransportIntent.playing) {
      return;
    }
    final sourceEpoch = _activeSourceEpoch;
    final duration = currentDuration;
    if (sourceEpoch == null || duration == null || duration <= Duration.zero) {
      return;
    }
    final remaining = duration - position;

    var session = _crossfadeSession;
    if (session == null) {
      final preload = _crossfadePreload;
      if (preload == null ||
          preload.epoch != sourceEpoch ||
          preload.queueIndex != _peekNextQueueIndex() ||
          !identical(preload.deck, _standbyDeck)) {
        return;
      }
      final fadeDuration = _effectiveCrossfadeDuration(preload);
      if (remaining > fadeDuration) return;
      session = (
        epoch: sourceEpoch,
        queueIndex: preload.queueIndex,
        song: preload.song,
        fromDeck: _deck,
        toDeck: preload.deck,
        fadeDuration: fadeDuration,
      );
      _crossfadeSession = session;
      _emitSeamlessState();
      unawaited(_startCrossfade(session));
    }

    if (session != _crossfadeSession || !_isActiveSource(sourceEpoch)) {
      return;
    }
    final fadeMicros = session.fadeDuration.inMicroseconds;
    final elapsedMicros = fadeMicros - math.max(0, remaining.inMicroseconds);
    final progress = fadeMicros == 0
        ? 1.0
        : (elapsedMicros / fadeMicros).clamp(0.0, 1.0);
    _crossfadeProgress = progress;
    _queueCrossfadeVolumes(session, progress);
    if (progress >= 1) unawaited(_finishCrossfade(session));
  }

  Duration _effectiveCrossfadeDuration(_CrossfadePreload preload) {
    var effective = _crossfadeDuration;
    final decodedDuration = preload.deck.duration;
    final incomingDuration =
        decodedDuration != null && decodedDuration > Duration.zero
        ? decodedDuration
        : preload.song.duration;
    if (incomingDuration <= Duration.zero) return effective;

    // Never overlap an incoming track for its entire duration. Keeping at
    // least half of a short interlude after promotion also leaves enough time
    // for its completion callback and metadata transition to be observed.
    final halfMicros = incomingDuration.inMicroseconds ~/ 2;
    final incomingCap = Duration(microseconds: halfMicros < 1 ? 1 : halfMicros);
    if (incomingCap < effective) effective = incomingCap;
    return effective;
  }

  Future<void> _startCrossfade(_CrossfadeSession session) async {
    try {
      await _serializeStandbyMutation(() async {
        if (session != _crossfadeSession || !_isActiveSource(session.epoch)) {
          return;
        }
        await session.toDeck.seek(Duration.zero);
        await session.toDeck.setVolume(0);
        if (session != _crossfadeSession) return;
        final playback = session.toDeck.play();
        unawaited(
          playback.then<void>(
            (_) {},
            onError: (Object error, StackTrace stackTrace) {
              if (session != _crossfadeSession) return;
              unawaited(
                _abortCrossfade(
                  session,
                  message: 'Crossfade playback failed.',
                  cause: error,
                  stackTrace: stackTrace,
                ),
              );
            },
          ),
        );
        _startCrossfadeRamp(session);
      });
    } catch (error, stackTrace) {
      if (session != _crossfadeSession) return;
      await _abortCrossfade(
        session,
        message: 'Crossfade playback failed.',
        cause: error,
        stackTrace: stackTrace,
      );
    }
  }

  void _queueCrossfadeVolumes(_CrossfadeSession session, double progress) {
    _pendingCrossfadeProgress = progress;
    if (_crossfadeVolumePumpRunning) return;
    _crossfadeVolumePumpRunning = true;
    final pump = _pumpCrossfadeVolumes(session);
    _crossfadeVolumeTail = pump.then<void>(
      (_) {},
      onError: (Object error, StackTrace stackTrace) {
        if (session == _crossfadeSession) {
          unawaited(
            _abortCrossfade(
              session,
              message: 'Could not adjust crossfade volume.',
              cause: error,
              stackTrace: stackTrace,
            ),
          );
        }
      },
    );
  }

  Future<void> _pumpCrossfadeVolumes(_CrossfadeSession session) async {
    try {
      while (session == _crossfadeSession && _isActiveSource(session.epoch)) {
        final progress = _pendingCrossfadeProgress;
        if (progress == null) return;
        _pendingCrossfadeProgress = null;
        await _standbyMutationTail;
        if (session != _crossfadeSession || !_isActiveSource(session.epoch)) {
          return;
        }
        await Future.wait([
          session.fromDeck.setVolume(_volume * (1 - progress)),
          session.toDeck.setVolume(_volume * progress),
        ]);
      }
    } finally {
      _crossfadeVolumePumpRunning = false;
    }
  }

  void _startCrossfadeRamp(_CrossfadeSession session) {
    _crossfadeRampTimer?.cancel();
    _crossfadeRampTimer = Timer.periodic(const Duration(milliseconds: 40), (_) {
      if (_disposed ||
          session != _crossfadeSession ||
          !_isActiveSource(session.epoch)) {
        _cancelCrossfadeRamp();
        return;
      }
      _handleCrossfadePosition(session.fromDeck.position);
    });
  }

  void _cancelCrossfadeRamp() {
    _crossfadeRampTimer?.cancel();
    _crossfadeRampTimer = null;
    _pendingCrossfadeProgress = null;
  }

  Future<void> _abortCrossfade(
    _CrossfadeSession session, {
    required String message,
    required Object cause,
    required StackTrace stackTrace,
    BrutalSong? errorSong,
  }) async {
    if (session != _crossfadeSession) return;
    _crossfadeSession = null;
    _crossfadePreload = null;
    _crossfadeProgress = 0;
    _preloadGeneration++;
    _cancelCrossfadeRamp();
    try {
      await _cancelStandbyErrorSubscription();
    } catch (_) {
      // Continue restoring the active deck after a subscription failure.
    }
    try {
      await session.toDeck.stop();
      await Future.wait([
        session.toDeck.setVolume(0),
        session.fromDeck.setVolume(_volume),
      ]);
    } catch (_) {
      // Preserve the original transition failure as the actionable error.
    }
    _reportPlaybackError(
      message,
      song: errorSong ?? session.song,
      cause: cause,
      stackTrace: stackTrace,
    );
    _emitSeamlessState();
  }

  Future<void> _finishCrossfade(_CrossfadeSession session) async {
    if (session != _crossfadeSession || !_isActiveSource(session.epoch)) {
      return;
    }
    final orderPosition = _order.indexOf(session.queueIndex);
    if (orderPosition < 0 || session.queueIndex >= _queue.length) {
      await _abortCrossfade(
        session,
        message: 'Crossfade target left the queue before promotion.',
        cause: StateError('Crossfade target is no longer queued.'),
        stackTrace: StackTrace.current,
      );
      return;
    }
    final wrapsShuffledLap =
        _shuffleEnabled &&
        _repeatMode == RepeatMode.all &&
        _orderPos == _order.length - 1 &&
        orderPosition == 0;
    if (_finishingCrossfadeEpoch == session.epoch) return;
    _finishingCrossfadeEpoch = session.epoch;
    try {
      await _crossfadeVolumeTail;
      if (!_isActiveSource(session.epoch) || session != _crossfadeSession) {
        return;
      }
      await _cancelStandbyErrorSubscription();
      if (!_isActiveSource(session.epoch) || session != _crossfadeSession) {
        return;
      }
      await _cancelSourceSubscriptions();
      if (_disposed || session.epoch != _epoch) return;
      final switched = await _switchActiveDeck(
        session.toDeck,
        expectedActiveDeck: session.fromDeck,
        expectedEpoch: session.epoch,
      );
      // _switchActiveDeck contains an epoch check after its asynchronous
      // cancellation boundary; repeat it here before committing queue state.
      if (!switched || _disposed || session.epoch != _epoch) return;

      _crossfadeSession = null;
      _crossfadePreload = null;
      _crossfadeProgress = 0;
      _preloadGeneration++;
      _cancelCrossfadeRamp();
      _standbyDeck = session.fromDeck;
      if (wrapsShuffledLap) {
        _rebuildOrder(startAtQueueIndex: session.queueIndex);
      } else {
        _orderPos = orderPosition;
      }
      final sourceEpoch = ++_epoch;
      _loadedSourceEpoch = sourceEpoch;
      _deactivateNativeGapless();
      _bindSourceCallbacks(
        sourceEpoch,
        session.song,
        leadIn: session.toDeck.position,
      );
      _markTransportApplied(sourceEpoch, _transportGeneration);
      _setPlaying(session.toDeck.playing);
      _emitIndex();
      if (!_disposed) {
        _durationController.add(session.toDeck.duration);
        _positionController.add(session.toDeck.position);
      }
      _emitSeamlessState();

      try {
        await session.toDeck.setVolume(_volume);
        if (!_isTransitionCurrent(sourceEpoch)) return;
        await session.fromDeck.stop();
        if (!_isTransitionCurrent(sourceEpoch)) return;
        await session.fromDeck.setVolume(0);
      } catch (error, stackTrace) {
        if (_isTransitionCurrent(sourceEpoch)) {
          _reportPlaybackError(
            'Crossfade promotion cleanup failed.',
            song: session.song,
            cause: error,
            stackTrace: stackTrace,
          );
        }
      }
      if (_isTransitionCurrent(sourceEpoch)) {
        _scheduleCrossfadePreload(sourceEpoch);
      }
    } catch (error, stackTrace) {
      if (!_disposed && session.epoch == _epoch) {
        await _recoverFailedCrossfadePromotion(session, error, stackTrace);
      }
    } finally {
      if (_finishingCrossfadeEpoch == session.epoch) {
        _finishingCrossfadeEpoch = null;
      }
    }
  }

  Future<void> _recoverFailedCrossfadePromotion(
    _CrossfadeSession session,
    Object error,
    StackTrace stackTrace,
  ) async {
    _crossfadeSession = null;
    _crossfadePreload = null;
    _crossfadeProgress = 0;
    _preloadGeneration++;
    _cancelCrossfadeRamp();
    try {
      await _cancelStandbyErrorSubscription();
    } catch (_) {
      // The original promotion error is more useful to callers.
    }
    try {
      await session.toDeck.stop();
      await session.toDeck.setVolume(0);
      await session.fromDeck.setVolume(_volume);
    } catch (_) {
      // Keep recovering the authoritative outgoing source where possible.
    }
    if (!_disposed &&
        session.epoch == _epoch &&
        identical(_deck, session.fromDeck) &&
        _activeSourceEpoch == null) {
      _bindSourceCallbacks(session.epoch, _queue[_order[_orderPos]]);
    }
    _reportPlaybackError(
      'Crossfade promotion failed.',
      song: session.song,
      cause: error,
      stackTrace: stackTrace,
    );
    _emitSeamlessState();
  }

  Future<void> _resetStandbyForTransition({bool waitForStandby = true}) async {
    final hadCrossfade = _crossfadeSession != null;
    _preloadGeneration++;
    _crossfadePreload = null;
    _crossfadeSession = null;
    _crossfadeProgress = 0;
    _cancelCrossfadeRamp();
    try {
      await _cancelStandbyErrorSubscription();
    } catch (_) {
      // Transport commands must not be blocked by observer cleanup.
    }
    final standby = _standbyDeck;
    if (standby != null && !identical(standby, _deck)) {
      final reset = _serializeStandbyMutation(() async {
        await standby.stop();
        await standby.setVolume(0);
      });
      if (waitForStandby) {
        await reset;
      } else {
        // A stale preload may still be resolving a remote URL. Active-deck
        // navigation must not wait behind that obsolete standby operation.
        unawaited(
          reset.then<void>((_) {}, onError: (Object _, StackTrace _) {}),
        );
      }
    }
    if (hadCrossfade && !_disposed) await _deck.setVolume(_volume);
    _emitSeamlessState();
  }

  Future<void> _serializeStandbyMutation(Future<void> Function() operation) {
    final next = _standbyMutationTail.then((_) => operation());
    _standbyMutationTail = next.then<void>(
      (_) {},
      onError: (Object _, StackTrace _) {},
    );
    return next;
  }

  // --- Track advance ---------------------------------------------------------
  Future<void> _onTrackCompleted(int sourceEpoch) async {
    if (!_isActiveSource(sourceEpoch)) return;
    if (_transportIntent != _TransportIntent.playing) return;
    if (!_handlingCompletions.add(sourceEpoch)) return;
    _lastAppliedSourceEpoch = null;
    try {
      final crossfade = _crossfadeSession;
      if (crossfade != null && crossfade.epoch == sourceEpoch) {
        await _finishCrossfade(crossfade);
        return;
      }

      if (_stopAfterCurrent) {
        _stopAfterCurrent = false;
        _preloadGeneration++;
        _crossfadePreload = null;
        _emitSeamlessState();
        final generation = _requestTransportIntent(
          _TransportIntent.stopped,
          force: true,
        );
        await _applyTransportIntent(
          generation,
          targetSourceEpoch: sourceEpoch,
          permitInactivePauseOrStop: true,
        );
        return;
      }

      if (_repeatMode == RepeatMode.one) {
        final generation = _transportGeneration;
        await _serializeDeckMutation(() async {
          if (!_isActiveSource(sourceEpoch) ||
              generation != _transportGeneration ||
              _transportIntent != _TransportIntent.playing) {
            return;
          }
          await _deck.seek(Duration.zero);
        });
        await _applyTransportIntent(generation, targetSourceEpoch: sourceEpoch);
        return;
      }

      final nextIndex = _peekNextQueueIndex();
      if (nextIndex == null) {
        // End of queue, repeat off: stay parked on the last track.
        final generation = _requestTransportIntent(_TransportIntent.paused);
        await _serializeDeckMutation(() async {
          if (!_isActiveSource(sourceEpoch) ||
              generation != _transportGeneration ||
              _transportIntent != _TransportIntent.paused) {
            return;
          }
          _markTransportApplied(sourceEpoch, generation);
          await _deck.pause();
          if (generation != _transportGeneration) return;
          _setPlaying(_deck.playing);
          if (!_isActiveSource(sourceEpoch)) return;
          await _deck.seek(Duration.zero);
        });
        return;
      }

      final epoch = ++_epoch;
      _advanceOrderPos();
      await _startTrack(nextIndex, epoch: epoch);
    } finally {
      _handlingCompletions.remove(sourceEpoch);
    }
  }

  /// Next queue index according to order/repeat, or null at the end.
  int? _peekNextQueueIndex() {
    if (_order.isEmpty) return null;
    if (_orderPos + 1 < _order.length) return _order[_orderPos + 1];
    if (_repeatMode == RepeatMode.all) return _order.first;
    return null;
  }

  void _advanceOrderPos() {
    if (_order.isEmpty) return;
    if (_orderPos + 1 < _order.length) {
      _orderPos++;
    } else if (_repeatMode == RepeatMode.all) {
      _orderPos = 0;
      if (_shuffleEnabled && _order.length > 1) {
        // Fresh shuffle each lap so repeats don't feel identical.
        _rebuildOrder(startAtQueueIndex: _order.first);
      }
    }
  }

  // --- Transport -------------------------------------------------------------
  /// Requests playback without depending on a possibly stale UI state check.
  Future<void> play() => _play();

  Future<void> _play() async {
    await initialize();
    if (_queue.isEmpty) return;

    if (_transportIntent == _TransportIntent.playing && _playing) return;
    final generation = _requestTransportIntent(
      _TransportIntent.playing,
      force: true,
    );
    if (_nativeGaplessActive &&
        !_stopAfterCurrent &&
        (_nativeSequenceNarrowed ||
            _nativeSequenceQueueIndexes.length != _order.length)) {
      final current = currentQueueIndex;
      if (current != null) {
        final epoch = ++_epoch;
        await _startTrack(
          current,
          epoch: epoch,
          initialPosition: _deck.position,
        );
        return;
      }
    }
    await _applyTransportIntent(generation, targetSourceEpoch: _epoch);
    final sourceEpoch = _activeSourceEpoch;
    if (sourceEpoch != null) _scheduleCrossfadePreload(sourceEpoch);
  }

  /// Requests a paused state. Repeated pause requests are no-ops.
  Future<void> pause() async {
    await initialize();
    if (_queue.isEmpty || _transportIntent == _TransportIntent.stopped) return;
    if (_transportIntent == _TransportIntent.paused && !_playing) return;

    final generation = _requestTransportIntent(
      _TransportIntent.paused,
      force: true,
    );
    await _resetStandbyForTransition();
    await _applyTransportIntent(
      generation,
      targetSourceEpoch: _epoch,
      permitInactivePauseOrStop: true,
    );
  }

  /// Stops the native deck and keeps the service stopped until an explicit
  /// [play] request or a newly loaded queue requests autoplay.
  Future<void> stop() async {
    await initialize();
    if (_transportIntent == _TransportIntent.stopped && !_playing) return;

    final generation = _requestTransportIntent(
      _TransportIntent.stopped,
      force: true,
    );
    await _resetStandbyForTransition();
    await _applyTransportIntent(
      generation,
      targetSourceEpoch: _epoch,
      permitInactivePauseOrStop: true,
    );
  }

  Future<void> togglePlayPause() async {
    if (_transportIntent == _TransportIntent.playing || _playing) {
      await pause();
    } else {
      await play();
    }
  }

  Future<void> next() => _serializeQueueMutation(_next);

  Future<void> _next() async {
    if (!_initialized || _disposed) await initialize();
    if (_queue.isEmpty) return;

    final nextIndex = _peekNextQueueIndex();
    if (nextIndex == null) return;
    if (nextIndex != currentQueueIndex) await _cancelSourceSubscriptions();
    if (await _tryNativeSeekToQueueIndex(nextIndex)) return;

    final epoch = ++_epoch;
    _advanceOrderPos();
    await _startTrack(nextIndex, epoch: epoch);
  }

  Future<void> previous() => _serializeQueueMutation(_previous);

  Future<void> _previous() async {
    if (!_initialized || _disposed) await initialize();
    if (_queue.isEmpty) return;

    // Standard player behavior: restart current track unless we're within
    // the first 3 seconds, then go to the previous one.
    final canWrap = _repeatMode == RepeatMode.all && _order.length > 1;
    if (_deck.position > const Duration(seconds: 3) ||
        (_orderPos == 0 && !canWrap)) {
      await _resetStandbyForTransition(waitForStandby: false);
      await _deck.seek(Duration.zero);
      final sourceEpoch = _activeSourceEpoch;
      if (sourceEpoch != null) _scheduleCrossfadePreload(sourceEpoch);
      return;
    }

    final previousOrderPosition = _orderPos == 0
        ? _order.length - 1
        : _orderPos - 1;
    final previousIndex = _order[previousOrderPosition];
    if (previousIndex != currentQueueIndex) {
      await _cancelSourceSubscriptions();
    }
    if (await _tryNativeSeekToQueueIndex(previousIndex)) return;
    final epoch = ++_epoch;
    _orderPos = previousOrderPosition;
    await _startTrack(previousIndex, epoch: epoch);
  }

  Future<void> seek(Duration position) async {
    if (!_initialized || _disposed) await initialize();
    if (_queue.isEmpty) return;
    _seekController.add(position);
    await _resetStandbyForTransition(waitForStandby: false);
    await _deck.seek(position);
    final sourceEpoch = _activeSourceEpoch;
    if (sourceEpoch != null) _scheduleCrossfadePreload(sourceEpoch);
  }

  Future<void> seekToQueueIndex(int index) =>
      _serializeQueueMutation(() => _seekToQueueIndex(index));

  /// Selects one exact occurrence from a previously published queue snapshot.
  /// Returns false when an intervening queue edit made the UI index stale.
  Future<bool> seekToQueueOccurrence({
    required int expectedQueueRevision,
    required int index,
    required String expectedSongId,
  }) => _serializeQueueOperation(() async {
    if (!_matchesQueueOccurrence(
      expectedQueueRevision: expectedQueueRevision,
      index: index,
      expectedSongId: expectedSongId,
    )) {
      return false;
    }
    await _seekToQueueIndex(index);
    // Source resolution may legitimately refresh metadata and increment the
    // queue revision while this serialized selection is running.
    return currentQueueIndex == index &&
        index < _queue.length &&
        _queue[index].id == expectedSongId;
  });

  /// Selects and starts one exact occurrence from a previously published
  /// queue snapshot. A controller cannot accidentally play a shifted item
  /// after an insertion, removal, or reorder.
  Future<bool> playQueueOccurrence({
    required int expectedQueueRevision,
    required int index,
    required String expectedSongId,
  }) => _serializeQueueOperation(() async {
    if (!_matchesQueueOccurrence(
      expectedQueueRevision: expectedQueueRevision,
      index: index,
      expectedSongId: expectedSongId,
    )) {
      return false;
    }
    await _seekToQueueIndex(index);
    if (currentQueueIndex != index ||
        index >= _queue.length ||
        _queue[index].id != expectedSongId) {
      return false;
    }
    await _play();
    return true;
  });

  Future<void> _seekToQueueIndex(int index) async {
    if (!_initialized || _disposed) await initialize();
    if (index < 0 || index >= _queue.length) return;

    final orderPos = _order.indexOf(index);
    if (orderPos == -1) return;
    if (index != currentQueueIndex) await _cancelSourceSubscriptions();
    if (await _tryNativeSeekToQueueIndex(index)) return;

    final epoch = ++_epoch;
    _orderPos = orderPos;
    await _startTrack(index, epoch: epoch);
  }

  Future<bool> _tryNativeSeekToQueueIndex(int queueIndex) async {
    final deck = _deck;
    if (!_nativeGaplessActive || deck is! MutableMusicSequenceDeck) {
      return false;
    }
    final sequenceIndex = _nativeSequenceQueueIndexes.indexOf(queueIndex);
    if (sequenceIndex < 0) return false;
    final expectedEpoch = _epoch;
    final mappingGeneration = ++_nativeSequenceMappingGeneration;
    _nativeSequenceMutationDepth++;
    try {
      await _serializeDeckMutation(() async {
        if (!_isTransitionCurrent(expectedEpoch) || !identical(deck, _deck)) {
          return;
        }
        await deck.seekToSequenceIndex(sequenceIndex);
      });
    } catch (error, stackTrace) {
      if (_isTransitionCurrent(expectedEpoch)) {
        _reportPlaybackError(
          'Native queue seek failed.',
          cause: error,
          stackTrace: stackTrace,
        );
      }
      return false;
    } finally {
      _nativeSequenceMutationDepth--;
    }
    if (!_isTransitionCurrent(expectedEpoch) || !identical(deck, _deck)) {
      return true;
    }
    final transition = _nativeIndexTail.then(
      (_) => _onNativeSequenceIndexChanged(
        deck,
        sequenceIndex,
        mappingGeneration: mappingGeneration,
      ),
    );
    _nativeIndexTail = transition.then<void>(
      (_) {},
      onError: (Object _, StackTrace _) {},
    );
    await transition;
    return true;
  }

  // --- Queue mutations -------------------------------------------------------
  Future<void> addQueueItem(BrutalSong song) =>
      _serializeQueueMutation(() => _insertQueueItem(_queue.length, song));

  Future<void> insertQueueItem(int index, BrutalSong song) =>
      _serializeQueueMutation(() => _insertQueueItem(index, song));

  Future<void> _insertQueueItem(int index, BrutalSong song) async {
    await initialize();

    if (_queue.isEmpty) {
      await _loadQueue([song], initialIndex: 0, autoPlay: false);
      return;
    }

    final targetIndex = index.clamp(0, _queue.length);
    final currentBeforeInsert = currentQueueIndex;
    _queue.insert(targetIndex, song);
    // Shift order entries pointing at or after the insertion point.
    _order = [for (final i in _order) i >= targetIndex ? i + 1 : i];
    if (_shuffleEnabled) {
      // Insert at a random upcoming spot; linear order appends in place.
      final insertPos =
          _orderPos + 1 + _random.nextInt(_order.length - _orderPos);
      _order.insert(insertPos, targetIndex);
    } else {
      _order = List<int>.generate(_queue.length, (i) => i);
      _orderPos = currentBeforeInsert == null
          ? 0
          : currentBeforeInsert >= targetIndex
          ? currentBeforeInsert + 1
          : currentBeforeInsert;
    }
    _markQueueChanged();
    _emitIndex();
    final nativeInsertPosition = _order.indexOf(targetIndex);
    if (nativeInsertPosition >= 0 &&
        await _tryMutateNativeSequence(
          (deck) => deck.insertSequenceSource(
            nativeInsertPosition,
            _playbackUriFor(song),
          ),
          insertedSong: song,
        )) {
      return;
    }
    await _refreshSeamlessPlan();
  }

  Future<void> removeQueueItem(int index) =>
      _serializeQueueMutation(() => _removeQueueItem(index));

  /// Removes one exact occurrence only if the caller's queue snapshot is
  /// still current. This prevents delayed dismiss gestures deleting a shifted
  /// row after another edit.
  Future<bool> removeQueueOccurrence({
    required int expectedQueueRevision,
    required int index,
    required String expectedSongId,
  }) => _serializeQueueOperation(() async {
    if (!_matchesQueueOccurrence(
      expectedQueueRevision: expectedQueueRevision,
      index: index,
      expectedSongId: expectedSongId,
    )) {
      return false;
    }
    await _removeQueueItem(index);
    return true;
  });

  Future<void> _removeQueueItem(int index) async {
    await initialize();
    if (index < 0 || index >= _queue.length) return;

    if (_queue.length == 1) {
      await _clearQueue();
      return;
    }

    final removingCurrent = index == currentQueueIndex;
    final nativeRemovePosition = _nativeSequenceQueueIndexes.indexOf(index);
    _queue.removeAt(index);

    final removedOrderPos = _order.indexOf(index);
    _order = [
      for (final i in _order)
        if (i != index) i > index ? i - 1 : i,
    ];
    if (removedOrderPos != -1 && removedOrderPos < _orderPos) {
      _orderPos--;
    }
    _orderPos = _orderPos.clamp(0, _order.length - 1);
    _markQueueChanged();

    if (removingCurrent) {
      final epoch = ++_epoch;
      await _startTrack(currentQueueIndex!, epoch: epoch);
    } else {
      _emitIndex();
      if (nativeRemovePosition >= 0 &&
          await _tryMutateNativeSequence(
            (deck) => deck.removeSequenceSourceAt(nativeRemovePosition),
          )) {
        return;
      }
      await _refreshSeamlessPlan();
    }
  }

  Future<void> updateQueueItem(int index, BrutalSong song) =>
      _serializeQueueMutation(() => _updateQueueItem(index, song));

  Future<void> _updateQueueItem(int index, BrutalSong song) async {
    await initialize();
    if (index < 0 || index >= _queue.length) return;

    // Guard against stale async updates (e.g. a slow stream prefetch that
    // finishes after the queue was rebuilt): only accept the update when
    // the slot still holds the same song.
    if (_queue[index].id != song.id) return;

    _queue[index] = song;
    _markQueueChanged();
    _emitIndex();
    // Never restart the live track — the new data applies on next load.
    if (index != currentQueueIndex) {
      final nativePosition = _nativeSequenceQueueIndexes.indexOf(index);
      if (nativePosition >= 0 &&
          await _tryMutateNativeSequence(
            (deck) => deck.replaceSequenceSource(
              nativePosition,
              _playbackUriFor(song),
            ),
            insertedSong: song,
          )) {
        return;
      }
      await _refreshSeamlessPlan();
    }
  }

  Future<void> moveQueueItem(int oldIndex, int newIndex) =>
      _serializeQueueMutation(() => _moveQueueItem(oldIndex, newIndex));

  /// Moves one exact occurrence only while the published snapshot remains
  /// current, avoiding captured-index reorder races.
  Future<bool> moveQueueOccurrence({
    required int expectedQueueRevision,
    required int oldIndex,
    required int newIndex,
    required String expectedSongId,
  }) => _serializeQueueOperation(() async {
    if (!_matchesQueueOccurrence(
          expectedQueueRevision: expectedQueueRevision,
          index: oldIndex,
          expectedSongId: expectedSongId,
        ) ||
        newIndex < 0 ||
        newIndex >= _queue.length) {
      return false;
    }
    await _moveQueueItem(oldIndex, newIndex);
    return true;
  });

  Future<void> _moveQueueItem(int oldIndex, int newIndex) async {
    await initialize();
    if (oldIndex < 0 || oldIndex >= _queue.length) return;
    if (newIndex < 0 || newIndex >= _queue.length) return;
    if (oldIndex == newIndex) return;

    final currentBeforeMove = currentQueueIndex;
    final oldSequencePosition = _nativeSequenceQueueIndexes.indexOf(oldIndex);
    final song = _queue.removeAt(oldIndex);
    _queue.insert(newIndex, song);

    // Remap order indices to the new queue layout.
    int remap(int i) {
      if (i == oldIndex) return newIndex;
      if (oldIndex < newIndex && i > oldIndex && i <= newIndex) return i - 1;
      if (newIndex < oldIndex && i >= newIndex && i < oldIndex) return i + 1;
      return i;
    }

    if (_shuffleEnabled) {
      _order = [for (final i in _order) remap(i)];
    } else {
      _order = List<int>.generate(_queue.length, (i) => i);
      _orderPos = currentBeforeMove == null ? 0 : remap(currentBeforeMove);
    }
    _markQueueChanged();
    _emitIndex();
    final newSequencePosition = _order.indexOf(newIndex);
    if (oldSequencePosition >= 0 &&
        newSequencePosition >= 0 &&
        await _tryMutateNativeSequence(
          (deck) => oldSequencePosition == newSequencePosition
              ? Future<void>.value()
              : deck.moveSequenceSource(
                  oldSequencePosition,
                  newSequencePosition,
                ),
        )) {
      return;
    }
    await _refreshSeamlessPlan();
  }

  Future<void> _serializeQueueMutation(Future<void> Function() operation) {
    return _serializeQueueOperation(operation);
  }

  Future<T> _serializeQueueOperation<T>(Future<T> Function() operation) {
    final next = _queueMutationTail.then((_) => operation());
    _queueMutationTail = next.then<void>(
      (_) {},
      onError: (Object _, StackTrace _) {},
    );
    return next;
  }

  bool _matchesQueueOccurrence({
    required int expectedQueueRevision,
    required int index,
    required String expectedSongId,
  }) =>
      _queueRevision == expectedQueueRevision &&
      index >= 0 &&
      index < _queue.length &&
      _queue[index].id == expectedSongId;

  Future<bool> _tryMutateNativeSequence(
    Future<void> Function(MutableMusicSequenceDeck deck) operation, {
    BrutalSong? insertedSong,
  }) async {
    final deck = _deck;
    if (!_nativeGaplessActive || deck is! MutableMusicSequenceDeck) {
      return false;
    }
    if (_nativeSequenceNarrowed) {
      final current = currentQueueIndex;
      if (current != null) {
        _nativeSequenceMappingGeneration++;
        _nativeSequenceQueueIndexes = <int>[current];
        _nativeSequenceDeckIndex = deck.sequenceIndex ?? 0;
        _nativeSequenceEpoch = _epoch;
        _emitSeamlessState();
      }
      return true;
    }
    if (insertedSong != null &&
        sourceResolver != null &&
        _songNeedsResolution(insertedSong)) {
      return false;
    }
    final expectedEpoch = _epoch;
    final mappingGeneration = ++_nativeSequenceMappingGeneration;
    _nativeSequenceMutationDepth++;
    try {
      await _serializeDeckMutation(() async {
        if (!_isTransitionCurrent(expectedEpoch) || !identical(deck, _deck)) {
          return;
        }
        await operation(deck);
      });
    } catch (error, stackTrace) {
      if (_isTransitionCurrent(expectedEpoch)) {
        _reportPlaybackError(
          'Could not update the native playback queue.',
          cause: error,
          stackTrace: stackTrace,
        );
      }
      return false;
    } finally {
      _nativeSequenceMutationDepth--;
    }
    if (!_isTransitionCurrent(expectedEpoch) || !identical(deck, _deck)) {
      return true;
    }
    _nativeSequenceQueueIndexes = List<int>.of(_order);
    _nativeSequenceNarrowed = false;
    final current = currentQueueIndex;
    final mappedPosition = current == null
        ? null
        : _nativeSequenceQueueIndexes.indexOf(current);
    _nativeSequenceDeckIndex = mappedPosition;
    _nativeSequenceEpoch = expectedEpoch;
    _emitSeamlessState();
    _scheduleNativeIndexReconciliation(
      deck,
      expectedEpoch: expectedEpoch,
      mappingGeneration: mappingGeneration,
    );
    return true;
  }

  Future<void> clearQueue() => _serializeQueueMutation(_clearQueue);

  Future<void> _clearQueue() async {
    await initialize();
    final epoch = ++_epoch;
    await _resetStandbyForTransition();
    await _cancelSourceSubscriptions();
    final queueChanged = _queue.isNotEmpty;
    _queue.clear();
    _order = <int>[];
    _orderPos = 0;
    _stopAfterCurrent = false;
    _deactivateNativeGapless();
    if (queueChanged) _markQueueChanged();
    final generation = _requestTransportIntent(
      _TransportIntent.stopped,
      force: true,
    );
    _setPlaying(false);
    if (epoch == _epoch) {
      await _applyTransportIntent(
        generation,
        targetSourceEpoch: epoch,
        permitInactivePauseOrStop: true,
      );
    }
    _emitIndex();
    _emitSeamlessState();
  }

  void _markQueueChanged() {
    _queueRevision++;
    _publicQueue = null;
  }

  // --- Modes -----------------------------------------------------------------
  Future<void> setVolume(double value) async {
    await initialize();
    _volume = value.clamp(0.0, 1.0);
    final crossfade = _crossfadeSession;
    if (crossfade == null) {
      await _deck.setVolume(_volume);
      final standby = _standbyDeck;
      if (standby != null && !identical(standby, _deck)) {
        await standby.setVolume(0);
      }
      return;
    }
    await Future.wait([
      crossfade.fromDeck.setVolume(_volume * (1 - _crossfadeProgress)),
      crossfade.toDeck.setVolume(_volume * _crossfadeProgress),
    ]);
  }

  /// Sets the overlap duration. Zero disables crossfade; any non-zero value is
  /// clamped to the supported 2–8 second range.
  Future<void> setCrossfadeDuration(Duration value) async {
    final configurationGeneration = ++_crossfadeConfigurationGeneration;
    await initialize();
    final normalized = value <= Duration.zero
        ? Duration.zero
        : Duration(
            microseconds: value.inMicroseconds.clamp(
              const Duration(seconds: 2).inMicroseconds,
              const Duration(seconds: 8).inMicroseconds,
            ),
          );
    if (normalized == _crossfadeDuration) return;
    if (normalized > Duration.zero) {
      final standby = await _ensureStandbyDeck();
      if (configurationGeneration != _crossfadeConfigurationGeneration) {
        return;
      }
      if (standby == null) {
        throw UnsupportedError(
          'Crossfade requires a standby deck. Inject crossfadeDeck when using '
          'a custom MusicDeck.',
        );
      }
    }
    if (configurationGeneration != _crossfadeConfigurationGeneration) return;

    final changedStrategy =
        (_crossfadeDuration == Duration.zero) != (normalized == Duration.zero);
    _crossfadeDuration = normalized;
    _emitSeamlessState();
    final current = currentQueueIndex;
    if (current == null || _loadedSourceEpoch == null) return;
    if (changedStrategy || _crossfadeSession != null) {
      final position = _deck.position;
      final epoch = ++_epoch;
      await _startTrack(current, epoch: epoch, initialPosition: position);
      return;
    }
    await _refreshSeamlessPlan();
  }

  Future<MusicDeck?> _ensureStandbyDeck() async {
    final existing = _standbyDeck;
    if (existing != null) return existing;
    if (!_canCreateStandbyDeck || _disposed) return null;

    final inFlight = _standbyDeckInitialization;
    if (inFlight != null) return inFlight;
    final creation = _createStandbyDeck();
    _standbyDeckInitialization = creation;
    try {
      return await creation;
    } finally {
      if (_standbyDeck == null) _standbyDeckInitialization = null;
    }
  }

  Future<MusicDeck?> _createStandbyDeck() async {
    final created = _JustAudioDeck();
    try {
      await created.setVolume(0);
    } catch (_) {
      await created.dispose();
      rethrow;
    }
    if (_disposed) {
      await created.dispose();
      return null;
    }
    _standbyDeck = created;
    _emitSeamlessState();
    return created;
  }

  /// Arms or cancels a one-shot stop at the end of the current item.
  Future<void> setStopAfterCurrent(bool enabled) async {
    final configurationGeneration = ++_stopAfterCurrentGeneration;
    await initialize();
    if (configurationGeneration != _stopAfterCurrentGeneration) return;
    if (_stopAfterCurrent == enabled) return;
    _stopAfterCurrent = enabled;
    _emitSeamlessState();
    final current = currentQueueIndex;
    if (current == null || _loadedSourceEpoch == null) return;

    // A native playlist must be narrowed immediately so the platform cannot
    // start the next item before Dart sees a completed event.
    if (_nativeGaplessActive || _crossfadeSession != null) {
      final position = _deck.position;
      final epoch = ++_epoch;
      await _startTrack(current, epoch: epoch, initialPosition: position);
      return;
    }
    await _resetStandbyForTransition();
    if (!enabled) {
      final sourceEpoch = _activeSourceEpoch;
      if (sourceEpoch != null) _scheduleCrossfadePreload(sourceEpoch);
    }
  }

  Future<void> setShuffle(bool enabled) async {
    await initialize();
    final nextValue = enabled && _queue.length > 1;
    if (nextValue == _shuffleEnabled) {
      _shuffleEnabled = nextValue;
      return;
    }
    _shuffleEnabled = nextValue;
    _rebuildOrder(startAtQueueIndex: currentQueueIndex);
    _emitPlaybackMode();
    await _refreshSeamlessPlan();
  }

  Future<void> cycleRepeat() async {
    await initialize();
    _repeatMode = switch (_repeatMode) {
      RepeatMode.off => RepeatMode.all,
      RepeatMode.all => RepeatMode.one,
      RepeatMode.one => RepeatMode.off,
    };
    _emitPlaybackMode();
    final deck = _deck;
    if (_nativeGaplessActive && deck is MusicSequenceDeck) {
      await deck.setSequenceLoopMode(_nativeLoopMode);
    } else {
      await _refreshSeamlessPlan();
    }
  }

  void _emitPlaybackMode() {
    if (_disposed) return;
    _playbackModeController.add((
      repeatMode: _repeatMode,
      shuffleEnabled: _shuffleEnabled,
    ));
  }

  void _emitSeamlessState() {
    if (!_disposed) _seamlessPlaybackController.add(seamlessPlaybackState);
  }

  Future<void> _refreshSeamlessPlan() async {
    final current = currentQueueIndex;
    final sourceEpoch = _activeSourceEpoch;
    if (current == null || sourceEpoch == null || _disposed) return;
    if (_nativeGaplessActive) {
      final position = _deck.position;
      final epoch = ++_epoch;
      await _startTrack(current, epoch: epoch, initialPosition: position);
      return;
    }
    await _resetStandbyForTransition();
    if (_isActiveSource(sourceEpoch)) _scheduleCrossfadePreload(sourceEpoch);
  }

  /// Rebuilds [_order] honoring shuffle, keeping the given track current.
  void _rebuildOrder({int? startAtQueueIndex}) {
    if (_queue.isEmpty) {
      _order = <int>[];
      _orderPos = 0;
      return;
    }

    final anchor = (startAtQueueIndex ?? 0).clamp(0, _queue.length - 1);
    if (_shuffleEnabled && _queue.length > 1) {
      final rest = [
        for (var i = 0; i < _queue.length; i++)
          if (i != anchor) i,
      ]..shuffle(_random);
      _order = [anchor, ...rest];
      _orderPos = 0;
    } else {
      _order = List<int>.generate(_queue.length, (i) => i);
      _orderPos = anchor;
    }
  }

  void _setPlaying(bool value) {
    if (_playing == value) return;
    _playing = value;
    if (!_disposed) _playingController.add(value);
  }

  bool _isTransitionCurrent(int epoch) => !_disposed && epoch == _epoch;

  bool _isActiveSource(int epoch) =>
      _isTransitionCurrent(epoch) && _activeSourceEpoch == epoch;

  int _requestTransportIntent(_TransportIntent intent, {bool force = false}) {
    if (!force && _transportIntent == intent) return _transportGeneration;
    _transportIntent = intent;
    return ++_transportGeneration;
  }

  bool _wasTransportApplied(int sourceEpoch, int generation) =>
      _lastAppliedSourceEpoch == sourceEpoch &&
      _lastAppliedTransportGeneration == generation &&
      _lastAppliedTransportIntent == _transportIntent;

  void _markTransportApplied(int sourceEpoch, int generation) {
    _lastAppliedSourceEpoch = sourceEpoch;
    _lastAppliedTransportGeneration = generation;
    _lastAppliedTransportIntent = _transportIntent;
  }

  Future<void> _applyTransportIntent(
    int generation, {
    required int targetSourceEpoch,
    bool permitInactivePauseOrStop = false,
  }) {
    return _serializeDeckMutation(() async {
      if (!_isTransitionCurrent(targetSourceEpoch) ||
          generation != _transportGeneration) {
        return;
      }

      final intent = _transportIntent;
      final sourceIsLoaded = _loadedSourceEpoch == targetSourceEpoch;
      if (!sourceIsLoaded) {
        if (!permitInactivePauseOrStop || intent == _TransportIntent.playing) {
          return;
        }
      } else {
        if (_wasTransportApplied(targetSourceEpoch, generation)) return;
        _markTransportApplied(targetSourceEpoch, generation);
      }

      switch (intent) {
        case _TransportIntent.playing:
          if (_deck.processingState == ProcessingState.completed) {
            await _deck.seek(Duration.zero);
            if (!_isActiveSource(targetSourceEpoch) ||
                generation != _transportGeneration) {
              return;
            }
          }
          try {
            final playback = _deck.play();
            _setPlaying(_deck.playing);
            unawaited(
              playback.then<void>(
                (_) {},
                onError: (Object error, StackTrace stackTrace) {
                  _handlePlayFutureError(
                    error,
                    stackTrace,
                    targetSourceEpoch,
                    generation,
                  );
                },
              ),
            );
          } catch (error, stackTrace) {
            _handlePlayFutureError(
              error,
              stackTrace,
              targetSourceEpoch,
              generation,
            );
          }
        case _TransportIntent.paused:
          await _deck.pause();
          if (generation == _transportGeneration) {
            _setPlaying(_deck.playing);
          }
        case _TransportIntent.stopped:
          await _deck.stop();
          if (generation == _transportGeneration) _setPlaying(false);
      }
    });
  }

  Future<void> _cancelSourceSubscriptions() async {
    _activeSourceEpoch = null;
    _activeSourceLeadIn = Duration.zero;
    _sourceRefreshRetriedEpoch = null;
    final processingSubscription = _processingStateSubscription;
    final durationSubscription = _sourceDurationSubscription;
    final errorSubscription = _errorSubscription;
    _processingStateSubscription = null;
    _sourceDurationSubscription = null;
    _errorSubscription = null;
    if (processingSubscription != null) {
      await processingSubscription.cancel();
    }
    if (durationSubscription != null) await durationSubscription.cancel();
    if (errorSubscription != null) await errorSubscription.cancel();
  }

  void _bindSourceCallbacks(
    int epoch,
    BrutalSong song, {
    bool sourceRefreshAttempted = false,
    Duration leadIn = Duration.zero,
  }) {
    _activeSourceEpoch = epoch;
    _activeSourceLeadIn = leadIn.isNegative ? Duration.zero : leadIn;
    _sourceRefreshRetriedEpoch = sourceRefreshAttempted ? epoch : null;
    final boundDeck = _deck;
    _sourceDurationSubscription = boundDeck.durationStream.listen((duration) {
      if (!_isActiveSource(epoch) || !identical(boundDeck, _deck)) return;
      if (!_disposed) _durationController.add(duration);
    });
    _processingStateSubscription = boundDeck.processingStateStream.listen((
      state,
    ) {
      if (!_isActiveSource(epoch) || !identical(boundDeck, _deck)) return;
      if (!_disposed) _processingStateController.add(state);
      if (state == ProcessingState.completed) {
        unawaited(_runTrackCompletion(epoch));
      }
    });
    _errorSubscription = boundDeck.errorStream.listen((error) {
      if (!_isActiveSource(epoch) ||
          !identical(boundDeck, _deck) ||
          _transportIntent == _TransportIntent.stopped) {
        return;
      }
      _handleRuntimePlaybackError(error, StackTrace.current, epoch, song);
    });
  }

  Future<void> _runTrackCompletion(int sourceEpoch) async {
    try {
      await _serializeQueueMutation(() => _onTrackCompleted(sourceEpoch));
    } catch (error, stackTrace) {
      if (!_isTransitionCurrent(sourceEpoch)) return;
      _reportPlaybackError(
        'Could not complete the track transition.',
        cause: error,
        stackTrace: stackTrace,
      );
      final generation = _requestTransportIntent(
        _TransportIntent.stopped,
        force: true,
      );
      try {
        await _applyTransportIntent(
          generation,
          targetSourceEpoch: sourceEpoch,
          permitInactivePauseOrStop: true,
        );
      } catch (_) {
        _setPlaying(false);
      }
    }
  }

  void _handlePlayFutureError(
    Object error,
    StackTrace stackTrace,
    int sourceEpoch,
    int transportGeneration,
  ) {
    if (!_isTransitionCurrent(sourceEpoch) ||
        _loadedSourceEpoch != sourceEpoch ||
        transportGeneration != _transportGeneration ||
        _transportIntent != _TransportIntent.playing) {
      return;
    }
    final index = currentQueueIndex;
    _handleRuntimePlaybackError(
      error,
      stackTrace,
      sourceEpoch,
      index != null && index >= 0 && index < _queue.length
          ? _queue[index]
          : null,
    );
  }

  void _handleRuntimePlaybackError(
    Object error,
    StackTrace stackTrace,
    int sourceEpoch,
    BrutalSong? song,
  ) {
    if (!_isTransitionCurrent(sourceEpoch) ||
        _loadedSourceEpoch != sourceEpoch ||
        _transportIntent == _TransportIntent.stopped) {
      return;
    }
    if (_lastFailedSourceEpoch == sourceEpoch &&
        _lastFailureTransportGeneration == _transportGeneration) {
      return;
    }
    _lastFailedSourceEpoch = sourceEpoch;
    _lastFailureTransportGeneration = _transportGeneration;
    _setPlaying(false);
    final crossfade = _crossfadeSession;
    if (crossfade != null && crossfade.epoch == sourceEpoch) {
      unawaited(_recoverOutgoingCrossfadeError(crossfade, error, stackTrace));
      return;
    }
    if (_nativeGaplessActive && _deck is MusicSequenceDeck) {
      unawaited(_recoverNativeSourceError(error, stackTrace, sourceEpoch));
      return;
    }
    unawaited(_recoverSingleSourceError(error, stackTrace, sourceEpoch, song));
  }

  Future<void> _recoverOutgoingCrossfadeError(
    _CrossfadeSession session,
    Object error,
    StackTrace stackTrace,
  ) async {
    final failedQueueIndex = currentQueueIndex;
    final failedSong =
        failedQueueIndex != null &&
            failedQueueIndex >= 0 &&
            failedQueueIndex < _queue.length
        ? _queue[failedQueueIndex]
        : null;
    final generation = _requestTransportIntent(
      _TransportIntent.paused,
      force: true,
    );
    _lastFailureTransportGeneration = generation;
    await _abortCrossfade(
      session,
      message: 'Playback failed during crossfade.',
      cause: error,
      stackTrace: stackTrace,
      errorSong: failedSong,
    );
    if (!_isTransitionCurrent(session.epoch) ||
        generation != _transportGeneration) {
      return;
    }
    try {
      await _serializeDeckMutation(() async {
        if (generation != _transportGeneration) return;
        await session.fromDeck.stop();
      });
    } catch (_) {
      // The original decoder error has already been surfaced.
    }
    if (generation == _transportGeneration) _setPlaying(false);
  }

  Future<void> _recoverSingleSourceError(
    Object error,
    StackTrace stackTrace,
    int sourceEpoch,
    BrutalSong? song,
  ) async {
    final failedQueueIndex = currentQueueIndex;
    if (song != null &&
        failedQueueIndex != null &&
        await _retryRuntimeSource(failedQueueIndex, sourceEpoch)) {
      return;
    }
    final generation = _requestTransportIntent(
      _TransportIntent.paused,
      force: true,
    );
    _lastFailureTransportGeneration = generation;
    _reportPlaybackError(
      'Playback failed.',
      song: song,
      cause: error,
      stackTrace: stackTrace,
    );
    try {
      await _serializeDeckMutation(() async {
        if (!_isTransitionCurrent(sourceEpoch) ||
            generation != _transportGeneration) {
          return;
        }
        await _deck.stop();
      });
    } catch (_) {
      // The decoder failure remains the primary actionable error.
    }
    if (generation == _transportGeneration) _setPlaying(false);
  }

  Future<void> _recoverNativeSourceError(
    Object error,
    StackTrace stackTrace,
    int sourceEpoch,
  ) async {
    if (!_isActiveSource(sourceEpoch)) return;
    final deck = _deck;
    if (deck is! MusicSequenceDeck) return;
    final reportedIndex = error is PlayerException
        ? error.index
        : deck.sequenceIndex;
    final mappingIsReliable =
        reportedIndex != null &&
        reportedIndex >= 0 &&
        reportedIndex < _nativeSequenceQueueIndexes.length &&
        reportedIndex == _nativeSequenceDeckIndex;
    final failedQueueIndex =
        reportedIndex != null &&
            reportedIndex >= 0 &&
            reportedIndex < _nativeSequenceQueueIndexes.length
        ? _nativeSequenceQueueIndexes[reportedIndex]
        : currentQueueIndex;
    final failedSong =
        failedQueueIndex != null &&
            failedQueueIndex >= 0 &&
            failedQueueIndex < _queue.length
        ? _queue[failedQueueIndex]
        : null;
    if (failedQueueIndex != null &&
        (mappingIsReliable || failedQueueIndex == currentQueueIndex) &&
        await _retryRuntimeSource(failedQueueIndex, sourceEpoch)) {
      return;
    }
    _reportPlaybackError(
      'Playback failed.',
      song: failedSong,
      cause: error,
      stackTrace: stackTrace,
    );

    if (mappingIsReliable) {
      final nextIndex = _repeatMode == RepeatMode.one
          ? (_order.length > 1 ? _peekNextQueueIndex() : null)
          : _peekNextQueueIndex();
      if (nextIndex != null) {
        final epoch = ++_epoch;
        _advanceOrderPos();
        await _startTrack(nextIndex, epoch: epoch);
        return;
      }
    }

    // If lazy preparation reports an index other than the live native index,
    // attribution is not reliable enough to mutate the Dart order. Stop the
    // platform player instead of leaving playWhenReady true on a dead decoder.
    final epoch = _epoch;
    final generation = _requestTransportIntent(
      _TransportIntent.stopped,
      force: true,
    );
    _lastFailureTransportGeneration = generation;
    await _applyTransportIntent(
      generation,
      targetSourceEpoch: epoch,
      permitInactivePauseOrStop: true,
    );
    if (generation == _transportGeneration) _setPlaying(false);
  }

  Future<bool> _retryRuntimeSource(int queueIndex, int sourceEpoch) async {
    if (_sourceRefreshInFlightEpoch == sourceEpoch) return true;
    if (sourceResolver == null ||
        _sourceRefreshRetriedEpoch == sourceEpoch ||
        !_isActiveSource(sourceEpoch) ||
        queueIndex < 0 ||
        queueIndex >= _queue.length) {
      return false;
    }

    _sourceRefreshInFlightEpoch = sourceEpoch;
    final retryPosition = _deck.position;
    try {
      try {
        await _resolveSong(queueIndex, epoch: sourceEpoch, force: true);
      } catch (_) {
        return false;
      }
      if (!_isTransitionCurrent(sourceEpoch)) return true;

      final retryEpoch = ++_epoch;
      await _startTrack(
        queueIndex,
        epoch: retryEpoch,
        initialPosition: retryPosition,
        sourceRefreshAttempted: true,
      );
      return true;
    } finally {
      if (_sourceRefreshInFlightEpoch == sourceEpoch) {
        _sourceRefreshInFlightEpoch = null;
      }
    }
  }

  void _emitIndex() {
    if (!_disposed) _indexController.add(currentQueueIndex);
  }

  void _reportPlaybackError(
    String message, {
    BrutalSong? song,
    Object? cause,
    StackTrace? stackTrace,
  }) {
    if (_disposed) return;
    _errorController.add(
      MusicPlaybackException(
        message: message,
        song: song,
        cause: cause,
        stackTrace: stackTrace,
      ),
    );
  }

  Future<void> _setDeckSource(MusicDeck deck, BrutalSong song, int epoch) {
    return _serializeDeckMutation(() async {
      await deck.setSource(_playbackUriFor(song));
      if (_isTransitionCurrent(epoch)) _loadedSourceEpoch = epoch;
    });
  }

  Future<void> _serializeDeckMutation(Future<void> Function() operation) {
    final next = _deckMutationTail.then((_) => operation());
    _deckMutationTail = next.then<void>(
      (_) {},
      onError: (Object _, StackTrace _) {},
    );
    return next;
  }

  Future<void> dispose() {
    final existing = _disposing;
    if (existing != null) return existing;
    _disposed = true;
    _epoch++;
    _transportGeneration++;
    _preloadGeneration++;
    _crossfadeConfigurationGeneration++;
    _stopAfterCurrentGeneration++;
    _crossfadePreload = null;
    _crossfadeSession = null;
    _cancelCrossfadeRamp();
    final disposal = _disposeInternal();
    _disposing = disposal;
    return disposal;
  }

  Future<void> _disposeInternal() async {
    final initialization = _initializing;
    if (initialization != null) {
      try {
        await initialization;
      } catch (_) {
        // Disposal still owns the deck after an interrupted/failed init.
      }
    }
    final standbyInitialization = _standbyDeckInitialization;
    if (standbyInitialization != null) {
      try {
        await standbyInitialization;
      } catch (_) {
        // A failed optional deck must not prevent primary deck disposal.
      }
    }
    try {
      await _cancelStandbyErrorSubscription();
    } catch (_) {
      // Deck disposal still owns all observer resources.
    }
    await _cancelSourceSubscriptions();
    await _unbindDeck();
    final active = _deck;
    final standby = _standbyDeck;
    // Disposing the players is what cancels a decoder/network operation. Do
    // not put that cancellation behind mutation tails: a setSource call can
    // otherwise keep disposal (and the owning widget/service) alive forever.
    await Future.wait([
      active.dispose(),
      if (standby != null && !identical(active, standby)) standby.dispose(),
    ]);
    await _indexController.close();
    await _playingController.close();
    await _positionController.close();
    await _durationController.close();
    await _seekController.close();
    await _processingStateController.close();
    await _errorController.close();
    await _playbackModeController.close();
    await _seamlessPlaybackController.close();
  }

  // --- Source building -------------------------------------------------------
  Uri _playbackUriFor(BrutalSong song) {
    final preferred = song.data.isNotEmpty ? song.data : song.uri;
    if (_looksLikeRawFilePath(preferred)) return Uri.file(preferred);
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

  bool _looksLikeRawFilePath(String value) =>
      value.startsWith('/') ||
      value.startsWith(r'\\') ||
      RegExp(r'^[A-Za-z]:[\\/]').hasMatch(value);

  static bool _isSupportedAudioModel(query.SongModel song) {
    final extension = song.fileExtension.toLowerCase();
    if (_supportedExtensions.contains(extension)) return true;
    return _isSupportedAudioPath(song.data);
  }

  static bool _isSupportedAudioPath(String path) {
    final dotIndex = path.lastIndexOf('.');
    if (dotIndex < 0 || dotIndex == path.length - 1) return false;
    final extension = path.substring(dotIndex + 1).toLowerCase();
    return _supportedExtensions.contains(extension);
  }

  static int _compareSongs(BrutalSong left, BrutalSong right) {
    final titleCompare = left.title.toLowerCase().compareTo(
      right.title.toLowerCase(),
    );
    if (titleCompare != 0) return titleCompare;
    return left.artist.toLowerCase().compareTo(right.artist.toLowerCase());
  }
}
