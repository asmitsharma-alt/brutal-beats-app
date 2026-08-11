import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:brutal_beats/models/playback_snapshot.dart';
import 'package:brutal_beats/models/song_listening_stats.dart';
import 'package:brutal_beats/models/song_model.dart';
import 'package:brutal_beats/services/storage_service.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:shared_preferences_platform_interface/shared_preferences_platform_interface.dart';

void main() {
  group('StorageService tolerant decoding', () {
    setUp(() {
      SharedPreferences.setMockInitialValues(<String, Object>{});
    });

    test('keeps valid records when persisted siblings are malformed', () async {
      final validSong = _songJson('song-1');
      SharedPreferences.setMockInitialValues(<String, Object>{
        'playlists': jsonEncode(<Object?>[
          <String, Object?>{
            'id': 'playlist-1',
            'name': 'Valid',
            'songIds': <String>['song-1'],
            'createdAt': '2026-01-01T00:00:00.000Z',
          },
          <String, Object?>{'id': 42, 'name': 'Broken'},
          'not a map',
        ]),
        'saved_song_snapshots': jsonEncode(<String, Object?>{
          'song-1': validSong,
          'broken': <String, Object?>{'id': 'broken'},
        }),
      });

      final storage = StorageService();
      final playlists = await storage.loadPlaylists();
      final songs = await storage.loadSavedSongs();

      expect(playlists, hasLength(1));
      expect(playlists.single.id, 'playlist-1');
      expect(songs.keys, <String>['song-1']);
      expect(songs['song-1']?.title, 'Song song-1');
    });

    test('malformed keys fall back independently', () async {
      SharedPreferences.setMockInitialValues(<String, Object>{
        'favorites': 123,
        'dark_mode': true,
        'playlists': '{not-json',
        'saved_song_snapshots': '[]',
        'audio_display_settings': jsonEncode(<String, Object?>{
          'showAudioInfoPanel': false,
          'showHiResBadge': 'not-a-bool',
        }),
      });

      final storage = StorageService();

      expect(await storage.loadFavorites(), isEmpty);
      expect(await storage.loadDarkMode(), isTrue);
      expect(await storage.loadPlaylists(), isEmpty);
      expect(await storage.loadSavedSongs(), isEmpty);
      final settings = await storage.loadAudioDisplaySettings();
      expect(settings.showAudioInfoPanel, isFalse);
      expect(settings.showHiResBadge, isTrue);
    });

    test(
      'snapshot skips a bad song but preserves the current song id',
      () async {
        SharedPreferences.setMockInitialValues(<String, Object>{
          'playback_snapshot': jsonEncode(<String, Object?>{
            'queue': <Object?>[
              <String, Object?>{'id': 'broken'},
              _songJson('current'),
              _songJson('next'),
            ],
            'currentIndex': 1,
          }),
        });

        final snapshot = await StorageService().loadPlaybackSnapshot();

        expect(snapshot, isNotNull);
        expect(snapshot!.queue.map((song) => song.id), <String>[
          'current',
          'next',
        ]);
        expect(snapshot.currentIndex, 0);
        expect(snapshot.queue[snapshot.currentIndex].id, 'current');

        final prefs = await SharedPreferences.getInstance();
        expect(prefs.containsKey('playback_snapshot'), isFalse);
        expect(prefs.containsKey('playback_queue_snapshot_v2'), isTrue);
        expect(prefs.containsKey('playback_index_snapshot_v2'), isTrue);
      },
    );

    test('split snapshot rewrites only the index for the same queue', () async {
      final storage = StorageService();
      final songs = <BrutalSong>[
        BrutalSong.fromJson(_songJson('first')),
        BrutalSong.fromJson(_songJson('second')),
      ];
      final queueWriteToken = await storage.savePlaybackQueueSnapshot(
        PlaybackSnapshot(queue: songs, currentIndex: 0),
        queueRevision: 42,
      );
      final prefs = await SharedPreferences.getInstance();
      final encodedQueue = prefs.getString('playback_queue_snapshot_v2');
      final envelope = jsonDecode(encodedQueue!) as Map<String, dynamic>;

      expect(envelope['version'], 3);
      expect(envelope['encoding'], 'gzip+base64');
      expect(envelope['data'], isA<String>());
      expect(queueWriteToken, hasLength(22));

      await storage.savePlaybackSnapshotIndex(
        currentIndex: 1,
        queueRevision: 42,
        queueWriteToken: queueWriteToken,
      );

      expect(prefs.getString('playback_queue_snapshot_v2'), encodedQueue);
      final restored = await storage.loadPlaybackSnapshot();
      expect(restored, isNotNull);
      expect(restored!.queue.map((song) => song.id), ['first', 'second']);
      expect(restored.currentIndex, 1);
    });

    test(
      'mismatched split index falls back to the embedded queue index',
      () async {
        final storage = StorageService();
        final songs = <BrutalSong>[
          BrutalSong.fromJson(_songJson('first')),
          BrutalSong.fromJson(_songJson('second')),
        ];
        final queueWriteToken = await storage.savePlaybackQueueSnapshot(
          PlaybackSnapshot(queue: songs, currentIndex: 1),
          queueRevision: 9,
        );
        await storage.savePlaybackSnapshotIndex(
          currentIndex: 0,
          queueRevision: 8,
          queueWriteToken: queueWriteToken,
        );

        final restored = await storage.loadPlaybackSnapshot();

        expect(restored, isNotNull);
        expect(restored!.currentIndex, 1);
        final prefs = await SharedPreferences.getInstance();
        final repaired =
            jsonDecode(prefs.getString('playback_index_snapshot_v2')!)
                as Map<String, dynamic>;
        expect(repaired, containsPair('queueRevision', 9));
        expect(repaired, containsPair('queueWriteToken', queueWriteToken));
        expect(repaired, containsPair('currentIndex', 1));
      },
    );

    test(
      'same revision stale index cannot override a newer full queue write',
      () async {
        final storage = StorageService();
        final oldSongs = <BrutalSong>[
          BrutalSong.fromJson(_songJson('old-first')),
          BrutalSong.fromJson(_songJson('old-current')),
        ];
        final newSongs = <BrutalSong>[
          BrutalSong.fromJson(_songJson('new-current')),
          BrutalSong.fromJson(_songJson('new-next')),
        ];

        final oldToken = await storage.savePlaybackQueueSnapshot(
          PlaybackSnapshot(queue: oldSongs, currentIndex: 1),
          queueRevision: 1,
        );
        final prefs = await SharedPreferences.getInstance();
        final staleIndex = prefs.getString('playback_index_snapshot_v2')!;

        final newToken = await storage.savePlaybackQueueSnapshot(
          PlaybackSnapshot(queue: newSongs, currentIndex: 0),
          queueRevision: 1,
        );
        expect(newToken, isNot(oldToken));

        // Model process death after the new queue key is durable but before
        // its paired index key replaces the previous process's record.
        await prefs.setString('playback_index_snapshot_v2', staleIndex);

        final restored = await storage.loadPlaybackSnapshot();

        expect(restored, isNotNull);
        expect(restored!.queue.map((song) => song.id), <String>[
          'new-current',
          'new-next',
        ]);
        expect(restored.currentIndex, 0);
        final repairedIndex =
            jsonDecode(prefs.getString('playback_index_snapshot_v2')!)
                as Map<String, dynamic>;
        expect(repairedIndex, containsPair('queueRevision', 1));
        expect(repairedIndex, containsPair('queueWriteToken', newToken));
        expect(repairedIndex, containsPair('currentIndex', 0));
      },
    );

    test('tokenless v2 split snapshot is restored and migrated', () async {
      SharedPreferences.setMockInitialValues(<String, Object>{
        'playback_queue_snapshot_v2': _encodeV2QueueSnapshot(
          queue: <Map<String, Object?>>[
            _songJson('v2-first'),
            _songJson('v2-current'),
          ],
          currentIndex: 0,
          queueRevision: 17,
        ),
        'playback_index_snapshot_v2': jsonEncode(<String, Object?>{
          'version': 2,
          'queueRevision': 17,
          'currentIndex': 1,
        }),
      });

      final restored = await StorageService().loadPlaybackSnapshot();

      expect(restored?.queue.map((song) => song.id), <String>[
        'v2-first',
        'v2-current',
      ]);
      expect(restored?.currentIndex, 1);
      final prefs = await SharedPreferences.getInstance();
      final migratedIndex =
          jsonDecode(prefs.getString('playback_index_snapshot_v2')!)
              as Map<String, dynamic>;
      expect(migratedIndex, containsPair('version', 3));
      expect(migratedIndex, containsPair('queueRevision', 17));
      expect(migratedIndex['queueWriteToken'], isA<String>());
    });

    test('corrupt split data falls back to and migrates legacy JSON', () async {
      SharedPreferences.setMockInitialValues(<String, Object>{
        'playback_queue_snapshot_v2': '{broken',
        'playback_index_snapshot_v2': jsonEncode(<String, Object?>{
          'version': 2,
          'queueRevision': 5,
          'currentIndex': 0,
        }),
        'playback_snapshot': jsonEncode(<String, Object?>{
          'queue': <Object?>[_songJson('legacy')],
          'currentIndex': 0,
        }),
      });

      final restored = await StorageService().loadPlaybackSnapshot();

      expect(restored?.queue.single.id, 'legacy');
      final prefs = await SharedPreferences.getInstance();
      expect(prefs.containsKey('playback_snapshot'), isFalse);
      expect(
        prefs.getString('playback_queue_snapshot_v2'),
        isNot(equals('{broken')),
      );
    });

    test('split snapshot rejects oversized compressed input', () async {
      final oversizedCompressed = Uint8List(
        StorageService.maxPlaybackSnapshotCompressedBytes + 1,
      );
      SharedPreferences.setMockInitialValues(<String, Object>{
        'playback_queue_snapshot_v2': jsonEncode(<String, Object?>{
          'version': 3,
          'encoding': 'gzip+base64',
          'data': base64Encode(oversizedCompressed),
        }),
      });

      expect(await StorageService().loadPlaybackSnapshot(), isNull);
    });

    test('split snapshot rejects oversized gzip expansion', () async {
      final compressedBomb = gzip.encode(
        Uint8List(StorageService.maxPlaybackSnapshotDecompressedBytes + 1),
      );
      expect(
        compressedBomb.length,
        lessThan(StorageService.maxPlaybackSnapshotCompressedBytes),
      );
      SharedPreferences.setMockInitialValues(<String, Object>{
        'playback_queue_snapshot_v2': jsonEncode(<String, Object?>{
          'version': 3,
          'encoding': 'gzip+base64',
          'data': base64Encode(compressedBomb),
        }),
      });

      expect(await StorageService().loadPlaybackSnapshot(), isNull);
    });

    test(
      'clearing playback removes legacy, queue, and index records',
      () async {
        SharedPreferences.setMockInitialValues(<String, Object>{
          'playback_snapshot': 'legacy',
          'playback_queue_snapshot_v2': 'queue',
          'playback_index_snapshot_v2': 'index',
        });

        await StorageService().clearPlaybackSnapshot();

        final prefs = await SharedPreferences.getInstance();
        expect(prefs.containsKey('playback_snapshot'), isFalse);
        expect(prefs.containsKey('playback_queue_snapshot_v2'), isFalse);
        expect(prefs.containsKey('playback_index_snapshot_v2'), isFalse);
      },
    );

    test('listening stats keep valid records and default bad fields', () async {
      SharedPreferences.setMockInitialValues(<String, Object>{
        'song_listening_stats': jsonEncode(<String, Object?>{
          'version': 1,
          'songs': <String, Object?>{
            'valid': <String, Object?>{
              'playCount': 4,
              'completedCount': 'bad',
              'totalListenedMs': 9000,
              'firstSeenAt': '2026-01-02T00:00:00.000Z',
              'lastPlayedAt': 'not-a-date',
            },
            'broken': 'not-a-map',
          },
        }),
      });

      final stats = await StorageService().loadListeningStats();

      expect(stats.keys, <String>['valid']);
      expect(stats['valid']?.playCount, 4);
      expect(stats['valid']?.completedCount, 0);
      expect(stats['valid']?.totalListenedDuration, const Duration(seconds: 9));
      expect(stats['valid']?.firstSeenAt, DateTime.utc(2026, 1, 2));
      expect(stats['valid']?.lastPlayedAt, isNull);
    });

    test('listening stats migrate list records and round trip', () async {
      SharedPreferences.setMockInitialValues(<String, Object>{
        'song_listening_stats': jsonEncode(<Object?>[
          <String, Object?>{
            'songId': 'legacy',
            'plays': '3',
            'completions': 2,
            'listenedMs': 4500,
            'addedAt': '2025-12-01T00:00:00.000Z',
          },
          <String, Object?>{'songId': 7},
        ]),
      });
      final storage = StorageService();

      final migrated = await storage.loadListeningStats();
      expect(migrated['legacy']?.playCount, 3);
      expect(migrated['legacy']?.completedCount, 2);

      final added = SongListeningStats.initial(DateTime.utc(2026));
      await storage.saveListeningStats(<String, SongListeningStats>{
        'z-song': added,
        ...migrated,
      });
      final restored = await storage.loadListeningStats();

      expect(restored.keys, <String>['legacy', 'z-song']);
      expect(restored['legacy'], migrated['legacy']);
      expect(restored['z-song'], added);
    });

    test('write failures are surfaced instead of reported as saved', () async {
      SharedPreferences.resetStatic();
      SharedPreferencesStorePlatform.instance = _RejectingPreferencesStore();
      addTearDown(() {
        SharedPreferences.setMockInitialValues(<String, Object>{});
      });

      await expectLater(
        StorageService().saveDarkMode(true),
        throwsA(isA<StateError>()),
      );
    });

    test(
      'platform read failures are surfaced instead of loading defaults',
      () async {
        SharedPreferences.resetStatic();
        SharedPreferencesStorePlatform.instance = _ThrowingPreferencesStore();
        addTearDown(() {
          SharedPreferences.setMockInitialValues(<String, Object>{});
        });

        await expectLater(
          StorageService().loadDarkMode(),
          throwsA(isA<StateError>()),
        );
      },
    );
  });
}

