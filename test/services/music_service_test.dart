import 'dart:async';
import 'dart:io';

import 'package:audio_service/audio_service.dart';
import 'package:brutal_beats/models/song_model.dart';
import 'package:brutal_beats/services/background_music_handler.dart';
import 'package:brutal_beats/services/music_service.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:just_audio/just_audio.dart';

void main() {
  group('MusicService queue engine', () {
    late FakeMusicDeck deck;
    late MusicService service;

    setUp(() {
      deck = FakeMusicDeck();
      service = MusicService(deck: deck, sessionInitializer: () async {});
    });

    tearDown(() => service.dispose());

    test('queue view stays identical until a logical queue mutation', () async {
      expect(identical(service.queue, service.queue), isTrue);

      await service.loadQueue([_song('a'), _song('b')]);
      final loadedQueue = service.queue;

      expect(identical(loadedQueue, service.queue), isTrue);
      expect(() => loadedQueue.add(_song('blocked')), throwsUnsupportedError);

      await service.seekToQueueIndex(1);

      expect(identical(loadedQueue, service.queue), isTrue);

      await service.insertQueueItem(2, _song('c'));

      expect(identical(loadedQueue, service.queue), isFalse);
      expect(identical(service.queue, service.queue), isTrue);
    });

    test(
      'selected-folder scan filters, sorts, and deduplicates overlapping roots',
      () async {
        final root = await Directory.systemTemp.createTemp(
          'brutal_beats_scan_',
        );
        addTearDown(() async {
          if (await root.exists()) await root.delete(recursive: true);
        });
        final nested = Directory('${root.path}${Platform.pathSeparator}nested');
        await nested.create();
        await File('${root.path}${Platform.pathSeparator}zeta.FLAC').create();
        await File('${nested.path}${Platform.pathSeparator}Alpha.mp3').create();
        await File(
          '${nested.path}${Platform.pathSeparator}ignored.txt',
        ).create();

        final songs = await service.scanSongs(
          folderPaths: <String>[root.path, nested.path],
        );

        expect(songs.map((song) => song.title), <String>['Alpha', 'zeta']);
        expect(songs.map((song) => song.id).toSet(), hasLength(2));
      },
    );

    test('queue revision excludes index-only transport changes', () async {
      expect(service.queueRevision, 0);

      await service.loadQueue([_song('a'), _song('b'), _song('c')]);
      expect(service.queueRevision, 1);

      await service.seekToQueueIndex(1);
      await service.next();
      await service.previous();
      expect(service.queueRevision, 1);

      await service.updateQueueItem(1, _song('b').copyWith(imageUrl: 'art'));
      expect(service.queueRevision, 2);

      await service.moveQueueItem(0, 2);
      expect(service.queueRevision, 3);

      await service.insertQueueItem(1, _song('inserted'));
      expect(service.queueRevision, 4);

      await service.removeQueueItem(1);
      expect(service.queueRevision, 5);

      await service.clearQueue();
      expect(service.queueRevision, 6);

      await service.clearQueue();
      expect(service.queueRevision, 6);
    });

    test('resolving a queued source advances its metadata revision', () async {
      final unresolved = BrutalSong(
        id: 'remote',
        title: 'Remote',
        artist: 'Artist',
        album: 'Album',
        duration: const Duration(minutes: 3),
        uri: 'catalog:remote',
        data: '',
        artworkId: 0,
        fileExtension: 'mp3',
      );
      service.sourceResolver = (_) async => _song('remote');

      await service.loadQueue([unresolved]);

      expect(service.queueRevision, 2);
      expect(service.queue.single.data, startsWith('https://'));
    });

    test(
      'a failed valid-looking stream is refreshed once before surfacing an error',
      () async {
        final expired = _songAt(
          'remote',
          'https://cdn.example.com/remote.mp3?token=expired',
        );
        final refreshed = _songAt(
          'remote',
          'https://cdn.example.com/remote.mp3?token=fresh',
        );
        deck.failingSources.add(Uri.parse(expired.data));
        var resolverCalls = 0;
        service.sourceResolver = (_) async {
          resolverCalls++;
          return refreshed;
        };
        final errors = <MusicPlaybackException>[];
        final subscription = service.playbackErrorStream.listen(errors.add);
        addTearDown(subscription.cancel);

        await service.playQueue(<BrutalSong>[expired]);

        expect(resolverCalls, 1);
        expect(deck.sourceCalls, <Uri>[
          Uri.parse(expired.data),
          Uri.parse(refreshed.data),
        ]);
        expect(service.queue.single.data, refreshed.data);
        expect(service.isPlaying, isTrue);
        expect(errors, isEmpty);

        deck.emitError(StateError('fresh stream decoder failed'));
        await _flushEvents(6);

        expect(
          resolverCalls,
          1,
          reason: 'the refreshed source must not enter an unbounded retry loop',
        );
        expect(errors, hasLength(1));
        expect(service.isPlaying, isFalse);
      },
    );

    test(
      'an active stream error refreshes and resumes the same song',
      () async {
        final original = _songAt(
          'remote',
          'https://cdn.example.com/remote.mp3?token=original',
        );
        final refreshed = _songAt(
          'remote',
          'https://cdn.example.com/remote.mp3?token=refreshed',
        );
        var resolverCalls = 0;
        service.sourceResolver = (_) async {
          resolverCalls++;
          return refreshed;
        };
        final errors = <MusicPlaybackException>[];
        final subscription = service.playbackErrorStream.listen(errors.add);
        addTearDown(subscription.cancel);
        await service.playQueue(<BrutalSong>[original]);

        deck.emitError(StateError('signed URL expired'));
        await _flushEvents(6);

        expect(resolverCalls, 1);
        expect(deck.sourceCalls, <Uri>[
          Uri.parse(original.data),
          Uri.parse(refreshed.data),
        ]);
        expect(service.currentQueueIndex, 0);
        expect(service.queue.single.data, refreshed.data);
        expect(service.isPlaying, isTrue);
        expect(errors, isEmpty);
      },
    );

    test(
      'inserting before the current item preserves the current song',
      () async {
        final songs = [_song('a'), _song('b'), _song('c')];
        await service.loadQueue(songs, initialIndex: 2);

        await service.insertQueueItem(0, _song('new'));

        expect(service.queue[service.currentQueueIndex!].id, 'c');
        expect(service.currentQueueIndex, 3);
      },
    );

    test('previous while paused seeks without starting playback', () async {
      await service.loadQueue([_song('a'), _song('b')], initialIndex: 1);
      deck.positionValue = const Duration(seconds: 8);
      final playsBefore = deck.playCalls;

      await service.previous();

      expect(deck.positionValue, Duration.zero);
      expect(deck.playCalls, playsBefore);
      expect(service.isPlaying, isFalse);
    });

    test(
      'previous wraps from the first item when repeat-all is active',
      () async {
        await service.playQueue([_song('a'), _song('b'), _song('c')]);
        await service.cycleRepeat();
        deck.positionValue = Duration.zero;

        await service.previous();

        expect(service.currentQueueIndex, 2);
        expect(deck.sourceCalls.last.pathSegments.last, 'c.mp3');
        expect(service.isPlaying, isTrue);
      },
    );

    test('failed sources are skipped once without recursing forever', () async {
      final errors = <MusicPlaybackException>[];
      final subscription = service.playbackErrorStream.listen(errors.add);
      addTearDown(subscription.cancel);
      deck.failEverySource = true;

      await service.playQueue([_song('bad-a'), _song('bad-b')]);

      expect(deck.sourceCalls, hasLength(2));
      expect(errors, hasLength(2));
      expect(service.isPlaying, isFalse);
    });

    test(
      'adding to an empty queue loads the item without auto-playing',
      () async {
        await service.addQueueItem(_song('queued'));

        expect(service.queue.single.id, 'queued');
        expect(service.isPlaying, isFalse);
        expect(deck.playCalls, 0);
      },
    );

    test('raw Windows paths are handed to the deck as file URIs', () async {
      await service.loadQueue([
        BrutalSong.fromFilePath(r'C:\Music\Album\track.flac'),
      ]);

      expect(deck.sourceCalls.single.scheme, 'file');
      expect(deck.sourceCalls.single.path, contains('track.flac'));
    });

    test('explicit play and pause requests are idempotent', () async {
      await service.loadQueue([_song('a')]);
      final pausesAfterLoad = deck.pauseCalls;

      await service.play();
      await service.play();

      expect(deck.playCalls, 1);
      expect(service.isPlaying, isTrue);

      await service.pause();
      await service.pause();

      expect(deck.pauseCalls, pausesAfterLoad + 1);
      expect(service.isPlaying, isFalse);
    });

    test('actual deck playing notifications update service state', () async {
      await service.playQueue([_song('a')]);
      expect(service.isPlaying, isTrue);

      deck.emitPlaying(false);
      await _flushEvents();

      expect(service.isPlaying, isFalse);
    });

    test('pause wins when an autoplay source load completes late', () async {
      final sourceStarted = Completer<void>();
      final sourceGate = Completer<void>();
      deck
        ..sourceStarted = sourceStarted
        ..sourceGate = sourceGate;

      final loading = service.playQueue([_song('slow')]);
      await sourceStarted.future;
      final pausing = service.pause();

      sourceGate.complete();
      await Future.wait([loading, pausing]);

      expect(deck.playCalls, 0);
      expect(deck.pauseCalls, 1);
      expect(service.isPlaying, isFalse);
    });

    test('play wins when a paused source load completes late', () async {
      final sourceStarted = Completer<void>();
      final sourceGate = Completer<void>();
      deck
        ..sourceStarted = sourceStarted
        ..sourceGate = sourceGate;

      final loading = service.loadQueue([_song('slow')]);
      await sourceStarted.future;
      final playing = service.play();

      sourceGate.complete();
      await Future.wait([loading, playing]);

      expect(deck.playCalls, 1);
      expect(service.isPlaying, isTrue);
    });

    test(
      'stop during source load remains stopped after load finishes',
      () async {
        final sourceStarted = Completer<void>();
        final sourceGate = Completer<void>();
        deck
          ..sourceStarted = sourceStarted
          ..sourceGate = sourceGate;

        final loading = service.playQueue([_song('slow')]);
        await sourceStarted.future;
        final stopping = service.stop();

        sourceGate.complete();
        await Future.wait([loading, stopping]);
        await _flushEvents();

        expect(deck.playCalls, 0);
        expect(deck.stopCalls, 1);
        expect(deck.processingState, ProcessingState.idle);
        expect(service.isPlaying, isFalse);
        expect(service.isStopped, isTrue);
      },
    );

    test('concurrent clear then load preserves the newer queue', () async {
      final active = FakeMusicDeck();
      final standby = FakeMusicDeck();
      final concurrentService = MusicService(
        deck: active,
        crossfadeDeck: standby,
        sessionInitializer: () async {},
      );
      addTearDown(concurrentService.dispose);
      await concurrentService.setCrossfadeDuration(const Duration(seconds: 3));
      await concurrentService.loadQueue([_song('old')]);

      final stopStarted = Completer<void>();
      final stopGate = Completer<void>();
      standby
        ..stopStarted = stopStarted
        ..stopGate = stopGate;

      final clearing = concurrentService.clearQueue();
      await stopStarted.future;
      final loading = concurrentService.loadQueue([
        _song('new-a'),
        _song('new-b'),
      ]);

      stopGate.complete();
      await Future.wait([clearing, loading]);

      expect(concurrentService.queue.map((song) => song.id), [
        'new-a',
        'new-b',
      ]);
      expect(concurrentService.currentQueueIndex, 0);
      expect(active.sourceCalls.last.pathSegments.last, 'new-a.mp3');
    });

    test('concurrent next commands advance two distinct tracks', () async {
      await service.loadQueue([_song('a'), _song('b'), _song('c')]);

      await Future.wait([service.next(), service.next()]);

      expect(service.currentQueueIndex, 2);
      expect(deck.sourceCalls.last.pathSegments.last, 'c.mp3');
    });

    test(
      'stale queue occurrence selections never play a shifted item',
      () async {
        await service.loadQueue([_song('a'), _song('b')]);
        final publishedRevision = service.queueRevision;

        await service.insertQueueItem(0, _song('inserted'));
        final played = await service.playQueueOccurrence(
          expectedQueueRevision: publishedRevision,
          index: 1,
          expectedSongId: 'b',
        );

        expect(played, isFalse);
        expect(service.queue[service.currentQueueIndex!].id, 'a');
        expect(deck.sourceCalls.last.pathSegments.last, 'a.mp3');
      },
    );

    test('stale occurrence edits cannot remove or move shifted rows', () async {
      await service.loadQueue([_song('a'), _song('b'), _song('c')]);
      final staleRevision = service.queueRevision;

      await service.insertQueueItem(0, _song('inserted'));
      final removed = await service.removeQueueOccurrence(
        expectedQueueRevision: staleRevision,
        index: 1,
        expectedSongId: 'b',
      );
      final moved = await service.moveQueueOccurrence(
        expectedQueueRevision: staleRevision,
        oldIndex: 1,
        newIndex: 3,
        expectedSongId: 'b',
      );

      expect(removed, isFalse);
      expect(moved, isFalse);
      expect(service.queue.map((song) => song.id), ['inserted', 'a', 'b', 'c']);

      final currentRevision = service.queueRevision;
      expect(
        await service.moveQueueOccurrence(
          expectedQueueRevision: currentRevision,
          oldIndex: 2,
          newIndex: 1,
          expectedSongId: 'b',
        ),
        isTrue,
      );
      expect(service.queue.map((song) => song.id), ['inserted', 'b', 'a', 'c']);
    });

    test('runtime errors clear playing state for the active source', () async {
      final errors = <MusicPlaybackException>[];
      final subscription = service.playbackErrorStream.listen(errors.add);
      addTearDown(subscription.cancel);
      await service.playQueue([_song('a')]);

      final decoderError = StateError('decoder failed');
      deck
        ..emitError(decoderError)
        ..emitError(decoderError);
      await _flushEvents();

      expect(service.isPlaying, isFalse);
      expect(errors, hasLength(1));
      expect(errors.single.song?.id, 'a');
      expect(deck.stopCalls, 1);
      expect(deck.processingState, ProcessingState.idle);

      await service.play();

      expect(service.isPlaying, isTrue);
    });

    test('active-source completion advances and keeps playing', () async {
      await service.playQueue([_song('a'), _song('b')]);

      deck.emitProcessing(ProcessingState.completed);
      await _flushEvents();

      expect(service.currentQueueIndex, 1);
      expect(deck.sourceCalls, hasLength(2));
      expect(service.isPlaying, isTrue);
    });

    test(
      'callbacks queued for an old source cannot affect a new source',
      () async {
        final errors = <MusicPlaybackException>[];
        final subscription = service.playbackErrorStream.listen(errors.add);
        addTearDown(subscription.cancel);
        await service.playQueue([_song('a'), _song('b'), _song('c')]);

        final transition = service.seekToQueueIndex(1);
        deck.emitError(StateError('late old-source error'));
        deck.emitProcessing(ProcessingState.completed);
        await transition;
        await _flushEvents();

        expect(service.currentQueueIndex, 1);
        expect(service.isPlaying, isTrue);
        expect(errors, isEmpty);
      },
    );

    test('background stop publishes and preserves an idle state', () async {
      await service.playQueue([_song('a')]);
      final handler = BackgroundMusicHandler(musicService: service);

      await handler.stop();
      await _flushEvents();

      expect(deck.stopCalls, 1);
      expect(handler.playbackState.value.playing, isFalse);
      expect(
        handler.playbackState.value.processingState,
        AudioProcessingState.idle,
      );
    });

    test('Flutter mode changes update the background playback state', () async {
      await service.loadQueue([_song('a'), _song('b')]);
      final handler = BackgroundMusicHandler(musicService: service);

      await service.setShuffle(true);
      await service.cycleRepeat();
      await _flushEvents();

      expect(
        handler.playbackState.value.shuffleMode,
        AudioServiceShuffleMode.all,
      );
      expect(
        handler.playbackState.value.repeatMode,
        AudioServiceRepeatMode.all,
      );
    });
  });

  group('MusicService seamless transitions', () {
    test('native sequence preloads the ordered queue once', () async {
      final deck = FakeSequenceMusicDeck();
      final service = MusicService(deck: deck, sessionInitializer: () async {});
      addTearDown(service.dispose);

      await service.playQueue([_song('a'), _song('b'), _song('c')]);

      expect(deck.sequenceCalls, hasLength(1));
      expect(deck.sequenceCalls.single.map((uri) => uri.pathSegments.last), [
        'a.mp3',
        'b.mp3',
        'c.mp3',
      ]);
      expect(deck.sourceCalls, isEmpty);
      expect(service.isNativeGaplessActive, isTrue);
      expect(service.seamlessPlaybackState.nativeGaplessActive, isTrue);
    });

    test('a resolver does not disable gapless for valid stream URLs', () async {
      final deck = FakeSequenceMusicDeck();
      final service = MusicService(deck: deck, sessionInitializer: () async {});
      addTearDown(service.dispose);
      var resolverCalls = 0;
      service.sourceResolver = (song) async {
        resolverCalls++;
        return song;
      };

      await service.playQueue(<BrutalSong>[_song('a'), _song('b')]);

      expect(resolverCalls, 0);
      expect(deck.sequenceCalls, hasLength(1));
      expect(deck.sourceCalls, isEmpty);
      expect(service.isNativeGaplessActive, isTrue);
    });

    test(
      'native index transition advances without a Dart source load',
      () async {
        final deck = FakeSequenceMusicDeck();
        final service = MusicService(
          deck: deck,
          sessionInitializer: () async {},
        );
        addTearDown(service.dispose);
        await service.playQueue([_song('a'), _song('b')]);

        deck.emitSequenceIndex(1);
        await _flushEvents(4);

        expect(service.currentQueueIndex, 1);
        expect(service.queue[service.currentQueueIndex!].id, 'b');
        expect(deck.sequenceCalls, hasLength(1));
        expect(deck.sourceCalls, isEmpty);
        expect(service.isPlaying, isTrue);
      },
    );

    test('mid-install native index uses only the new mapping', () async {
      final deck = FakeSequenceMusicDeck();
      final service = MusicService(deck: deck, sessionInitializer: () async {});
      addTearDown(service.dispose);
      await service.playQueue([_song('a'), _song('b'), _song('c')]);
      deck.emitSequenceIndex(1);
      await _flushEvents(4);
      expect(service.queue[service.currentQueueIndex!].id, 'b');

      final installStarted = Completer<void>();
      final installGate = Completer<void>();
      deck
        ..sequenceStarted = installStarted
        ..sequenceGate = installGate
        ..emitSequenceIndexBeforeGate = true;
      final insertion = service.insertQueueItem(0, _song('x'));
      await installStarted.future;
      await _flushEvents(4);

      expect(service.currentQueueIndex, 2);
      expect(service.queue[service.currentQueueIndex!].id, 'b');

      installGate.complete();
      await insertion;
      deck.emitSequenceIndex(3);
      await _flushEvents(4);

      expect(service.currentQueueIndex, 3);
      expect(service.queue[service.currentQueueIndex!].id, 'c');
    });

    test('native later-source errors skip once or stop safely', () async {
      final deck = FakeSequenceMusicDeck();
      final service = MusicService(deck: deck, sessionInitializer: () async {});
      addTearDown(service.dispose);
      final errors = <MusicPlaybackException>[];
      final subscription = service.playbackErrorStream.listen(errors.add);
      addTearDown(subscription.cancel);
      await service.playQueue([_song('a'), _song('b'), _song('c')]);
      deck.emitSequenceIndex(1);
      await _flushEvents(4);

      deck.emitError(StateError('b decoder failed'));
      await _flushEvents(8);

      expect(errors, hasLength(1));
      expect(errors.single.song?.id, 'b');
      expect(service.currentQueueIndex, 2);
      expect(service.isPlaying, isTrue);
      expect(deck.sequenceCalls, hasLength(2));

      deck.emitError(StateError('c decoder failed'));
      await _flushEvents(8);

      expect(errors, hasLength(2));
      expect(errors.last.song?.id, 'c');
      expect(service.currentQueueIndex, 2);
      expect(service.isStopped, isTrue);
      expect(deck.stopCalls, greaterThan(0));
    });

    test(
      'mutable native queue appends and seeks without full reloads',
      () async {
        final deck = FakeMutableSequenceMusicDeck();
        final service = MusicService(
          deck: deck,
          sessionInitializer: () async {},
        );
        addTearDown(service.dispose);
        await service.playQueue([_song('a'), _song('b')]);

        await service.addQueueItem(_song('c'));
        await service.addQueueItem(_song('d'));

        expect(deck.sequenceCalls, hasLength(1));
        expect(deck.insertSequenceCalls, hasLength(2));
        expect(deck.sequenceValue.map((uri) => uri.pathSegments.last), [
          'a.mp3',
          'b.mp3',
          'c.mp3',
          'd.mp3',
        ]);

        await service.seekToQueueIndex(2);

        expect(deck.seekSequenceCalls, [2]);
        expect(deck.sequenceCalls, hasLength(1));
        expect(service.currentQueueIndex, 2);
        expect(service.queue[service.currentQueueIndex!].id, 'c');
      },
    );

    test(
      'native mutation reconciles an index shift at the edit boundary',
      () async {
        final deck = FakeMutableSequenceMusicDeck();
        final service = MusicService(
          deck: deck,
          sessionInitializer: () async {},
        );
        addTearDown(service.dispose);
        await service.playQueue([
          _song('a'),
          _song('b'),
          _song('c'),
        ], initialIndex: 1);

        await service.insertQueueItem(0, _song('x'));
        await _flushEvents(5);

        expect(deck.sequenceIndex, 2);
        expect(service.currentQueueIndex, 2);
        expect(service.queue[service.currentQueueIndex!].id, 'b');
        expect(deck.sequenceValue.map((uri) => uri.pathSegments.last), [
          'x.mp3',
          'a.mp3',
          'b.mp3',
          'c.mp3',
        ]);
      },
    );

    test('rapid shuffled edits commit native mappings in call order', () async {
      final deck = FakeMutableSequenceMusicDeck();
      final service = MusicService(deck: deck, sessionInitializer: () async {});
      addTearDown(service.dispose);
      await service.playQueue([_song('a'), _song('b'), _song('c'), _song('d')]);
      await service.setShuffle(true);

      final insertStarted = Completer<void>();
      final insertGate = Completer<void>();
      deck
        ..insertMutationStarted = insertStarted
        ..insertMutationGate = insertGate;
      final insertion = service.insertQueueItem(0, _song('x'));
      await insertStarted.future;
      final removal = service.removeQueueItem(0);
      await _flushEvents(4);

      expect(deck.removeSequenceCalls, isEmpty);
      insertGate.complete();
      await Future.wait([insertion, removal]);

      expect(service.queue.map((song) => song.id), ['a', 'b', 'c', 'd']);
      expect(service.queue[service.currentQueueIndex!].id, 'a');
      expect(deck.removeSequenceCalls.single, greaterThan(0));
      expect(deck.sequenceValue.map((uri) => uri.pathSegments.last).toSet(), {
        'a.mp3',
        'b.mp3',
        'c.mp3',
        'd.mp3',
      });
    });

    test(
      'native sequence stays aligned through queue and mode changes',
      () async {
        final deck = FakeSequenceMusicDeck();
        final service = MusicService(
          deck: deck,
          sessionInitializer: () async {},
        );
        addTearDown(service.dispose);
        await service.playQueue([_song('a'), _song('b'), _song('c')]);

        await service.insertQueueItem(1, _song('inserted'));
        expect(deck.sequenceCalls.last.map((uri) => uri.pathSegments.last), [
          'a.mp3',
          'inserted.mp3',
          'b.mp3',
          'c.mp3',
        ]);

        await service.setShuffle(true);
        final shuffled = deck.sequenceCalls.last;
        expect(shuffled.first.pathSegments.last, 'a.mp3');
        expect(shuffled.map((uri) => uri.pathSegments.last).toSet(), {
          'a.mp3',
          'inserted.mp3',
          'b.mp3',
          'c.mp3',
        });

        deck.emitSequenceIndex(1);
        await _flushEvents(4);
        final transitionedId = shuffled[1].pathSegments.last.replaceAll(
          '.mp3',
          '',
        );
        expect(service.queue[service.currentQueueIndex!].id, transitionedId);

        await service.cycleRepeat();
        expect(service.repeatMode, RepeatMode.all);
        expect(deck.loopModeCalls.last, LoopMode.all);
      },
    );

    test(
      'native shuffle builds a fresh ordered sequence on repeat wrap',
      () async {
        final deck = FakeSequenceMusicDeck();
        final service = MusicService(
          deck: deck,
          sessionInitializer: () async {},
        );
        addTearDown(service.dispose);
        await service.playQueue([
          _song('a'),
          _song('b'),
          _song('c'),
          _song('d'),
        ]);
        await service.setShuffle(true);
        await service.cycleRepeat();
        final lap = List<Uri>.of(deck.sequenceValue);

        for (var index = 1; index < lap.length; index++) {
          deck.emitSequenceIndex(index);
          await _flushEvents(4);
        }
        final installsBeforeWrap = deck.sequenceCalls.length;
        deck.emitSequenceIndex(0);
        await _flushEvents(12);

        expect(deck.sequenceCalls.length, installsBeforeWrap + 1);
        expect(
          deck.sequenceValue.first.pathSegments.last,
          lap.first.pathSegments.last,
        );
        expect(deck.sequenceValue.toSet(), lap.toSet());
        expect(deck.loopModeCalls.last, LoopMode.all);
      },
    );

    test('crossfade preloads, overlaps, and restores deck volumes', () async {
      final active = FakeMusicDeck()
        ..durationValue = const Duration(seconds: 10);
      final standby = FakeMusicDeck()
        ..durationValue = const Duration(seconds: 10);
      final service = MusicService(
        deck: active,
        crossfadeDeck: standby,
        sessionInitializer: () async {},
      );
      addTearDown(service.dispose);

      await service.setCrossfadeDuration(const Duration(seconds: 3));
      await service.playQueue([_song('a'), _song('b'), _song('c')]);
      await _flushEvents(4);

      expect(service.preloadedQueueIndex, 1);
      expect(standby.sourceCalls.last.pathSegments.last, 'b.mp3');

      active.emitPosition(const Duration(seconds: 8));
      await _flushEvents(6);

      expect(active.playing, isTrue);
      expect(standby.playing, isTrue);
      expect(active.volumeValue, closeTo(2 / 3, 0.02));
      expect(standby.volumeValue, closeTo(1 / 3, 0.02));
      expect(service.seamlessPlaybackState.crossfadeInProgress, isTrue);

      final volumeCallsBeforeTimer = active.volumeCalls.length;
      active.positionValue = const Duration(seconds: 9);
      await Future<void>.delayed(const Duration(milliseconds: 130));

      expect(active.volumeValue, closeTo(1 / 3, 0.02));
      expect(standby.volumeValue, closeTo(2 / 3, 0.02));
      expect(active.volumeCalls.length, greaterThan(volumeCallsBeforeTimer));
      expect(
        active.volumeCalls.length - volumeCallsBeforeTimer,
        lessThanOrEqualTo(5),
      );

      active.emitPosition(const Duration(seconds: 10));
      await _flushEvents(8);

      expect(service.currentQueueIndex, 1);
      expect(service.isPlaying, isTrue);
      expect(standby.volumeValue, 1);
      expect(active.volumeValue, 0);
      expect(active.stopCalls, greaterThan(0));
      expect(service.seamlessPlaybackState.crossfadeInProgress, isFalse);
    });

    test(
      'crossfade overlap cannot consume an entire short next track',
      () async {
        final active = FakeMusicDeck()
          ..durationValue = const Duration(seconds: 20);
        final standby = FakeMusicDeck()
          ..durationValue = const Duration(seconds: 3);
        final service = MusicService(
          deck: active,
          crossfadeDeck: standby,
          sessionInitializer: () async {},
        );
        addTearDown(service.dispose);

        await service.setCrossfadeDuration(const Duration(seconds: 8));
        await service.playQueue([_song('long'), _song('short')]);
        await _flushEvents(4);

        active.emitPosition(const Duration(seconds: 13));
        await _flushEvents(4);
        expect(standby.playCalls, 0);
        expect(service.seamlessPlaybackState.crossfadeInProgress, isFalse);

        active.emitPosition(const Duration(milliseconds: 18_600));
        await _flushEvents(6);
        expect(standby.playCalls, 1);
        expect(service.seamlessPlaybackState.crossfadeInProgress, isTrue);
      },
    );

    test('crossfade duration clamps and publishes observable state', () async {
      final active = FakeMusicDeck();
      final standby = FakeMusicDeck();
      final service = MusicService(
        deck: active,
        crossfadeDeck: standby,
        sessionInitializer: () async {},
      );
      addTearDown(service.dispose);
      final states = <SeamlessPlaybackState>[];
      final subscription = service.seamlessPlaybackStateStream.listen(
        states.add,
      );
      addTearDown(subscription.cancel);

      await service.setCrossfadeDuration(const Duration(seconds: 1));
      await service.setCrossfadeDuration(const Duration(seconds: 20));
      await service.setCrossfadeDuration(Duration.zero);
      await _flushEvents();

      expect(states.map((state) => state.crossfadeDuration), [
        const Duration(seconds: 2),
        const Duration(seconds: 8),
        Duration.zero,
      ]);
      expect(states.every((state) => state.crossfadeAvailable), isTrue);
      expect(service.crossfadeDuration, Duration.zero);
    });

    test(
      'crossfade failure restores the active deck and reports once',
      () async {
        final active = FakeMusicDeck()
          ..durationValue = const Duration(seconds: 10);
        final standby = FakeMusicDeck()
          ..durationValue = const Duration(seconds: 10)
          ..playError = StateError('standby decoder failed');
        final service = MusicService(
          deck: active,
          crossfadeDeck: standby,
          sessionInitializer: () async {},
        );
        addTearDown(service.dispose);
        final errors = <MusicPlaybackException>[];
        final subscription = service.playbackErrorStream.listen(errors.add);
        addTearDown(subscription.cancel);
        await service.setCrossfadeDuration(const Duration(seconds: 3));
        await service.playQueue([_song('a'), _song('b')]);
        await _flushEvents(4);

        active.emitPosition(const Duration(seconds: 8));
        await _flushEvents(8);

        expect(service.currentQueueIndex, 0);
        expect(service.isPlaying, isTrue);
        expect(service.seamlessPlaybackState.crossfadeInProgress, isFalse);
        expect(active.volumeValue, 1);
        expect(standby.volumeValue, 0);
        expect(errors, hasLength(1));
        expect(errors.single.song?.id, 'b');
      },
    );

    test('standby error stream invalidates a prepared crossfade', () async {
      final active = FakeMusicDeck();
      final standby = FakeMusicDeck();
      final service = MusicService(
        deck: active,
        crossfadeDeck: standby,
        sessionInitializer: () async {},
      );
      addTearDown(service.dispose);
      final errors = <MusicPlaybackException>[];
      final subscription = service.playbackErrorStream.listen(errors.add);
      addTearDown(subscription.cancel);
      await service.setCrossfadeDuration(const Duration(seconds: 3));
      await service.playQueue([_song('a'), _song('b')]);
      await _flushEvents(4);
      expect(service.preloadedQueueIndex, 1);

      standby.emitError(StateError('standby stream failed'));
      await _flushEvents(8);

      expect(service.preloadedQueueIndex, isNull);
      expect(service.currentQueueIndex, 0);
      expect(service.isPlaying, isTrue);
      expect(errors, hasLength(1));
      expect(errors.single.song?.id, 'b');
      expect(standby.stopCalls, greaterThan(0));
    });

    test('outgoing error aborts an in-progress crossfade coherently', () async {
      final active = FakeMusicDeck()
        ..durationValue = const Duration(seconds: 10);
      final standby = FakeMusicDeck()
        ..durationValue = const Duration(seconds: 10);
      final service = MusicService(
        deck: active,
        crossfadeDeck: standby,
        sessionInitializer: () async {},
      );
      addTearDown(service.dispose);
      final errors = <MusicPlaybackException>[];
      final subscription = service.playbackErrorStream.listen(errors.add);
      addTearDown(subscription.cancel);
      await service.setCrossfadeDuration(const Duration(seconds: 3));
      await service.playQueue([_song('a'), _song('b')]);
      await _flushEvents(4);
      active.emitPosition(const Duration(seconds: 8));
      await _flushEvents(5);
      expect(service.seamlessPlaybackState.crossfadeInProgress, isTrue);

      active.emitError(StateError('outgoing decoder failed'));
      await _flushEvents(10);

      expect(service.currentQueueIndex, 0);
      expect(service.seamlessPlaybackState.crossfadeInProgress, isFalse);
      expect(service.isPlaying, isFalse);
      expect(active.volumeValue, 1);
      expect(standby.volumeValue, 0);
      expect(standby.playing, isFalse);
      expect(errors, hasLength(1));
      expect(errors.single.song?.id, 'a');
    });

    test('newer play wins while pause or stop resets standby', () async {
      for (final stopInsteadOfPause in [false, true]) {
        final active = FakeMusicDeck();
        final standby = FakeMusicDeck();
        final service = MusicService(
          deck: active,
          crossfadeDeck: standby,
          sessionInitializer: () async {},
        );
        await service.setCrossfadeDuration(const Duration(seconds: 3));
        await service.playQueue([_song('a'), _song('b')]);
        await _flushEvents(4);

        final stopStarted = Completer<void>();
        final stopGate = Completer<void>();
        standby
          ..stopStarted = stopStarted
          ..stopGate = stopGate;
        final olderCommand = stopInsteadOfPause
            ? service.stop()
            : service.pause();
        await stopStarted.future;
        final newerPlay = service.play();
        stopGate.complete();
        await Future.wait([olderCommand, newerPlay]);
        await _flushEvents(6);

        expect(service.isPlaying, isTrue);
        expect(service.isStopped, isFalse);
        expect(active.playing, isTrue);
        await service.dispose();
      }
    });

    test('stale crossfade finish cannot overwrite a newer queue', () async {
      final active = FakeMusicDeck()
        ..durationValue = const Duration(seconds: 10);
      final standby = FakeMusicDeck()
        ..durationValue = const Duration(seconds: 10);
      final service = MusicService(
        deck: active,
        crossfadeDeck: standby,
        sessionInitializer: () async {},
      );
      addTearDown(service.dispose);
      await service.setCrossfadeDuration(const Duration(seconds: 3));
      await service.playQueue([_song('a'), _song('b')]);
      await _flushEvents(4);
      active.emitPosition(const Duration(seconds: 8));
      await _flushEvents(5);

      final cancelStarted = Completer<void>();
      final cancelGate = Completer<void>();
      active
        ..positionCancelStarted = cancelStarted
        ..positionCancelGate = cancelGate;
      active.emitPosition(const Duration(seconds: 10));
      await cancelStarted.future;

      await service.playQueue([_song('x'), _song('y')]);
      cancelGate.complete();
      await _flushEvents(10);

      expect(service.queue.map((song) => song.id), ['x', 'y']);
      expect(service.currentQueueIndex, 0);
      expect(active.sourceCalls.last.pathSegments.last, 'x.mp3');
      expect(service.seamlessPlaybackState.crossfadeInProgress, isFalse);
    });

    test(
      'crossfade switch cancellation failure is caught and recoverable',
      () async {
        final active = FakeMusicDeck()
          ..durationValue = const Duration(seconds: 10);
        final standby = FakeMusicDeck()
          ..durationValue = const Duration(seconds: 10);
        final service = MusicService(
          deck: active,
          crossfadeDeck: standby,
          sessionInitializer: () async {},
        );
        addTearDown(service.dispose);
        final errors = <MusicPlaybackException>[];
        final subscription = service.playbackErrorStream.listen(errors.add);
        addTearDown(subscription.cancel);
        await service.setCrossfadeDuration(const Duration(seconds: 3));
        await service.playQueue([_song('a'), _song('b')]);
        await _flushEvents(4);
        active.emitPosition(const Duration(seconds: 8));
        await _flushEvents(5);
        active.positionCancelError = StateError('cancel failed');

        active.emitPosition(const Duration(seconds: 10));
        await _flushEvents(12);
        active.positionCancelError = null;

        expect(service.currentQueueIndex, 0);
        expect(service.seamlessPlaybackState.crossfadeInProgress, isFalse);
        expect(active.volumeValue, 1);
        expect(standby.playing, isFalse);
        expect(errors, hasLength(1));

        await service.seek(const Duration(seconds: 1));
        expect(active.position, const Duration(seconds: 1));
      },
    );

    test('stop-after-current consumes itself without advancing', () async {
      final deck = FakeSequenceMusicDeck();
      final service = MusicService(deck: deck, sessionInitializer: () async {});
      addTearDown(service.dispose);
      await service.playQueue([_song('a'), _song('b')]);

      await service.setStopAfterCurrent(true);
      expect(deck.sequenceCalls.last, hasLength(1));
      expect(service.stopAfterCurrent, isTrue);

      deck.emitProcessing(ProcessingState.completed);
      await _flushEvents(5);

      expect(service.currentQueueIndex, 0);
      expect(service.stopAfterCurrent, isFalse);
      expect(service.isStopped, isTrue);
      expect(deck.stopCalls, greaterThan(0));
      expect(deck.sequenceCalls, hasLength(2));
    });

    test(
      'one-song repeat mode is restored after stop-after is consumed',
      () async {
        for (final targetMode in [RepeatMode.all, RepeatMode.one]) {
          final deck = FakeSequenceMusicDeck();
          final service = MusicService(
            deck: deck,
            sessionInitializer: () async {},
          );
          await service.playQueue([_song('a')]);
          await service.cycleRepeat();
          if (targetMode == RepeatMode.one) await service.cycleRepeat();
          await service.setStopAfterCurrent(true);

          deck.emitProcessing(ProcessingState.completed);
          await _flushEvents(6);
          await service.play();

          expect(service.repeatMode, targetMode);
          expect(
            deck.loopModeCalls.last,
            targetMode == RepeatMode.one ? LoopMode.one : LoopMode.all,
          );
          expect(service.isNativeGaplessActive, isTrue);
          expect(service.isPlaying, isTrue);
          await service.dispose();
        }
      },
    );

    test('queue edits keep a stop-after native sequence narrowed', () async {
      final deck = FakeMutableSequenceMusicDeck();
      final service = MusicService(deck: deck, sessionInitializer: () async {});
      addTearDown(service.dispose);
      await service.playQueue([_song('a'), _song('b')]);
      await service.setStopAfterCurrent(true);
      expect(deck.sequenceValue, hasLength(1));

      await service.insertQueueItem(1, _song('inserted'));

      expect(deck.insertSequenceCalls, isEmpty);
      expect(deck.sequenceValue, hasLength(1));
      expect(service.stopAfterCurrent, isTrue);

      deck.emitProcessing(ProcessingState.completed);
      await _flushEvents(6);

      expect(service.currentQueueIndex, 0);
      expect(service.stopAfterCurrent, isFalse);
      expect(service.isStopped, isTrue);
    });

    test('a newer queue supersedes a stale native sequence preload', () async {
      final deck = FakeSequenceMusicDeck();
      final sequenceStarted = Completer<void>();
      final sequenceGate = Completer<void>();
      deck
        ..sequenceStarted = sequenceStarted
        ..sequenceGate = sequenceGate;
      final service = MusicService(deck: deck, sessionInitializer: () async {});
      addTearDown(service.dispose);

      final first = service.playQueue([_song('old-a'), _song('old-b')]);
      await sequenceStarted.future;
      final latest = service.playQueue([_song('new-a'), _song('new-b')]);
      sequenceGate.complete();
      await Future.wait([first, latest]);

      expect(deck.sequenceCalls, hasLength(2));
      expect(deck.sequenceCalls.last.map((uri) => uri.pathSegments.last), [
        'new-a.mp3',
        'new-b.mp3',
      ]);
      expect(service.queue.map((song) => song.id), ['new-a', 'new-b']);
      expect(service.currentQueueIndex, 0);
    });

    test('queue change invalidates a stale crossfade preload', () async {
      final active = FakeMusicDeck();
      final standby = FakeMusicDeck();
      final preloadStarted = Completer<void>();
      final preloadGate = Completer<void>();
      standby
        ..sourceStarted = preloadStarted
        ..sourceGate = preloadGate;
      final service = MusicService(
        deck: active,
        crossfadeDeck: standby,
        sessionInitializer: () async {},
      );
      addTearDown(service.dispose);
      await service.setCrossfadeDuration(const Duration(seconds: 3));

      final loading = service.playQueue([_song('a'), _song('b'), _song('c')]);
      await loading;
      await preloadStarted.future;
      var advanced = false;
      final advancing = service.next().then((_) => advanced = true);
      await _flushEvents(6);

      expect(advanced, isTrue);
      expect(service.currentQueueIndex, 1);
      preloadGate.complete();
      await advancing;
      await _flushEvents(5);

      expect(service.currentQueueIndex, 1);
      expect(service.preloadedQueueIndex, 2);
      expect(standby.sourceCalls.last.pathSegments.last, 'c.mp3');
    });

    test(
      'dispose cancels a stuck preload and disposes both decks once',
      () async {
        final active = FakeMusicDeck();
        final standby = FakeMusicDeck();
        final preloadStarted = Completer<void>();
        final preloadGate = Completer<void>();
        standby
          ..sourceStarted = preloadStarted
          ..sourceGate = preloadGate;
        final service = MusicService(
          deck: active,
          crossfadeDeck: standby,
          sessionInitializer: () async {},
        );
        await service.setCrossfadeDuration(const Duration(seconds: 3));
        await service.playQueue([_song('a'), _song('b')]);
        await preloadStarted.future;

        var disposed = false;
        final disposal = service.dispose().then((_) => disposed = true);
        await _flushEvents(4);
        final disposedBeforePreloadFinished = disposed;

        preloadGate.complete();
        await disposal;

        expect(active.disposeCalls, 1);
        expect(standby.disposeCalls, 1);
        expect(disposedBeforePreloadFinished, isTrue);
        expect(active.disposeCalls, 1);
        expect(standby.disposeCalls, 1);
      },
    );
  });

  group('MusicService lifecycle', () {
    test('playback mode stream closes during disposal', () async {
      final deck = FakeMusicDeck();
      final service = MusicService(deck: deck, sessionInitializer: () async {});
      final states = <PlaybackModeState>[];
      var streamClosed = false;
      service.playbackModeStream.listen(
        states.add,
        onDone: () => streamClosed = true,
      );

      await service.loadQueue([_song('a'), _song('b')]);
      await service.setShuffle(true);
      await service.setShuffle(true);
      await service.cycleRepeat();
      await _flushEvents();

      expect(states, [
        (repeatMode: RepeatMode.off, shuffleEnabled: true),
        (repeatMode: RepeatMode.all, shuffleEnabled: true),
      ]);

      await service.dispose();
      await _flushEvents();

      expect(streamClosed, isTrue);
      expect(deck.disposeCalls, 1);
    });

    test('a transient initialization failure can be retried', () async {
      var attempts = 0;
      final deck = FakeMusicDeck();
      final service = MusicService(
        deck: deck,
        sessionInitializer: () async {
          attempts++;
          if (attempts == 1) throw StateError('audio focus unavailable');
        },
      );
      addTearDown(service.dispose);

      await expectLater(service.initialize(), throwsStateError);
      await service.initialize();

      expect(attempts, 2);
      expect(deck.setVolumeCalls, 1);
    });

    test(
      'dispose waits for initialization and prevents late deck binding',
      () async {
        final initializationGate = Completer<void>();
        final deck = FakeMusicDeck();
        final service = MusicService(
          deck: deck,
          sessionInitializer: () => initializationGate.future,
        );

        final initialization = service.initialize();
        final disposal = service.dispose();
        initializationGate.complete();

        await expectLater(initialization, throwsStateError);
        await disposal;

        expect(deck.setVolumeCalls, 0);
        expect(deck.disposeCalls, 1);
      },
    );
  });
}

