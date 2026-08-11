import 'dart:async';
import 'dart:convert';
import 'dart:isolate';

import '../models/smart_playlist.dart';
import '../models/song_listening_stats.dart';
import '../models/song_model.dart';

/// A browseable item exposed to media clients such as Android Auto.
class MediaCatalogEntry {
  const MediaCatalogEntry._({
    required this.id,
    required this.title,
    required this.playable,
    this.song,
    this.childCount,
  });

  const MediaCatalogEntry.folder({
    required String id,
    required String title,
    int? childCount,
  }) : this._(id: id, title: title, playable: false, childCount: childCount);

  MediaCatalogEntry.song({required String id, required BrutalSong song})
    : this._(id: id, title: song.title, playable: true, song: song);

  final String id;
  final String title;
  final bool playable;
  final BrutalSong? song;
  final int? childCount;
}

/// The queue context needed when a browsed song is selected for playback.
class MediaCatalogPlayback {
  MediaCatalogPlayback({required List<BrutalSong> songs, required this.index})
    : songs = List<BrutalSong>.unmodifiable(songs);

  MediaCatalogPlayback._shared({required this.songs, required this.index});

  final List<BrutalSong> songs;
  final int index;
}

/// A named, browseable collection such as Favorites or Recently Added.
class MediaCatalogCollection {
  MediaCatalogCollection({
    required this.id,
    required this.title,
    required Iterable<BrutalSong> songs,
  }) : songs = List<BrutalSong>.unmodifiable(songs);

  final String id;
  final String title;
  final List<BrutalSong> songs;
}

/// A named collection whose song IDs are resolved while building the catalog.
///
/// Keeping references as IDs lets provider state be copied quickly without
/// filtering every collection on the UI isolate first.
class MediaCatalogCollectionReference {
  MediaCatalogCollectionReference({
    required this.id,
    required this.title,
    required Iterable<String> songIds,
  }) : songIds = List<String>.unmodifiable(songIds);

  final String id;
  final String title;
  final List<String> songIds;
}

/// An immutable copy of the provider state needed to build a media catalog.
///
/// The object graph only contains Dart values, so it can safely cross the
/// isolate boundary used by [MutableMediaCatalog.replaceAsync].
class MediaCatalogSnapshot {
  factory MediaCatalogSnapshot({
    required Iterable<BrutalSong> librarySongs,
    Iterable<MediaCatalogCollection> collections =
        const <MediaCatalogCollection>[],
    Iterable<BrutalSong> referencedSongs = const <BrutalSong>[],
    Iterable<MediaCatalogCollectionReference> collectionReferences =
        const <MediaCatalogCollectionReference>[],
    Map<String, SongListeningStats>? smartPlaylistStatsBySongId,
  }) {
    return MediaCatalogSnapshot._(
      librarySongs: List<BrutalSong>.unmodifiable(librarySongs),
      // Collections already own unmodifiable song lists, so only the outer
      // list needs copying.
      collections: List<MediaCatalogCollection>.unmodifiable(collections),
      referencedSongs: List<BrutalSong>.unmodifiable(referencedSongs),
      collectionReferences: List<MediaCatalogCollectionReference>.unmodifiable(
        collectionReferences,
      ),
      smartPlaylistStatsBySongId: smartPlaylistStatsBySongId == null
          ? null
          : Map<String, SongListeningStats>.unmodifiable(
              smartPlaylistStatsBySongId,
            ),
    );
  }

  /// Captures provider-owned lists and maps that are already immutable,
  /// stable snapshots, avoiding another full copy before the isolate handoff.
  factory MediaCatalogSnapshot.fromImmutableInputs({
    required List<BrutalSong> librarySongs,
    Iterable<MediaCatalogCollection> collections =
        const <MediaCatalogCollection>[],
    List<BrutalSong> referencedSongs = const <BrutalSong>[],
    Iterable<MediaCatalogCollectionReference> collectionReferences =
        const <MediaCatalogCollectionReference>[],
    Map<String, SongListeningStats>? smartPlaylistStatsBySongId,
  }) {
    return MediaCatalogSnapshot._(
      librarySongs: librarySongs,
      collections: List<MediaCatalogCollection>.unmodifiable(collections),
      referencedSongs: referencedSongs,
      collectionReferences: List<MediaCatalogCollectionReference>.unmodifiable(
        collectionReferences,
      ),
      smartPlaylistStatsBySongId: smartPlaylistStatsBySongId,
    );
  }

