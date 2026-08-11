import 'dart:async';

import 'package:audio_service/audio_service.dart';
import 'package:brutal_beats/models/song_model.dart';
import 'package:brutal_beats/services/background_music_handler.dart';
import 'package:brutal_beats/services/media_catalog.dart';
import 'package:brutal_beats/services/music_service.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:just_audio/just_audio.dart';

void main() {
  group('BackgroundMusicHandler media browser', () {
    late _TrackingMusicDeck deck;
    late MusicService service;
    late MutableMediaCatalog catalog;
    late BackgroundMusicHandler handler;

    setUp(() {
      deck = _TrackingMusicDeck();
      service = MusicService(deck: deck, sessionInitializer: () async {});
      catalog = MutableMediaCatalog(
        librarySongs: [_song('alpha'), _song('beta')],
        collections: [
          MediaCatalogCollection(
            id: 'favorites',
            title: 'Favorites',
            songs: [_song('beta')],
          ),
        ],
      );
      handler = BackgroundMusicHandler(musicService: service, catalog: catalog);
    });

    tearDown(() async {
      await handler.dispose();
      await service.dispose();
      await catalog.dispose();
    });

    test('browses root, catalog, and a paginated live queue', () async {
      await service.loadQueue([_song('queued-a'), _song('queued-b')]);

      final root = await handler.getChildren(AudioService.browsableRootId);
      final library = await handler.getChildren(MediaCatalog.libraryId);
      final queuePage = await handler
          .getChildren(BackgroundMusicHandler.queueRootId, {
            'android.media.browse.extra.PAGE': 1,
            'android.media.browse.extra.PAGE_SIZE': 1,
          });
      final recent = await handler.getChildren(AudioService.recentRootId);

      expect(root.map((item) => item.title), ['Queue', 'Library', 'Favorites']);
      expect(root.every((item) => item.playable == false), isTrue);
      expect(library.map((item) => item.title), ['alpha', 'beta']);
      expect(library.every((item) => item.playable == true), isTrue);
      expect(
        library.every(
          (item) =>
              !(item.extras ?? const <String, dynamic>{}).containsKey('data'),
        ),
        isTrue,
      );
      expect(queuePage.single.title, 'queued-b');
      expect(queuePage.single.extras!['queueIndex'], 1);
      expect(queuePage.single.extras, isNot(contains('sourceMediaId')));
      expect(recent.single.title, 'queued-a');
      expect(await handler.getMediaItem(queuePage.single.id), queuePage.single);
      expect(await handler.getChildren('missing'), isEmpty);
      expect(await handler.getMediaItem('missing'), isNull);
    });

    test('search merges catalog and queue without duplicate songs', () async {
      await service.loadQueue([_song('alpha'), _song('queue-only')]);

      final all = await handler.search('');
      final queueOnly = await handler.search('QUEUE-ONLY');

      expect(all.map((item) => item.title), ['alpha', 'beta', 'queue-only']);
      expect(queueOnly.single.title, 'queue-only');
      expect(queueOnly.single.id, startsWith('brutalbeats:queue-item:'));
    });

    test('publishes only HTTPS artwork without embedded credentials', () async {
      catalog.replace(
        librarySongs: <BrutalSong>[
          _song('secure').copyWith(imageUrl: 'https://example.com/cover.jpg'),
          _song('local').copyWith(imageUrl: 'file:///private/cover.jpg'),
          _song('cleartext').copyWith(imageUrl: 'http://example.com/cover.jpg'),
          _song(
            'credentials',
          ).copyWith(imageUrl: 'https://user:password@example.com/cover.jpg'),
        ],
        collections: const <MediaCatalogCollection>[],
      );

      final library = await handler.getChildren(MediaCatalog.libraryId);

      expect(library.first.artUri, Uri.parse('https://example.com/cover.jpg'));
      expect(library.skip(1).every((item) => item.artUri == null), isTrue);
    });

    test('pushes queue metadata updates to subscribed clients', () async {
      await service.loadQueue([_song('first'), _song('second')]);
      final childrenChanged = handler
          .subscribeToChildren(BackgroundMusicHandler.queueRootId)
          .skip(1)
          .first;

      await service.updateQueueItem(
        1,
        _song('second', title: 'Resolved title'),
      );

      expect(await childrenChanged, contains('revision'));
      final queue = await handler.getChildren(
        BackgroundMusicHandler.queueRootId,
      );
      expect(queue.last.title, 'Resolved title');
      expect(handler.queue.value.last.title, 'Resolved title');
    });

    test(
      'index changes invalidate queue parents but not catalog parents',
      () async {
        await service.loadQueue([_song('first'), _song('second')]);
        final queueChanges = <Map<String, dynamic>>[];
        final rootChanges = <Map<String, dynamic>>[];
        final queueSubscription = handler
            .subscribeToChildren(BackgroundMusicHandler.queueRootId)
            .skip(1)
            .listen(queueChanges.add);
        final rootSubscription = handler
            .subscribeToChildren(MediaCatalog.rootId)
            .skip(1)
            .listen(rootChanges.add);
        addTearDown(queueSubscription.cancel);
        addTearDown(rootSubscription.cancel);

        await service.seekToQueueIndex(1);
        await Future<void>.delayed(Duration.zero);

        expect(queueChanges, hasLength(1));
        expect(
          queueChanges.single['parentMediaId'],
          BackgroundMusicHandler.queueRootId,
        );
        expect(rootChanges, isEmpty);
      },
    );

    test('index changes do not republish or reconvert a large queue', () async {
      final queueEmissions = <List<MediaItem>>[];
      final subscription = handler.queue.listen(queueEmissions.add);
      addTearDown(subscription.cancel);
      final songs = <BrutalSong>[
        for (var index = 0; index < 2000; index++)
          _song('duplicate-${index % 17}', title: 'Track $index'),
      ];

      await service.loadQueue(songs);
      await Future<void>.delayed(Duration.zero);
      final emissionsAfterLoad = queueEmissions.length;
      final publishedQueue = handler.queue.value;

      await service.seekToQueueIndex(songs.length - 1);
      await Future<void>.delayed(Duration.zero);

      expect(queueEmissions, hasLength(emissionsAfterLoad));
      expect(identical(handler.queue.value, publishedQueue), isTrue);
      expect(handler.mediaItem.value?.title, 'Track 1999');

      await service.updateQueueItem(
        songs.length - 1,
        _song('duplicate-${(songs.length - 1) % 17}', title: 'Resolved'),
      );
      await Future<void>.delayed(Duration.zero);

      expect(queueEmissions, hasLength(emissionsAfterLoad + 1));
      expect(handler.queue.value.last.title, 'Resolved');
    });

    test('plays a catalog result with its full collection context', () async {
      final library = await handler.getChildren(MediaCatalog.libraryId);

      await handler.playFromMediaId(library.last.id);

      expect(service.queue.map((song) => song.id), ['alpha', 'beta']);
      expect(service.currentQueueIndex, 1);
      expect(service.isPlaying, isTrue);
      final sessionIds = handler.queue.value.map((item) => item.id).toList();
      expect(sessionIds, hasLength(2));
      expect(sessionIds.toSet(), hasLength(2));
      expect(sessionIds, isNot(containsAll(<String>['alpha', 'beta'])));
      expect(handler.mediaItem.value!.id, sessionIds.last);
    });

    test('publishes decoder loading and buffering states', () async {
      await service.loadQueue([_song('buffering')]);

      deck.emitProcessing(ProcessingState.buffering);
      await Future<void>.delayed(Duration.zero);
      expect(
        handler.playbackState.value.processingState,
        AudioProcessingState.buffering,
      );

      deck.emitProcessing(ProcessingState.ready);
      await Future<void>.delayed(Duration.zero);
      expect(
        handler.playbackState.value.processingState,
        AudioProcessingState.ready,
      );

      deck.emitError(StateError('decoder failed'));
      await Future<void>.delayed(Duration.zero);
      await Future<void>.delayed(Duration.zero);
      expect(
        handler.playbackState.value.processingState,
        AudioProcessingState.error,
      );
      expect(handler.playbackState.value.errorCode, isNotNull);
      expect(
        handler.playbackState.value.errorMessage,
        contains('Playback failed'),
      );

      await service.updateQueueItem(
        0,
        _song('buffering', title: 'Resolved metadata'),
      );
      await Future<void>.delayed(Duration.zero);
      expect(
        handler.playbackState.value.processingState,
        AudioProcessingState.error,
        reason: 'metadata-only index emissions must retain decoder errors',
      );

      await handler.play();
      expect(
        handler.playbackState.value.processingState,
        isNot(AudioProcessingState.error),
      );
    });

    test('clearing the queue replaces stale native metadata', () async {
      await service.loadQueue([_song('stale-title')]);
      expect(handler.mediaItem.value?.title, 'stale-title');

      await service.clearQueue();
      await Future<void>.delayed(Duration.zero);

      expect(handler.queue.value, isEmpty);
      expect(
        handler.mediaItem.value?.id,
        BackgroundMusicHandler.emptyMediaItemId,
      );
      expect(handler.mediaItem.value?.title, isNot('stale-title'));
    });

    test('selects a queue item and rejects its stale browser ID', () async {
      await service.loadQueue([_song('first'), _song('second')]);
      final queue = await handler.getChildren(
        BackgroundMusicHandler.queueRootId,
      );

      await handler.playFromMediaId(queue.last.id);

      expect(service.currentQueueIndex, 1);
      expect(service.isPlaying, isTrue);

      await service.loadQueue([_song('replacement'), _song('different')]);
      final sourceCallsBeforeStaleSelection = deck.sourceCalls.length;
      await handler.playFromMediaId(queue.last.id);

      expect(service.currentQueueIndex, 0);
      expect(deck.sourceCalls, hasLength(sourceCallsBeforeStaleSelection));
    });

    test(
      'exports opaque metadata and unique playable duplicate occurrences',
      () async {
        const localPath = r'C:\Private Music\Set One\secret.flac';
        const localUri = 'file:///C:/Private%20Music/Set%20One/secret.flac';
        const remoteUrl =
            'https://stream.private.example/audio.mp3?token=top-secret';
        const privateLocalId = 'file:C:/Private Music/Set One/secret.flac';
        const privateRemoteId = 'js:$remoteUrl';
        final local = _song(
          privateLocalId,
          title: 'Local track',
          uri: localUri,
          data: localPath,
        );
        final duplicate = _song(
          privateRemoteId,
          title: 'Remote track',
          uri: remoteUrl,
          data: remoteUrl,
        );
        catalog.replace(
          librarySongs: <BrutalSong>[local, duplicate],
          collections: <MediaCatalogCollection>[
            MediaCatalogCollection(
              id: localPath,
              title: 'Private collection',
              songs: <BrutalSong>[duplicate],
            ),
          ],
        );
        await service.loadQueue(<BrutalSong>[duplicate, local, duplicate]);

        final root = await handler.getChildren(MediaCatalog.rootId);
        final library = await handler.getChildren(MediaCatalog.libraryId);
        final browserQueue = await handler.getChildren(
          BackgroundMusicHandler.queueRootId,
        );
        final search = await handler.search('track');
        final sessionQueue = handler.queue.value;
        final exposed = <MediaItem>[
          ...root,
          ...library,
          ...browserQueue,
          ...search,
          ...sessionQueue,
          handler.mediaItem.value!,
        ];
        final forbidden = <String>[
          localPath,
          localUri,
          remoteUrl,
          privateLocalId,
          privateRemoteId,
          Uri.encodeComponent(localPath),
          Uri.encodeComponent(privateLocalId),
          Uri.encodeComponent(privateRemoteId),
        ];

        for (final item in exposed) {
          final transportMetadata = '${item.id}\n${item.extras}';
          for (final secret in forbidden) {
            expect(
              transportMetadata,
              isNot(contains(secret)),
              reason: 'Leaked "$secret" through ${item.id}',
            );
          }
        }
        expect(
          library.every(
            (item) =>
                RegExp(r'^brutalbeats:song:[0-9a-f]{64}$').hasMatch(item.id),
          ),
          isTrue,
        );
        final collection = root.singleWhere(
          (item) => item.title == 'Private collection',
        );
        expect(
          collection.id,
          matches(r'^brutalbeats:collection:[0-9a-f]{64}$'),
        );

        final duplicateIds = <String>[
          sessionQueue.first.id,
          sessionQueue.last.id,
        ];
        expect(duplicateIds.toSet(), hasLength(2));
        expect(
          browserQueue.map((item) => item.id),
          sessionQueue.map((item) => item.id),
        );
        expect(handler.mediaItem.value!.id, sessionQueue.first.id);

        await handler.playFromMediaId(browserQueue.last.id);

        expect(service.currentQueueIndex, 2);
        expect(service.isPlaying, isTrue);
        expect(handler.mediaItem.value!.id, sessionQueue.last.id);
        expect(
          (await handler.getMediaItem(sessionQueue.last.id))!.id,
          sessionQueue.last.id,
        );
        expect(await handler.getMediaItem(privateRemoteId), isNull);
      },
    );

    test(
      'unknown IDs are no-ops and search playback uses first match',
      () async {
        await handler.playFromMediaId('unknown');

        expect(service.queue, isEmpty);
        expect(deck.sourceCalls, isEmpty);

        await handler.playFromSearch('BETA');

        expect(service.currentQueueIndex, 1);
        expect(service.queue[1].id, 'beta');
        expect(service.isPlaying, isTrue);
      },
    );

    test(
      'uses an atomic catalog refresh without rebuilding the handler',
      () async {
        final childrenChanged = handler
            .subscribeToChildren(MediaCatalog.rootId)
            .skip(1)
            .first;
        catalog.replace(
          librarySongs: [_song('replacement')],
          collections: [
            MediaCatalogCollection(
              id: 'smart:recent',
              title: 'Recently Played',
              songs: [_song('recent')],
            ),
          ],
        );

        expect(await childrenChanged, containsPair('revision', 1));

        final library = await handler.getChildren(MediaCatalog.libraryId);
        final searchResults = await handler.search('recent');

        expect(library.single.title, 'replacement');
        expect(searchResults.single.title, 'recent');

        await handler.playFromMediaId(searchResults.single.id);

        expect(service.queue.single.id, 'recent');
        expect(service.isPlaying, isTrue);
      },
    );
  });
}