Future<void> _flushEvents([int turns = 2]) async {
  for (var index = 0; index < turns; index++) {
    await Future<void>.delayed(Duration.zero);
  }
}

BrutalSong _song(String id) {
  final url = 'https://example.com/$id.mp3';
  return _songAt(id, url);
}

BrutalSong _songAt(String id, String url) {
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
  );
}

class FakeMusicDeck implements MusicDeck {
  final _positionController = StreamController<Duration>.broadcast();
  final _durationController = StreamController<Duration?>.broadcast();
  final _playingController = StreamController<bool>.broadcast();
  final _processingController = StreamController<ProcessingState>.broadcast();
  final _errorController = StreamController<Object>.broadcast();

  final List<Uri> sourceCalls = [];
  final Set<Uri> failingSources = <Uri>{};
  bool failEverySource = false;
  Object? playError;
  Completer<void>? sourceStarted;
  Completer<void>? sourceGate;
  Completer<void>? stopStarted;
  Completer<void>? stopGate;
  Completer<void>? positionCancelStarted;
  Completer<void>? positionCancelGate;
  Object? positionCancelError;
  int playCalls = 0;
  int pauseCalls = 0;
  int stopCalls = 0;
  int setVolumeCalls = 0;
  int disposeCalls = 0;
  final List<double> volumeCalls = [];
  double volumeValue = 1;
  Duration positionValue = Duration.zero;
  Duration? durationValue = const Duration(minutes: 3);
  bool playingValue = false;
  ProcessingState processingStateValue = ProcessingState.ready;