  MediaCatalogSnapshot._({
    required this.librarySongs,
    required this.collections,
    required this.referencedSongs,
    required this.collectionReferences,
    required this.smartPlaylistStatsBySongId,
  });

  final List<BrutalSong> librarySongs;
  final List<MediaCatalogCollection> collections;
  final List<BrutalSong> referencedSongs;
  final List<MediaCatalogCollectionReference> collectionReferences;

  /// A non-null map requests Recently Added, Most Played, Never Played, and
  /// folder sections. Their filtering and sorting happen in the build isolate.
  final Map<String, SongListeningStats>? smartPlaylistStatsBySongId;
}

typedef MediaCatalogRevisionReader = int Function();
typedef MediaCatalogSnapshotCapture = MediaCatalogSnapshot Function();
typedef MediaCatalogSnapshotReplace =
    Future<bool> Function(
      MediaCatalogSnapshot snapshot,
      bool Function() shouldPublish,
    );
typedef MediaCatalogUpdateErrorCallback =
    void Function(Object error, StackTrace stackTrace);

/// Coalesces catalog notifications while an asynchronous index build runs.
///
/// A replacement must honor the supplied publish guard. This ensures an old
/// snapshot can finish building without replacing a newer requested revision.
class MediaCatalogUpdateCoordinator {
  MediaCatalogUpdateCoordinator({
    required MediaCatalogRevisionReader readRevision,
    required MediaCatalogSnapshotCapture captureSnapshot,
    required MediaCatalogSnapshotReplace replaceAsync,
    MediaCatalogUpdateErrorCallback? onError,
  }) : _readRevision = readRevision,
       _captureSnapshot = captureSnapshot,
       _replaceAsync = replaceAsync,
       _onError = onError;

  final MediaCatalogRevisionReader _readRevision;
  final MediaCatalogSnapshotCapture _captureSnapshot;
  final MediaCatalogSnapshotReplace _replaceAsync;
  final MediaCatalogUpdateErrorCallback? _onError;

  int? _requestedRevision;
  int? _publishedRevision;
  int _generation = 0;
  bool _scheduled = false;
  bool _running = false;
  bool _disposed = false;
  Completer<void>? _idleCompleter;

  /// Completes when no scheduled or active replacement remains.
  Future<void> get idle {
    if (!_scheduled && !_running) return Future<void>.value();
    return _idleCompleter!.future;
  }

  /// Records the latest revision and schedules a build in a microtask.
  ///
  /// Repeated notifications for the same revision are ignored. If the current
  /// attempt fails, a later request for that revision is allowed to retry.
  void requestUpdate() {
    if (_disposed) return;

    late final int revision;
    try {
      revision = _readRevision();
    } catch (error, stackTrace) {
      _reportError(error, stackTrace);
      return;
    }

    final hasPendingWork = _scheduled || _running;
    if (hasPendingWork && revision == _requestedRevision) return;
    if (!hasPendingWork && revision == _publishedRevision) return;

    _requestedRevision = revision;
    _generation++;
    _markBusy();
    if (hasPendingWork) return;

    _scheduled = true;
    scheduleMicrotask(() => unawaited(_drain()));
  }

  /// Prevents queued or in-flight snapshots from being published.
  Future<void> dispose() {
    if (!_disposed) {
      _disposed = true;
      _generation++;
    }
    if (!_scheduled && !_running) _completeIdle();
    return idle;
  }

  Future<void> _drain() async {
    _scheduled = false;
    if (_disposed) {
      _completeIdle();
      return;
    }

    _running = true;
    try {
      while (!_disposed) {
        final revision = _requestedRevision;
        if (revision == null || revision == _publishedRevision) break;
        final generation = _generation;

        try {
          final snapshot = _captureSnapshot();
          if (_disposed) break;
          if (generation != _generation) continue;

          final published = await _replaceAsync(
            snapshot,
            () => !_disposed && generation == _generation,
          );
          if (_disposed) break;
          if (generation != _generation) continue;
          if (published) _publishedRevision = revision;
          // A rejected current build is retried only after another request.
          break;
        } catch (error, stackTrace) {
          _reportError(error, stackTrace);
          if (_disposed) break;
          if (generation != _generation) continue;
          // Avoid a tight retry loop when the current snapshot cannot build.
          break;
        }
      }
    } finally {
      _running = false;
      _completeIdle();
    }
  }