BrutalSong _song(String id, {String? title, String? uri, String? data}) {
  final url = uri ?? 'https://example.com/${Uri.encodeComponent(id)}.mp3';
  return BrutalSong(
    id: id,
    title: title ?? id,
    artist: 'Artist',
    album: 'Album',
    duration: const Duration(minutes: 3),
    uri: url,
    data: data ?? url,
    artworkId: 0,
    fileExtension: 'mp3',
  );
}

class _TrackingMusicDeck implements MusicDeck {
  final StreamController<Duration> _position =
      StreamController<Duration>.broadcast();
  final StreamController<Duration?> _duration =
      StreamController<Duration?>.broadcast();
  final StreamController<bool> _playing = StreamController<bool>.broadcast();
  final StreamController<ProcessingState> _processing =
      StreamController<ProcessingState>.broadcast();
  final StreamController<Object> _errors = StreamController<Object>.broadcast();

  final List<Uri> sourceCalls = <Uri>[];
  Duration positionValue = Duration.zero;
  Duration? durationValue = const Duration(minutes: 3);
  bool playingValue = false;
  ProcessingState processingStateValue = ProcessingState.ready;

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
  Duration? get duration => durationValue;
  @override
  bool get playing => playingValue;
  @override
  ProcessingState get processingState => processingStateValue;

  @override
  Future<void> setSource(Uri uri) async {
    sourceCalls.add(uri);
    positionValue = Duration.zero;
    processingStateValue = ProcessingState.ready;
  }

  @override
  Future<void> setVolume(double volume) async {}

  @override
  Future<void> seek(Duration position) async {
    positionValue = position;
    _position.add(position);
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
    positionValue = Duration.zero;
    processingStateValue = ProcessingState.idle;
    _playing.add(false);
  }

  void emitProcessing(ProcessingState state) {
    processingStateValue = state;
    _processing.add(state);
  }

  void emitError(Object error) => _errors.add(error);

  @override
  Future<void> dispose() async {
    await _position.close();
    await _duration.close();
    await _playing.close();
    await _processing.close();
    await _errors.close();
  }
}
