import 'package:brutal_beats/models/audio_display_settings.dart';
import 'package:brutal_beats/models/backup_payload.dart';
import 'package:brutal_beats/models/playlist_model.dart';
import 'package:brutal_beats/models/song_listening_stats.dart';
import 'package:brutal_beats/models/song_model.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('AppBackupPayload', () {
    test('round trips every backed-up state section', () {
      final song = _song('song-1');
      final payload = AppBackupPayload(
        favoriteIds: <String>{song.id},
        recentlyPlayedIds: <String>[song.id],
        playlists: <PlaylistModel>[
          PlaylistModel(
            id: 'list-1',
            name: 'Heavy rotation',
            songIds: <String>[song.id],
            createdAt: DateTime.utc(2026, 7, 27),
          ),
        ],
        savedSongs: <String, BrutalSong>{song.id: song},
        listeningStats: <String, SongListeningStats>{
          song.id: SongListeningStats(
            playCount: 3,
            completedCount: 2,
            totalListenedDuration: const Duration(minutes: 8),
            firstSeenAt: DateTime.utc(2026, 7, 1),
            lastPlayedAt: DateTime.utc(2026, 7, 27),
          ),
        },
        settings: BackupSettings(
          isDarkMode: true,
          accentIndex: 2,
          shuffleDefault: true,
          musicFolders: const <String>['/Music'],
          audioDisplaySettings: const AudioDisplaySettings(
            showSongListBadges: true,
          ),
          hasSeenOnboarding: true,
          crossfadeDuration: const Duration(seconds: 4),
        ),
      );

      final restored = AppBackupPayload.fromJson(payload.toJson());

      expect(restored.favoriteIds, <String>{song.id});
      expect(restored.recentlyPlayedIds, <String>[song.id]);
      expect(restored.playlists.single.name, 'Heavy rotation');
      expect(restored.savedSongs[song.id]?.title, song.title);
      expect(restored.listeningStats[song.id]?.playCount, 3);
      expect(restored.settings.isDarkMode, isTrue);
      expect(restored.settings.audioDisplaySettings.showSongListBadges, isTrue);
      expect(restored.settings.crossfadeDuration, const Duration(seconds: 4));
    });

    test('rejects a malformed nested record before restore', () {
      final json = _emptyPayloadJson();
      json['songs'] = <String, dynamic>{
        'song-1': <String, dynamic>{..._song('song-1').toJson(), 'title': 42},
      };

      expect(() => AppBackupPayload.fromJson(json), throwsFormatException);
    });

    test('rejects dangling references and songs without a source', () {
      final dangling = _emptyPayloadJson()..['favorites'] = <String>['missing'];
      expect(() => AppBackupPayload.fromJson(dangling), throwsFormatException);

      final unplayable = _emptyPayloadJson()
        ..['songs'] = <String, dynamic>{
          'silent': <String, dynamic>{
            ..._song('silent').toJson(),
            'uri': '',
            'data': '',
          },
        };
      expect(
        () => AppBackupPayload.fromJson(unplayable),
        throwsFormatException,
      );
    });

    test('rejects unsupported or relative playback sources', () {
      for (final source in <String>[
        'javascript:alert(1)',
        'ftp://example.com/song.mp3',
        'relative/song.mp3',
        'https:///missing-host.mp3',
        'http://example.com/song.mp3',
      ]) {
        final json = _emptyPayloadJson()
          ..['songs'] = <String, dynamic>{
            'unsafe': <String, dynamic>{
              ..._song('unsafe').toJson(),
              'uri': 'https://example.com/safe.mp3',
              // `data` wins during playback and therefore cannot be ignored.
              'data': source,
            },
          };

        expect(
          () => AppBackupPayload.fromJson(json),
          throwsFormatException,
          reason: source,
        );
      }
    });

    test('rejects padded sources and unsafe file URIs', () {
      for (final source in <String>[
        ' https://example.com/song.mp3',
        'https://example.com/song.mp3 ',
        ' /storage/emulated/0/Music/song.mp3 ',
        'file://server.example/Music/song.mp3',
        'file:///storage/emulated/0/Music/song.mp3?token=secret',
        'file:///storage/emulated/0/Music/song.mp3#fragment',
      ]) {
        final json = _emptyPayloadJson()
          ..['songs'] = <String, dynamic>{
            'unsafe': <String, dynamic>{
              ..._song('unsafe').toJson(),
              'uri': 'https://example.com/safe.mp3',
              'data': source,
            },
          };

        expect(
          () => AppBackupPayload.fromJson(json),
          throwsFormatException,
          reason: source,
        );
      }
    });

    test('accepts supported network, platform, and absolute file sources', () {
      for (final source in <String>[
        'https://example.com/song.mp3',
        'http://c.saavncdn.com/song.mp3',
        'content://media/external/audio/42',
        'file:///storage/emulated/0/Music/song.mp3',
        '/storage/emulated/0/Music/song.mp3',
        r'C:\\Music\\song.mp3',
      ]) {
        final json = _emptyPayloadJson()
          ..['songs'] = <String, dynamic>{
            'safe': <String, dynamic>{
              ..._song('safe').toJson(),
              'uri': source,
              'data': source,
            },
          };

        expect(
          AppBackupPayload.fromJson(json).savedSongs.values.single.uri,
          source,
          reason: source,
        );
      }
    });

    test('requires identity snapshots for statistics-only songs', () {
      final json = _emptyPayloadJson()
        ..['statistics'] = <String, dynamic>{
          'missing': <String, dynamic>{
            'version': 1,
            'playCount': 1,
            'completedCount': 0,
            'totalListenedMs': 1000,
            'firstSeenAt': DateTime.utc(2026).toIso8601String(),
            'lastPlayedAt': null,
          },
        };

      expect(() => AppBackupPayload.fromJson(json), throwsFormatException);
    });

    test('rejects non-HTTPS or credential-bearing artwork URLs', () {
      for (final imageUrl in <String>[
        'file:///storage/emulated/0/private.jpg',
        'content://media/private/42',
        'http://example.com/art.jpg',
        'https://user:password@example.com/art.jpg',
      ]) {
        final json = _emptyPayloadJson()
          ..['songs'] = <String, dynamic>{
            'song': <String, dynamic>{
              ..._song('song').toJson(),
              'imageUrl': imageUrl,
            },
          };

        expect(
          () => AppBackupPayload.fromJson(json),
          throwsFormatException,
          reason: imageUrl,
        );
      }
    });

    test('rejects duplicate playlist ids', () {
      final json = _emptyPayloadJson();
      final playlist = PlaylistModel(
        id: 'duplicate',
        name: 'One',
        songIds: const <String>[],
        createdAt: DateTime.utc(2026),
      ).toJson();
      json['playlists'] = <Object>[playlist, playlist];

      expect(() => AppBackupPayload.fromJson(json), throwsFormatException);
    });

    test('rejects invalid state from JSON and public constructors', () {
      final duplicateRecent = _emptyPayloadJson()
        ..['recentlyPlayed'] = <String>['same', 'same'];
      expect(
        () => AppBackupPayload.fromJson(duplicateRecent),
        throwsFormatException,
      );

      final duplicateSongs = _emptyPayloadJson()
        ..['playlists'] = <Object?>[
          <String, dynamic>{
            'id': 'list',
            'name': 'List',
            'songIds': <String>['same', 'same'],
            'createdAt': DateTime.utc(2026).toIso8601String(),
          },
        ];
      expect(
        () => AppBackupPayload.fromJson(duplicateSongs),
        throwsFormatException,
      );

      final song = _song('actual');
      expect(
        () => AppBackupPayload(
          favoriteIds: const <String>{},
          recentlyPlayedIds: const <String>[],
          playlists: const <PlaylistModel>[],
          savedSongs: <String, BrutalSong>{'wrong-key': song},
          listeningStats: const <String, SongListeningStats>{},
          settings: _settings(),
        ),
        throwsFormatException,
      );
    });

    test('rejects unsafe folder, accent, and statistic values', () {
      for (final folder in <String>[
        '/',
        'relative/music',
        '/storage/emulated/0',
        r'C:\',
        '../Music',
      ]) {
        expect(
          () => BackupSettings(
            isDarkMode: false,
            accentIndex: 0,
            shuffleDefault: false,
            musicFolders: <String>[folder],
            audioDisplaySettings: const AudioDisplaySettings(),
            hasSeenOnboarding: true,
            crossfadeDuration: Duration.zero,
          ),
          throwsFormatException,
        );
      }
      expect(
        () => BackupSettings(
          isDarkMode: false,
          accentIndex: BackupSettings.maxAccentIndex + 1,
          shuffleDefault: false,
          musicFolders: const <String>[],
          audioDisplaySettings: const AudioDisplaySettings(),
          hasSeenOnboarding: true,
          crossfadeDuration: Duration.zero,
        ),
        throwsFormatException,
      );
      expect(
        () => BackupSettings(
          isDarkMode: false,
          accentIndex: 0,
          shuffleDefault: false,
          musicFolders: const <String>['/Music', '/Music/Rock'],
          audioDisplaySettings: const AudioDisplaySettings(),
          hasSeenOnboarding: true,
          crossfadeDuration: Duration.zero,
        ),
        throwsFormatException,
      );

      final invalidStats = _emptyPayloadJson()
        ..['statistics'] = <String, dynamic>{
          'song': <String, dynamic>{
            'version': 1.0,
            'playCount': 1,
            'completedCount': 2,
            'totalListenedMs': 1,
            'firstSeenAt': DateTime.utc(2026).toIso8601String(),
            'lastPlayedAt': null,
          },
        };
      expect(
        () => AppBackupPayload.fromJson(invalidStats),
        throwsFormatException,
      );
    });

    test('accepts gapless or 2-8 seconds and rejects other crossfades', () {
      for (final seconds in <int>[0, 2, 5, 8]) {
        final json = _emptyPayloadJson();
        (json['settings']! as Map<String, dynamic>)['crossfadeSeconds'] =
            seconds;
        expect(
          AppBackupPayload.fromJson(json).settings.crossfadeDuration,
          Duration(seconds: seconds),
        );
      }

      for (final seconds in <int>[1, 9]) {
        final json = _emptyPayloadJson();
        (json['settings']! as Map<String, dynamic>)['crossfadeSeconds'] =
            seconds;
        expect(() => AppBackupPayload.fromJson(json), throwsFormatException);
      }
    });
  });
}

Map<String, dynamic> _emptyPayloadJson() => <String, dynamic>{
  'favorites': <String>[],
  'recentlyPlayed': <String>[],
  'playlists': <Object>[],
  'songs': <String, dynamic>{},
  'statistics': <String, dynamic>{},
  'settings': <String, dynamic>{
    'darkMode': false,
    'accentIndex': 0,
    'shuffleDefault': false,
    'musicFolders': <String>[],
    'audioDisplay': const AudioDisplaySettings().toJson(),
    'hasSeenOnboarding': true,
    'crossfadeSeconds': 0,
  },
};

BrutalSong _song(String id) => BrutalSong(
  id: id,
  title: 'Song $id',
  artist: 'Artist',
  album: 'Album',
  duration: const Duration(minutes: 3),
  uri: 'https://example.com/$id.mp3',
  data: 'https://example.com/$id.mp3',
  artworkId: 0,
  fileExtension: 'mp3',
);

BackupSettings _settings() => BackupSettings(
  isDarkMode: false,
  accentIndex: 0,
  shuffleDefault: false,
  musicFolders: const <String>[],
  audioDisplaySettings: const AudioDisplaySettings(),
  hasSeenOnboarding: true,
  crossfadeDuration: Duration.zero,
);