  void _markBusy() {
    if (_idleCompleter == null || _idleCompleter!.isCompleted) {
      _idleCompleter = Completer<void>();
    }
  }

  void _completeIdle() {
    final completer = _idleCompleter;
    if (completer != null && !completer.isCompleted) completer.complete();
  }

  void _reportError(Object error, StackTrace stackTrace) {
    final callback = _onError;
    if (callback == null) return;
    try {
      callback(error, stackTrace);
    } catch (callbackError, callbackStackTrace) {
      // Error reporting must not strand [idle] or fail an unawaited drain.
      Zone.current.handleUncaughtError(callbackError, callbackStackTrace);
    }
  }
}

/// Read-only catalog boundary used by the background media handler.
abstract interface class MediaCatalog {
  static const String rootId = 'root';
  static const String libraryId = 'brutalbeats:library';

  /// Creates a deterministic client-facing ID without embedding its private
  /// source values. The full SHA-256 digest also makes accidental collisions
  /// between paths, URLs, and provider IDs vanishingly unlikely.
  static String opaqueId(String kind, Iterable<String> components) {
    final input = jsonEncode(<String>[kind, ...components]);
    return 'brutalbeats:$kind:${_sha256Hex(utf8.encode(input))}';
  }

  /// Emits after browseable sections are replaced so connected media clients
  /// can invalidate cached children and request the updated catalog.
  Stream<int> get revisionStream;

  List<MediaCatalogEntry> childrenOf(String parentId);
  MediaCatalogEntry? itemById(String mediaId);
  List<MediaCatalogEntry> search(String query, {int? limit});
  MediaCatalogPlayback? resolve(String mediaId);
}

/// An in-memory catalog optimized for the repeated, read-only queries made by
/// car displays. Call [replace] or [replaceAsync] whenever the app's library
/// or smart collections change.
class MutableMediaCatalog implements MediaCatalog {
  MutableMediaCatalog({
    Iterable<BrutalSong> librarySongs = const <BrutalSong>[],
    Iterable<MediaCatalogCollection> collections =
        const <MediaCatalogCollection>[],
  }) {
    replace(librarySongs: librarySongs, collections: collections);
  }

  Map<String, List<MediaCatalogEntry>> _children = const {};
  Map<String, MediaCatalogEntry> _items = const {};
  Map<String, MediaCatalogPlayback> _playback = const {};
  List<MediaCatalogEntry> _searchable = const [];
  Map<String, String> _searchText = const {};
  final StreamController<int> _revisionController =
      StreamController<int>.broadcast(sync: true);
  int _revision = 0;
  int _replacementGeneration = 0;
  bool _disposed = false;
  Future<void>? _disposeFuture;

  @override
  Stream<int> get revisionStream => _revisionController.stream;

  void replace({
    required Iterable<BrutalSong> librarySongs,
    Iterable<MediaCatalogCollection> collections =
        const <MediaCatalogCollection>[],
  }) {
    _ensureActive();
    _replacementGeneration++;
    final snapshot = MediaCatalogSnapshot(
      librarySongs: librarySongs,
      collections: collections,
    );
    _install(_buildMediaCatalog(snapshot));
  }

  /// Builds all browse, playback, and search indexes outside the UI isolate.
  ///
  /// Returns `false` without changing the catalog if a newer replacement was
  /// requested, [shouldPublish] rejects the snapshot, or this catalog was
  /// disposed while the build was running.
  Future<bool> replaceAsync({
    required MediaCatalogSnapshot snapshot,
    bool Function()? shouldPublish,
  }) async {
    _ensureActive();
    final generation = ++_replacementGeneration;
    final build = await Isolate.run(() => _buildMediaCatalog(snapshot));
    if (_disposed || generation != _replacementGeneration) return false;
    if (shouldPublish != null && !shouldPublish()) return false;
    // The guard is arbitrary synchronous code and may itself replace or
    // dispose this catalog. Recheck immediately before publishing.
    if (_disposed || generation != _replacementGeneration) return false;
    _install(build);
    return true;
  }