  @override
  Stream<Duration> get positionStream =>
      _ControlledCancelStream<Duration>(_positionController.stream, () async {
        final started = positionCancelStarted;
        if (started != null && !started.isCompleted) started.complete();
        final gate = positionCancelGate;
        if (gate != null) await gate.future;
        final error = positionCancelError;
        if (error != null) throw error;
      });
  @override
  Stream<Duration?> get durationStream => _durationController.stream;
  @override
  Stream<bool> get playingStream => _playingController.stream;
  @override
  Stream<ProcessingState> get processingStateStream =>
      _processingController.stream;
  @override
  Stream<Object> get errorStream => _errorController.stream;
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
    final started = sourceStarted;
    if (started != null && !started.isCompleted) started.complete();
    final gate = sourceGate;
    if (gate != null) await gate.future;
    if (failEverySource || failingSources.contains(uri)) {
      throw StateError('Cannot load $uri');
    }
    positionValue = Duration.zero;
    processingStateValue = ProcessingState.ready;
  }

  @override
  Future<void> setVolume(double volume) async {
    setVolumeCalls++;
    volumeValue = volume;
    volumeCalls.add(volume);
  }

  @override
  Future<void> seek(Duration position) async {
    positionValue = position;
    _positionController.add(position);
  }

  @override
  Future<void> play() async {
    playCalls++;
    final error = playError;
    if (error != null) throw error;
    emitPlaying(true);
  }

  @override
  Future<void> pause() async {
    pauseCalls++;
    emitPlaying(false);
  }

  @override
  Future<void> stop() async {
    stopCalls++;
    final started = stopStarted;
    if (started != null && !started.isCompleted) started.complete();
    final gate = stopGate;
    if (gate != null) await gate.future;
    emitPlaying(false);
    positionValue = Duration.zero;
    processingStateValue = ProcessingState.idle;
  }

  void emitPlaying(bool value) {
    playingValue = value;
    _playingController.add(value);
  }

  void emitPosition(Duration value) {
    positionValue = value;
    _positionController.add(value);
  }

  void emitDuration(Duration? value) {
    durationValue = value;
    _durationController.add(value);
  }

  void emitProcessing(ProcessingState state) {
    processingStateValue = state;
    _processingController.add(state);
  }

  void emitError(Object error) => _errorController.add(error);

  @override
  Future<void> dispose() async {
    disposeCalls++;
    await _positionController.close();
    await _durationController.close();
    await _playingController.close();
    await _processingController.close();
    await _errorController.close();
  }
}