class _RejectingPreferencesStore extends SharedPreferencesStorePlatform {
  @override
  Future<bool> clear() async => false;

  @override
  Future<Map<String, Object>> getAll() async => <String, Object>{};

  @override
  Future<bool> remove(String key) async => false;

  @override
  Future<bool> setValue(String valueType, String key, Object value) async =>
      false;
}

class _ThrowingPreferencesStore extends _RejectingPreferencesStore {
  @override
  Future<Map<String, Object>> getAll() async {
    throw StateError('preferences unavailable');
  }
}

String _encodeV2QueueSnapshot({
  required List<Map<String, Object?>> queue,
  required int currentIndex,
  required int queueRevision,
}) {
  final queueJson = jsonEncode(<String, Object?>{
    'version': 2,
    'queueRevision': queueRevision,
    'currentIndex': currentIndex,
    'queue': queue,
  });
  return jsonEncode(<String, Object?>{
    'version': 2,
    'encoding': 'gzip+base64',
    'data': base64Encode(gzip.encode(utf8.encode(queueJson))),
  });
}

Map<String, Object?> _songJson(String id) => <String, Object?>{
  'id': id,
  'title': 'Song $id',
  'artist': 'Artist',
  'album': 'Album',
  'durationMs': 180000,
  'uri': 'https://example.com/$id.mp3',
  'data': 'https://example.com/$id.mp3',
  'artworkId': 0,
  'fileExtension': 'mp3',
  'imageUrl': '',
};