  /// Releases the change stream when a short-lived catalog is used in tests.
  /// The application catalog intentionally lives for the process lifetime.
  Future<void> dispose() {
    if (!_disposed) {
      _disposed = true;
      _replacementGeneration++;
      _disposeFuture = _revisionController.close();
    }
    return _disposeFuture ?? Future<void>.value();
  }

  @override
  List<MediaCatalogEntry> childrenOf(String parentId) =>
      _children[parentId] ?? const <MediaCatalogEntry>[];

  @override
  MediaCatalogEntry? itemById(String mediaId) => _items[mediaId];

  @override
  List<MediaCatalogEntry> search(String query, {int? limit}) {
    final needle = query.trim().toLowerCase();
    if (limit != null && limit <= 0) return const <MediaCatalogEntry>[];
    if (needle.isEmpty && (limit == null || limit >= _searchable.length)) {
      return _searchable;
    }
    final results = <MediaCatalogEntry>[];
    for (final entry in _searchable) {
      if (needle.isNotEmpty && !_searchText[entry.id]!.contains(needle)) {
        continue;
      }
      results.add(entry);
      if (limit != null && results.length == limit) break;
    }
    return List<MediaCatalogEntry>.unmodifiable(results);
  }

  @override
  MediaCatalogPlayback? resolve(String mediaId) => _playback[mediaId];

  void _install(_MediaCatalogBuild build) {
    _children = build.children;
    _items = build.items;
    _playback = build.playback;
    _searchable = build.searchable;
    _searchText = build.searchText;
    _revisionController.add(++_revision);
  }

  void _ensureActive() {
    if (_disposed) {
      throw StateError('Cannot replace a disposed media catalog.');
    }
  }
}

final class _MediaCatalogBuild {
  const _MediaCatalogBuild({
    required this.children,
    required this.items,
    required this.playback,
    required this.searchable,
    required this.searchText,
  });

  final Map<String, List<MediaCatalogEntry>> children;
  final Map<String, MediaCatalogEntry> items;
  final Map<String, MediaCatalogPlayback> playback;
  final List<MediaCatalogEntry> searchable;
  final Map<String, String> searchText;
}