class FakeSequenceMusicDeck extends FakeMusicDeck implements MusicSequenceDeck {
  final _sequenceIndexController = StreamController<int?>.broadcast();
  final List<List<Uri>> sequenceCalls = [];
  final List<int> sequenceInitialIndexes = [];
  final List<Duration> sequenceInitialPositions = [];
  final List<LoopMode> loopModeCalls = [];
  List<Uri> sequenceValue = [];
  Completer<void>? sequenceStarted;
  Completer<void>? sequenceGate;
  bool emitSequenceIndexBeforeGate = false;
  int? sequenceIndexValue;

  @override
  Stream<int?> get sequenceIndexStream => _sequenceIndexController.stream;

  @override
  int? get sequenceIndex => sequenceIndexValue;

  @override
  Future<void> setSequence(
    List<Uri> uris, {
    required int initialIndex,
    Duration initialPosition = Duration.zero,
  }) async {
    sequenceCalls.add(List<Uri>.of(uris));
    sequenceValue = List<Uri>.of(uris);
    sequenceInitialIndexes.add(initialIndex);
    sequenceInitialPositions.add(initialPosition);
    final started = sequenceStarted;
    if (started != null && !started.isCompleted) started.complete();
    sequenceIndexValue = initialIndex;
    positionValue = initialPosition;
    processingStateValue = ProcessingState.ready;
    if (emitSequenceIndexBeforeGate) {
      _sequenceIndexController.add(initialIndex);
    }
    final gate = sequenceGate;
    if (gate != null) await gate.future;
    if (!emitSequenceIndexBeforeGate) {
      _sequenceIndexController.add(initialIndex);
    }
  }

