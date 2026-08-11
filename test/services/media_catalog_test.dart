import 'dart:async';

import 'package:brutal_beats/models/song_listening_stats.dart';
import 'package:brutal_beats/models/song_model.dart';
import 'package:brutal_beats/services/media_catalog.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('MutableMediaCatalog', () {
    test('builds collision-safe folders and playback contexts', () {
      final first = _song('same:id', title: 'First');
      final duplicate = _song('same:id', title: 'Duplicate');
      final second = _song('other/id', title: 'Second');
      final catalog = MutableMediaCatalog(
        librarySongs: [first, duplicate, second],
        collections: [
          MediaCatalogCollection(
            id: 'favorites:2026',
            title: 'Favorites',
            songs: [second],
          ),
        ],
      );

      final root = catalog.childrenOf(MediaCatalog.rootId);
      final library = catalog.childrenOf(MediaCatalog.libraryId);
      final favorites = catalog.childrenOf(
        root.singleWhere((entry) => entry.title == 'Favorites').id,
      );

      expect(root.map((entry) => entry.title), ['Library', 'Favorites']);
      expect(library, hasLength(2));
      expect(library.first.id, isNot(first.id));
      expect(favorites.single.id, isNot(library.last.id));
      expect(catalog.itemById(library.first.id), same(library.first));

      final selection = catalog.resolve(library.last.id)!;
      expect(selection.songs.map((song) => song.id), ['same:id', 'other/id']);
      expect(selection.index, 1);
      expect(() => selection.songs.add(first), throwsUnsupportedError);
    });

    test('uses deterministic opaque and internally resolvable browser IDs', () {
      expect(
        MediaCatalog.opaqueId('test', const <String>['a']),
        'brutalbeats:test:'
        '204862e166ae519d3eb85ba7b2648b442afb06e56fa6c4099a78ecea61e0cdc3',
      );
      const privateId = 'file:C:/Private Music/Set One/secret.flac';
      const privateCollectionId = r'C:\Private Music\Set One';
      final song = _song(
        privateId,
        title: 'Safe title',
        data: r'C:\Private Music\Set One\secret.flac',
      );
      final first = MutableMediaCatalog(
        librarySongs: <BrutalSong>[song],
        collections: <MediaCatalogCollection>[
          MediaCatalogCollection(
            id: privateCollectionId,
            title: 'Safe collection',
            songs: <BrutalSong>[song],
          ),
        ],
      );
      final second = MutableMediaCatalog(
        librarySongs: <BrutalSong>[song],
        collections: <MediaCatalogCollection>[
          MediaCatalogCollection(
            id: privateCollectionId,
            title: 'Safe collection',
            songs: <BrutalSong>[song],
          ),
        ],
      );
      addTearDown(first.dispose);
      addTearDown(second.dispose);

      final firstRoot = first.childrenOf(MediaCatalog.rootId);
      final secondRoot = second.childrenOf(MediaCatalog.rootId);
      final firstLibrary = first.childrenOf(MediaCatalog.libraryId);
      final secondLibrary = second.childrenOf(MediaCatalog.libraryId);
      final collectionId = firstRoot
          .singleWhere((entry) => entry.title == 'Safe collection')
          .id;
      final exposedIds = <String>[
        ...firstRoot.map((entry) => entry.id),
        ...firstLibrary.map((entry) => entry.id),
        ...first.childrenOf(collectionId).map((entry) => entry.id),
      ];

      expect(_entryShape(secondRoot), _entryShape(firstRoot));
      expect(_entryShape(secondLibrary), _entryShape(firstLibrary));
      expect(collectionId, matches(r'^brutalbeats:collection:[0-9a-f]{64}$'));
      expect(
        firstLibrary.single.id,
        matches(r'^brutalbeats:song:[0-9a-f]{64}$'),
      );
      for (final id in exposedIds) {
        expect(id, isNot(contains(privateId)));
        expect(id, isNot(contains(privateCollectionId)));
        expect(id, isNot(contains(Uri.encodeComponent(privateId))));
        expect(id, isNot(contains(Uri.encodeComponent(privateCollectionId))));
      }
      expect(first.itemById(firstLibrary.single.id), firstLibrary.single);
      expect(first.resolve(firstLibrary.single.id)!.songs.single, same(song));
      expect(
        first.resolve(first.childrenOf(collectionId).single.id)!.songs.single,
        same(song),
      );
    });

    test('searches metadata case-insensitively without duplicate songs', () {
      final shared = _song('shared', title: 'Heavy Weather', artist: 'Signal');
      final collectionOnly = _song(
        'rare',
        title: 'Quiet Track',
        album: 'Hidden Gems',
      );
      final catalog = MutableMediaCatalog(
        librarySongs: [shared],
        collections: [
          MediaCatalogCollection(
            id: 'favorites',
            title: 'Favorites',
            songs: [shared, collectionOnly],
          ),
        ],
      );

      expect(catalog.search('WEATHER').single.song, same(shared));
      expect(catalog.search('signal').single.song, same(shared));
      expect(catalog.search('hidden').single.song, same(collectionOnly));
      expect(catalog.search('').map((entry) => entry.song!.id), [
        'shared',
        'rare',
      ]);
    });

    test('replace swaps indexes atomically and unknown IDs are safe', () {
      final oldSong = _song('old');
      final newSong = _song('new');
      final catalog = MutableMediaCatalog(librarySongs: [oldSong]);
      final oldMediaId = catalog.childrenOf(MediaCatalog.libraryId).single.id;

      catalog.replace(librarySongs: [newSong]);

      final newMediaId = catalog.childrenOf(MediaCatalog.libraryId).single.id;
      expect(catalog.itemById(oldMediaId), isNull);
      expect(catalog.resolve(oldMediaId), isNull);
      expect(catalog.resolve(newMediaId)!.songs.single, same(newSong));
      expect(catalog.childrenOf('missing'), isEmpty);
      expect(catalog.search('does not exist'), isEmpty);
    });

    test(
      'replaceAsync atomically installs equivalent catalog indexes',
      () async {
        final oldSong = _song('old');
        final first = _song('first', title: 'Heavy Signal');
        final duplicate = _song('first', title: 'Ignored Duplicate');
        final second = _song('second', album: 'Hidden Gems');
        final snapshot = MediaCatalogSnapshot(
          librarySongs: [first, duplicate, second],
          collections: [
            MediaCatalogCollection(
              id: 'favorites:2026',
              title: 'Favorites',
              songs: [second, first],
            ),
          ],
        );
        final synchronous = MutableMediaCatalog();
        final asynchronous = MutableMediaCatalog(librarySongs: [oldSong]);
        addTearDown(synchronous.dispose);
        addTearDown(asynchronous.dispose);

        synchronous.replace(
          librarySongs: snapshot.librarySongs,
          collections: snapshot.collections,
        );
        final revisions = <int>[];
        final subscription = asynchronous.revisionStream.listen(revisions.add);
        addTearDown(subscription.cancel);

        final replacement = asynchronous.replaceAsync(snapshot: snapshot);
        expect(
          asynchronous.childrenOf(MediaCatalog.libraryId).single.song!.id,
          'old',
        );
        expect(await replacement, isTrue);

        final expectedRoot = synchronous.childrenOf(MediaCatalog.rootId);
        final actualRoot = asynchronous.childrenOf(MediaCatalog.rootId);
        expect(_entryShape(actualRoot), _entryShape(expectedRoot));
        for (final folder in expectedRoot) {
          expect(
            _entryShape(asynchronous.childrenOf(folder.id)),
            _entryShape(synchronous.childrenOf(folder.id)),
          );
        }

        final hidden = asynchronous.search('HIDDEN').single;
        expect(hidden.song!.id, 'second');
        expect(
          _entryShape(asynchronous.search('signal')),
          _entryShape(synchronous.search('signal')),
        );
        expect(asynchronous.itemById(hidden.id), same(hidden));
        expect(asynchronous.resolve(hidden.id)!.songs.map((song) => song.id), [
          'first',
          'second',
        ]);
        expect(revisions, hasLength(1));
      },
    );

    test(
      'replaceAsync resolves IDs and derives smart sections in its isolate',
      () async {
        final olderPlayed = _song(
          'older',
          title: 'Alpha',
          data: r'C:\Music\Metal\Alpha.mp3',
        );
        final recentUnplayed = _song(
          'recent',
          title: 'Beta',
          data: r'C:\Music\Metal\Beta.mp3',
        );
        final referenced = _song('remote', title: 'Remote Favorite');
        final catalog = MutableMediaCatalog();
        addTearDown(catalog.dispose);

        final published = await catalog.replaceAsync(
          snapshot: MediaCatalogSnapshot(
            librarySongs: [olderPlayed, recentUnplayed],
            referencedSongs: [referenced],
            collectionReferences: [
              MediaCatalogCollectionReference(
                id: 'favorites',
                title: 'Favorites',
                songIds: ['remote', 'missing', 'recent'],
              ),
            ],
            smartPlaylistStatsBySongId: {
              'older': SongListeningStats(
                firstSeenAt: DateTime.utc(2026),
                playCount: 4,
              ),
              'recent': SongListeningStats.initial(DateTime.utc(2026, 2)),
            },
          ),
        );

        expect(published, isTrue);
        final root = catalog.childrenOf(MediaCatalog.rootId);
        final exportedIds = <String>[
          ...root.map((entry) => entry.id),
          for (final section in root)
            ...catalog.childrenOf(section.id).map((entry) => entry.id),
        ].join('\n');
        expect(root.map((entry) => entry.title), [
          'Library',
          'Favorites',
          'Recently Added',
          'Most Played',
          'Never Played',
          'Folder · Metal',
        ]);
        expect(exportedIds, isNot(contains(r'C:\Music\Metal')));
        expect(
          exportedIds,
          isNot(contains(Uri.encodeComponent(r'C:\Music\Metal'))),
        );
        expect(_songIdsIn(catalog, root, 'Favorites'), ['remote', 'recent']);
        expect(_songIdsIn(catalog, root, 'Recently Added'), [
          'recent',
          'older',
        ]);
        expect(_songIdsIn(catalog, root, 'Most Played'), ['older']);
        expect(_songIdsIn(catalog, root, 'Never Played'), ['recent']);
        expect(_songIdsIn(catalog, root, 'Folder · Metal'), [
          'older',
          'recent',
        ]);
      },
    );

    test(
      'replaceAsync rejection preserves indexes and emits no revision',
      () async {
        final oldSong = _song('old');
        final catalog = MutableMediaCatalog(librarySongs: [oldSong]);
        addTearDown(catalog.dispose);
        final oldEntry = catalog.childrenOf(MediaCatalog.libraryId).single;
        final revisions = <int>[];
        final subscription = catalog.revisionStream.listen(revisions.add);
        addTearDown(subscription.cancel);
        var guardCalls = 0;

        final published = await catalog.replaceAsync(
          snapshot: MediaCatalogSnapshot(librarySongs: [_song('new')]),
          shouldPublish: () {
            guardCalls++;
            return false;
          },
        );

        expect(published, isFalse);
        expect(guardCalls, 1);
        expect(
          catalog.childrenOf(MediaCatalog.libraryId).single,
          same(oldEntry),
        );
        expect(catalog.search('').single.song, same(oldSong));
        expect(revisions, isEmpty);
      },
    );

    test(
      'synchronous replace invalidates an older asynchronous build',
      () async {
        final catalog = MutableMediaCatalog(librarySongs: [_song('initial')]);
        addTearDown(catalog.dispose);
        final revisions = <int>[];
        final subscription = catalog.revisionStream.listen(revisions.add);
        addTearDown(subscription.cancel);

        final olderBuild = catalog.replaceAsync(
          snapshot: MediaCatalogSnapshot(librarySongs: [_song('stale')]),
        );
        catalog.replace(librarySongs: [_song('current')]);

        expect(await olderBuild, isFalse);
        expect(catalog.search('').single.song!.id, 'current');
        expect(revisions, hasLength(1));
      },
    );

    test('reentrant guard cannot overwrite its own newer replace', () async {
      final catalog = MutableMediaCatalog(librarySongs: [_song('initial')]);
      addTearDown(catalog.dispose);
      final revisions = <int>[];
      final subscription = catalog.revisionStream.listen(revisions.add);
      addTearDown(subscription.cancel);

      final published = await catalog.replaceAsync(
        snapshot: MediaCatalogSnapshot(librarySongs: [_song('stale')]),
        shouldPublish: () {
          catalog.replace(librarySongs: [_song('current')]);
          return true;
        },
      );

      expect(published, isFalse);
      expect(catalog.search('').single.song!.id, 'current');
      expect(revisions, hasLength(1));
    });

    test(
      'only the newest overlapping asynchronous build can publish',
      () async {
        final catalog = MutableMediaCatalog(librarySongs: [_song('initial')]);
        addTearDown(catalog.dispose);
        final revisions = <int>[];
        final subscription = catalog.revisionStream.listen(revisions.add);
        addTearDown(subscription.cancel);

        final older = catalog.replaceAsync(
          snapshot: MediaCatalogSnapshot(librarySongs: [_song('older')]),
        );
        final newer = catalog.replaceAsync(
          snapshot: MediaCatalogSnapshot(librarySongs: [_song('newer')]),
        );

        expect(await Future.wait([older, newer]), [isFalse, isTrue]);
        expect(catalog.search('').single.song!.id, 'newer');
        expect(revisions, hasLength(1));
      },
    );

    test('dispose invalidates an in-flight catalog build', () async {
      final catalog = MutableMediaCatalog(librarySongs: [_song('initial')]);
      final replacement = catalog.replaceAsync(
        snapshot: MediaCatalogSnapshot(librarySongs: [_song('late')]),
      );

      await catalog.dispose();

      expect(await replacement, isFalse);
      expect(catalog.search('').single.song!.id, 'initial');
    });
  });

  group('MediaCatalogUpdateCoordinator', () {
    test('discards stale builds and coalesces pending revisions', () async {
      var revision = 0;
      final captured = <int>[];
      final published = <int>[];
      final builds = <_ControlledCatalogBuild>[];
      final firstStarted = Completer<void>();
      final secondStarted = Completer<void>();
      final coordinator = MediaCatalogUpdateCoordinator(
        readRevision: () => revision,
        captureSnapshot: () {
          captured.add(revision);
          return MediaCatalogSnapshot(librarySongs: [_song('$revision')]);
        },
        replaceAsync: (snapshot, shouldPublish) {
          final build = _ControlledCatalogBuild(
            revision: int.parse(snapshot.librarySongs.single.id),
            shouldPublish: shouldPublish,
          );
          builds.add(build);
          if (builds.length == 1) firstStarted.complete();
          if (builds.length == 2) secondStarted.complete();
          return build.run(published);
        },
      );
      addTearDown(() async {
        for (final build in builds) {
          build.complete();
        }
        await coordinator.dispose();
      });

      coordinator.requestUpdate();
      await firstStarted.future;
      expect(captured, [0]);

      revision = 1;
      coordinator.requestUpdate();
      revision = 2;
      coordinator.requestUpdate();
      expect(builds, hasLength(1));

      builds.first.complete();
      await secondStarted.future;
      expect(captured, [0, 2]);
      expect(builds.map((build) => build.revision), [0, 2]);
      expect(published, isEmpty);

      builds.last.complete();
      await coordinator.idle;
      expect(published, [2]);
      expect(builds, hasLength(2));
    });

    test(
      'reports a failed build and retries only on a later request',
      () async {
        var attempts = 0;
        var publications = 0;
        final errors = <Object>[];
        final coordinator = MediaCatalogUpdateCoordinator(
          readRevision: () => 7,
          captureSnapshot: () =>
              MediaCatalogSnapshot(librarySongs: [_song('retry')]),
          replaceAsync: (snapshot, shouldPublish) async {
            attempts++;
            if (attempts == 1) throw StateError('build failed');
            if (!shouldPublish()) return false;
            publications++;
            return true;
          },
          onError: (error, stackTrace) => errors.add(error),
        );
        addTearDown(coordinator.dispose);

        coordinator.requestUpdate();
        await coordinator.idle;
        expect(attempts, 1);
        expect(publications, 0);
        expect(errors.single, isA<StateError>());

        coordinator.requestUpdate();
        await coordinator.idle;
        expect(attempts, 2);
        expect(publications, 1);

        coordinator.requestUpdate();
        await coordinator.idle;
        expect(attempts, 2);
      },
    );

    test('dispose rejects an in-flight publication and waits for it', () async {
      final started = Completer<void>();
      final release = Completer<void>();
      var publications = 0;
      var attempts = 0;
      final coordinator = MediaCatalogUpdateCoordinator(
        readRevision: () => 1,
        captureSnapshot: () =>
            MediaCatalogSnapshot(librarySongs: [_song('pending')]),
        replaceAsync: (snapshot, shouldPublish) async {
          attempts++;
          started.complete();
          await release.future;
          if (!shouldPublish()) return false;
          publications++;
          return true;
        },
      );
      addTearDown(() async {
        if (!release.isCompleted) release.complete();
        await coordinator.dispose();
      });

      coordinator.requestUpdate();
      await started.future;
      final disposed = coordinator.dispose();
      release.complete();
      await disposed;

      coordinator.requestUpdate();
      await coordinator.idle;
      expect(attempts, 1);
      expect(publications, 0);
    });
  });
}