_MediaCatalogBuild _buildMediaCatalog(MediaCatalogSnapshot snapshot) {
  final children = <String, List<MediaCatalogEntry>>{};
  final items = <String, MediaCatalogEntry>{};
  final playback = <String, MediaCatalogPlayback>{};
  final searchableBySongId = <String, MediaCatalogEntry>{};
  final searchText = <String, String>{};
  final rootChildren = <MediaCatalogEntry>[];

  void addSection({
    required String parentId,
    required String title,
    required Iterable<BrutalSong> sourceSongs,
  }) {
    final songs = _deduplicateSongs(sourceSongs);
    final entries = <MediaCatalogEntry>[];
    for (var index = 0; index < songs.length; index++) {
      final song = songs[index];
      final entry = MediaCatalogEntry.song(
        id: _songMediaId(parentId, song.id),
        song: song,
      );
      entries.add(entry);
      items[entry.id] = entry;
      playback[entry.id] = MediaCatalogPlayback._shared(
        songs: songs,
        index: index,
      );
      if (!searchableBySongId.containsKey(song.id)) {
        searchableBySongId[song.id] = entry;
        searchText[entry.id] = '${song.title}\n${song.artist}\n${song.album}'
            .toLowerCase();
      }
    }

    final immutableEntries = List<MediaCatalogEntry>.unmodifiable(entries);
    final folder = MediaCatalogEntry.folder(
      id: parentId,
      title: title,
      childCount: immutableEntries.length,
    );
    children[parentId] = immutableEntries;
    items[parentId] = folder;
    rootChildren.add(folder);
  }

  addSection(
    parentId: MediaCatalog.libraryId,
    title: 'Library',
    sourceSongs: snapshot.librarySongs,
  );

  final seenCollectionIds = <String>{};
  void addCollection({
    required String id,
    required String title,
    required Iterable<BrutalSong> songs,
  }) {
    final collectionId = id.trim();
    if (collectionId.isEmpty || !seenCollectionIds.add(collectionId)) return;
    addSection(
      parentId: _collectionMediaId(collectionId),
      title: title.trim().isEmpty ? collectionId : title.trim(),
      sourceSongs: songs,
    );
  }

  for (final collection in snapshot.collections) {
    addCollection(
      id: collection.id,
      title: collection.title,
      songs: collection.songs,
    );
  }

  final songsById = <String, BrutalSong>{
    for (final song in snapshot.referencedSongs) song.id: song,
    // Library metadata wins when a saved reference has the same song ID.
    for (final song in snapshot.librarySongs) song.id: song,
  };

  Iterable<BrutalSong> resolveSongIds(Iterable<String> songIds) sync* {
    for (final songId in songIds) {
      final song = songsById[songId];
      if (song != null) yield song;
    }
  }

  for (final reference in snapshot.collectionReferences) {
    addCollection(
      id: reference.id,
      title: reference.title,
      songs: resolveSongIds(reference.songIds),
    );
  }

  final smartStats = snapshot.smartPlaylistStatsBySongId;
  if (smartStats != null) {
    const engine = SmartPlaylistEngine();
    addCollection(
      id: 'smart:recently-added',
      title: 'Recently Added',
      songs: engine.resolve(
        query: const SmartPlaylistQuery.recentlyAdded(),
        songs: snapshot.librarySongs,
        statsBySongId: smartStats,
      ),
    );
    addCollection(
      id: 'smart:most-played',
      title: 'Most Played',
      songs: engine.resolve(
        query: const SmartPlaylistQuery.mostPlayed(),
        songs: snapshot.librarySongs,
        statsBySongId: smartStats,
      ),
    );
    addCollection(
      id: 'smart:never-played',
      title: 'Never Played',
      songs: engine.resolve(
        query: const SmartPlaylistQuery.neverPlayed(),
        songs: snapshot.librarySongs,
        statsBySongId: smartStats,
      ),
    );
    for (final folder in engine.songsByFolder(snapshot.librarySongs).entries) {
      addCollection(
        id: 'folder:${folder.key}',
        title: 'Folder · ${_folderName(folder.key)}',
        songs: folder.value,
      );
    }
  }

  children[MediaCatalog.rootId] = List<MediaCatalogEntry>.unmodifiable(
    rootChildren,
  );
  return _MediaCatalogBuild(
    children: Map<String, List<MediaCatalogEntry>>.unmodifiable(children),
    items: Map<String, MediaCatalogEntry>.unmodifiable(items),
    playback: Map<String, MediaCatalogPlayback>.unmodifiable(playback),
    searchable: List<MediaCatalogEntry>.unmodifiable(searchableBySongId.values),
    searchText: Map<String, String>.unmodifiable(searchText),
  );
}

List<BrutalSong> _deduplicateSongs(Iterable<BrutalSong> songs) {
  final unique = <String, BrutalSong>{};
  for (final song in songs) {
    unique.putIfAbsent(song.id, () => song);
  }
  return List<BrutalSong>.unmodifiable(unique.values);
}

String _collectionMediaId(String collectionId) =>
    MediaCatalog.opaqueId('collection', <String>[collectionId]);

String _songMediaId(String parentId, String songId) =>
    MediaCatalog.opaqueId('song', <String>[parentId, songId]);

String _folderName(String path) {
  final parts = path
      .replaceAll('\\', '/')
      .split('/')
      .where((part) => part.isNotEmpty)
      .toList(growable: false);
  if (parts.isEmpty) return 'Root';
  final name = parts.last;
  return RegExp(r'^[A-Za-z]:$').hasMatch(name) ? 'Drive' : name;
}

const int _uint32Mask = 0xffffffff;

const List<int> _sha256InitialState = <int>[
  0x6a09e667,
  0xbb67ae85,
  0x3c6ef372,
  0xa54ff53a,
  0x510e527f,
  0x9b05688c,
  0x1f83d9ab,
  0x5be0cd19,
];