  @override
  Future<void> setSequenceLoopMode(LoopMode mode) async {
    loopModeCalls.add(mode);
  }

  void emitSequenceIndex(int index) {
    sequenceIndexValue = index;
    positionValue = Duration.zero;
    _sequenceIndexController.add(index);
  }

  @override
  Future<void> dispose() async {
    await _sequenceIndexController.close();
    await super.dispose();
  }
}

class FakeMutableSequenceMusicDeck extends FakeSequenceMusicDeck
    implements MutableMusicSequenceDeck {
  final List<(int, Uri)> insertSequenceCalls = [];
  final List<int> removeSequenceCalls = [];
  final List<(int, int)> moveSequenceCalls = [];
  final List<(int, Uri)> replaceSequenceCalls = [];
  final List<int> seekSequenceCalls = [];
  Completer<void>? insertMutationStarted;
  Completer<void>? insertMutationGate;

  @override
  Future<void> seekToSequenceIndex(
    int index, {
    Duration position = Duration.zero,
  }) async {
    seekSequenceCalls.add(index);
    positionValue = position;
    emitSequenceIndex(index);
  }

  @override
  Future<void> insertSequenceSource(int index, Uri uri) async {
    insertSequenceCalls.add((index, uri));
    final started = insertMutationStarted;
    if (started != null && !started.isCompleted) started.complete();
    final gate = insertMutationGate;
    if (gate != null) await gate.future;
    sequenceValue.insert(index, uri);
    if ((sequenceIndexValue ?? 0) >= index) {
      sequenceIndexValue = (sequenceIndexValue ?? 0) + 1;
      _sequenceIndexController.add(sequenceIndexValue);
    }
  }

  @override
  Future<void> removeSequenceSourceAt(int index) async {
    removeSequenceCalls.add(index);
    sequenceValue.removeAt(index);
    if ((sequenceIndexValue ?? 0) > index) {
      sequenceIndexValue = (sequenceIndexValue ?? 0) - 1;
      _sequenceIndexController.add(sequenceIndexValue);
    }
  }

  @override
  Future<void> moveSequenceSource(int oldIndex, int newIndex) async {
    moveSequenceCalls.add((oldIndex, newIndex));
    final source = sequenceValue.removeAt(oldIndex);
    sequenceValue.insert(newIndex, source);
    final current = sequenceIndexValue;
    if (current == oldIndex) {
      sequenceIndexValue = newIndex;
    } else if (oldIndex < current! && current <= newIndex) {
      sequenceIndexValue = current - 1;
    } else if (newIndex <= current && current < oldIndex) {
      sequenceIndexValue = current + 1;
    }
    _sequenceIndexController.add(sequenceIndexValue);
  }

  @override
  Future<void> replaceSequenceSource(int index, Uri uri) async {
    replaceSequenceCalls.add((index, uri));
    sequenceValue[index] = uri;
  }
}