List<(String, String, bool, int?, String?)> _entryShape(
  Iterable<MediaCatalogEntry> entries,
) {
  return entries
      .map(
        (entry) => (
          entry.id,
          entry.title,
          entry.playable,
          entry.childCount,
          entry.song?.id,
        ),
      )
      .toList(growable: false);
}

Iterable<String> _songIdsIn(
  MutableMediaCatalog catalog,
  List<MediaCatalogEntry> root,
  String title,
) {
  final parentId = root.singleWhere((entry) => entry.title == title).id;
  return catalog.childrenOf(parentId).map((entry) => entry.song!.id);
}

class _ControlledCatalogBuild {
  _ControlledCatalogBuild({
    required this.revision,
    required this.shouldPublish,
  });

  final int revision;
  final bool Function() shouldPublish;
  final Completer<void> _completion = Completer<void>();

  Future<bool> run(List<int> published) async {
    await _completion.future;
    final canPublish = shouldPublish();
    if (canPublish) published.add(revision);
    return canPublish;
  }

  void complete() {
    if (!_completion.isCompleted) _completion.complete();
  }
}

BrutalSong _song(
  String id, {
  String? title,
  String artist = 'Artist',
  String album = 'Album',
  String? data,
}) {
  final url = 'https://example.com/${Uri.encodeComponent(id)}.mp3';
  return BrutalSong(
    id: id,
    title: title ?? id,
    artist: artist,
    album: album,
    duration: const Duration(minutes: 3),
    uri: data == null ? url : Uri.file(data).toString(),
    data: data ?? url,
    artworkId: 0,
    fileExtension: 'mp3',
  );
}