const List<int> _sha256RoundConstants = <int>[
  0x428a2f98,
  0x71374491,
  0xb5c0fbcf,
  0xe9b5dba5,
  0x3956c25b,
  0x59f111f1,
  0x923f82a4,
  0xab1c5ed5,
  0xd807aa98,
  0x12835b01,
  0x243185be,
  0x550c7dc3,
  0x72be5d74,
  0x80deb1fe,
  0x9bdc06a7,
  0xc19bf174,
  0xe49b69c1,
  0xefbe4786,
  0x0fc19dc6,
  0x240ca1cc,
  0x2de92c6f,
  0x4a7484aa,
  0x5cb0a9dc,
  0x76f988da,
  0x983e5152,
  0xa831c66d,
  0xb00327c8,
  0xbf597fc7,
  0xc6e00bf3,
  0xd5a79147,
  0x06ca6351,
  0x14292967,
  0x27b70a85,
  0x2e1b2138,
  0x4d2c6dfc,
  0x53380d13,
  0x650a7354,
  0x766a0abb,
  0x81c2c92e,
  0x92722c85,
  0xa2bfe8a1,
  0xa81a664b,
  0xc24b8b70,
  0xc76c51a3,
  0xd192e819,
  0xd6990624,
  0xf40e3585,
  0x106aa070,
  0x19a4c116,
  0x1e376c08,
  0x2748774c,
  0x34b0bcb5,
  0x391c0cb3,
  0x4ed8aa4a,
  0x5b9cca4f,
  0x682e6ff3,
  0x748f82ee,
  0x78a5636f,
  0x84c87814,
  0x8cc70208,
  0x90befffa,
  0xa4506ceb,
  0xbef9a3f7,
  0xc67178f2,
];

String _sha256Hex(List<int> input) {
  final messageLength = ((input.length + 9 + 63) ~/ 64) * 64;
  final message = List<int>.filled(messageLength, 0, growable: false);
  message.setRange(0, input.length, input);
  message[input.length] = 0x80;
  final bitLength = input.length * 8;
  for (var byte = 0; byte < 8; byte++) {
    message[message.length - 1 - byte] = (bitLength >>> (byte * 8)) & 0xff;
  }

  final state = List<int>.of(_sha256InitialState, growable: false);
  final words = List<int>.filled(64, 0, growable: false);
  for (var chunk = 0; chunk < message.length; chunk += 64) {
    for (var index = 0; index < 16; index++) {
      final offset = chunk + index * 4;
      words[index] =
          (message[offset] << 24) |
          (message[offset + 1] << 16) |
          (message[offset + 2] << 8) |
          message[offset + 3];
    }
    for (var index = 16; index < 64; index++) {
      final previous15 = words[index - 15];
      final previous2 = words[index - 2];
      final sigma0 =
          _rotateRight32(previous15, 7) ^
          _rotateRight32(previous15, 18) ^
          (previous15 >>> 3);
      final sigma1 =
          _rotateRight32(previous2, 17) ^
          _rotateRight32(previous2, 19) ^
          (previous2 >>> 10);
      words[index] =
          (words[index - 16] + sigma0 + words[index - 7] + sigma1) &
          _uint32Mask;
    }

    var a = state[0];
    var b = state[1];
    var c = state[2];
    var d = state[3];
    var e = state[4];
    var f = state[5];
    var g = state[6];
    var h = state[7];
    for (var index = 0; index < 64; index++) {
      final sum1 =
          _rotateRight32(e, 6) ^ _rotateRight32(e, 11) ^ _rotateRight32(e, 25);
      final choice = (e & f) ^ ((~e & _uint32Mask) & g);
      final temporary1 =
          (h + sum1 + choice + _sha256RoundConstants[index] + words[index]) &
          _uint32Mask;
      final sum0 =
          _rotateRight32(a, 2) ^ _rotateRight32(a, 13) ^ _rotateRight32(a, 22);
      final majority = (a & b) ^ (a & c) ^ (b & c);
      final temporary2 = (sum0 + majority) & _uint32Mask;

      h = g;
      g = f;
      f = e;
      e = (d + temporary1) & _uint32Mask;
      d = c;
      c = b;
      b = a;
      a = (temporary1 + temporary2) & _uint32Mask;
    }

    state[0] = (state[0] + a) & _uint32Mask;
    state[1] = (state[1] + b) & _uint32Mask;
    state[2] = (state[2] + c) & _uint32Mask;
    state[3] = (state[3] + d) & _uint32Mask;
    state[4] = (state[4] + e) & _uint32Mask;
    state[5] = (state[5] + f) & _uint32Mask;
    state[6] = (state[6] + g) & _uint32Mask;
    state[7] = (state[7] + h) & _uint32Mask;
  }

  return state.map((word) => word.toRadixString(16).padLeft(8, '0')).join();
}

int _rotateRight32(int value, int shift) =>
    ((value >>> shift) | (value << (32 - shift))) & _uint32Mask;