class _ControlledCancelStream<T> extends Stream<T> {
  const _ControlledCancelStream(this._stream, this._onCancel);

  final Stream<T> _stream;
  final Future<void> Function() _onCancel;

  @override
  StreamSubscription<T> listen(
    void Function(T event)? onData, {
    Function? onError,
    void Function()? onDone,
    bool? cancelOnError,
  }) => _ControlledCancelSubscription<T>(
    _stream.listen(
      onData,
      onError: onError,
      onDone: onDone,
      cancelOnError: cancelOnError,
    ),
    _onCancel,
  );
}

class _ControlledCancelSubscription<T> implements StreamSubscription<T> {
  const _ControlledCancelSubscription(this._subscription, this._onCancel);

  final StreamSubscription<T> _subscription;
  final Future<void> Function() _onCancel;

  @override
  Future<void> cancel() async {
    Object? firstError;
    StackTrace? firstStackTrace;
    try {
      await _onCancel();
    } catch (error, stackTrace) {
      firstError = error;
      firstStackTrace = stackTrace;
    }
    try {
      await _subscription.cancel();
    } catch (error, stackTrace) {
      firstError ??= error;
      firstStackTrace ??= stackTrace;
    }
    if (firstError != null) {
      Error.throwWithStackTrace(firstError, firstStackTrace!);
    }
  }

  @override
  void onData(void Function(T data)? handleData) =>
      _subscription.onData(handleData);

  @override
  void onError(Function? handleError) => _subscription.onError(handleError);

  @override
  void onDone(void Function()? handleDone) => _subscription.onDone(handleDone);

  @override
  void pause([Future<void>? resumeSignal]) => _subscription.pause(resumeSignal);

  @override
  void resume() => _subscription.resume();

  @override
  bool get isPaused => _subscription.isPaused;

  @override
  Future<E> asFuture<E>([E? futureValue]) =>
      _subscription.asFuture<E>(futureValue);
}
