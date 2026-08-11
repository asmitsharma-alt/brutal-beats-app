import 'dart:convert';
import 'dart:typed_data';

import 'package:brutal_beats/models/backup_archive.dart';
import 'package:brutal_beats/models/backup_payload.dart';
import 'package:brutal_beats/services/backup_service.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('BackupService', () {
    late _MemoryBackupGateway gateway;
    late BackupService service;

    setUp(() {
      gateway = _MemoryBackupGateway();
      service = BackupService(gateway: gateway);
    });

    test('round trips a versioned archive without losing sections', () async {
      final archive = BackupArchive.create(
        createdAt: DateTime.utc(2026, 7, 26, 12, 30),
        data: <String, dynamic>{
          'favorites': <String>['one'],
          'settings': <String, dynamic>{'darkMode': true},
        },
      );

      final bytes = await service.encodeArchive(archive);
      final restored = await service.decodeArchive(bytes);

      expect(restored.schemaVersion, BackupArchive.currentSchemaVersion);
      expect(restored.createdAt, archive.createdAt);
      expect(restored.data['favorites'], <String>['one']);
      expect(restored.data['settings'], <String, dynamic>{'darkMode': true});
    });

    test('exports through the file boundary with a portable name', () async {
      final archive = BackupArchive.create(
        createdAt: DateTime.utc(2026, 7, 26, 12, 30),
        data: const <String, dynamic>{'playlists': <Object>[]},
      );

      final path = await service.exportArchive(archive);

      expect(path, 'memory://backup');
      expect(gateway.savedName, contains('2026-07-26T12-30-00.000Z'));
      expect(gateway.savedName, endsWith('.bbbackup'));
      expect(gateway.savedBytes, isNotEmpty);
    });

    test('returns null when export is cancelled', () async {
      gateway.savedPath = null;
      final result = await service.exportArchive(
        BackupArchive.create(data: const <String, dynamic>{}),
      );

      expect(result, isNull);
    });

    test('validates typed payloads at the file boundary', () async {
      final payload = AppBackupPayload.fromJson(_emptyPayloadJson());
      await service.exportPayload(
        payload,
        createdAt: DateTime.utc(2026, 7, 27),
      );
      gateway.pickedBytes = gateway.savedBytes;

      final restored = await service.importPayload();

      expect(restored, isNotNull);
      expect(restored!.settings.crossfadeDuration, Duration.zero);

      final malformed = jsonDecode(utf8.decode(gateway.savedBytes!));
      ((malformed as Map<String, dynamic>)['data']
          as Map<String, dynamic>)['favorites'] = <Object?>[
        42,
      ];
      gateway.pickedBytes = Uint8List.fromList(
        utf8.encode(jsonEncode(malformed)),
      );
      expect(service.importPayload, throwsFormatException);
    });

    test('returns null when the restore picker is cancelled', () async {
      expect(await service.importArchive(), isNull);
    });

    test('rejects malformed and future-version archives', () async {
      expect(
        () => service.decodeArchive(Uint8List.fromList(utf8.encode('[]'))),
        throwsFormatException,
      );

      gateway.pickedBytes = Uint8List.fromList(
        utf8.encode(
          jsonEncode(<String, dynamic>{
            'format': BackupArchive.formatId,
            'schemaVersion': BackupArchive.currentSchemaVersion + 1,
            'createdAt': DateTime.utc(2026).toIso8601String(),
            'data': <String, dynamic>{},
          }),
        ),
      );
      expect(service.importArchive, throwsFormatException);

      expect(
        () => service.decodeArchive(
          Uint8List.fromList(
            utf8.encode(
              jsonEncode(<String, dynamic>{
                'format': BackupArchive.formatId,
                'schemaVersion': 1.5,
                'createdAt': DateTime.utc(2026).toIso8601String(),
                'data': <String, dynamic>{},
              }),
            ),
          ),
        ),
        throwsFormatException,
      );

      for (final document in <Object?>[
        <String, dynamic>{
          'format': 'another-app',
          'schemaVersion': 1,
          'createdAt': DateTime.utc(2026).toIso8601String(),
          'data': <String, dynamic>{},
        },
        <String, dynamic>{
          'format': BackupArchive.formatId,
          'schemaVersion': 1,
          'createdAt': 'not-a-date',
          'data': <String, dynamic>{},
        },
      ]) {
        expect(
          () => service.decodeArchive(
            Uint8List.fromList(utf8.encode(jsonEncode(document))),
          ),
          throwsFormatException,
        );
      }

      expect(
        () => service.decodeArchive(Uint8List.fromList(<int>[0xFF, 0xFE])),
        throwsFormatException,
      );
    });

    test('archive snapshots nested JSON and exposes immutable data', () {
      final nested = <String, dynamic>{
        'items': <Object?>[
          <String, dynamic>{'name': 'original'},
        ],
      };
      final archive = BackupArchive.create(data: nested);
      ((nested['items']! as List<Object?>).single
              as Map<String, dynamic>)['name'] =
          'mutated';

      final items = archive.data['items']! as List<Object?>;
      expect((items.single! as Map<String, dynamic>)['name'], 'original');
      expect(() => items.add('nope'), throwsUnsupportedError);
      expect(
        () => (items.single! as Map<String, dynamic>)['name'] = 'nope',
        throwsUnsupportedError,
      );
    });

    test('rejects excessive archive depth, counts, and string sizes', () {
      Object? nested;
      for (var index = 0; index < BackupArchive.maxJsonDepth + 2; index++) {
        nested = <Object?>[nested];
      }

      expect(
        () => BackupArchive.create(data: <String, dynamic>{'nested': nested}),
        throwsFormatException,
      );
      expect(
        () => BackupArchive.create(
          data: <String, dynamic>{
            'items': List<Object?>.filled(
              BackupArchive.maxContainerLength + 1,
              null,
            ),
          },
        ),
        throwsFormatException,
      );
      expect(
        () => BackupArchive.create(
          data: <String, dynamic>{
            'value': ''.padRight(BackupArchive.maxStringLength + 1, 'x'),
          },
        ),
        throwsFormatException,
      );
    });

    test('rejects deeply nested JSON before recursive decoding', () async {
      final depth = BackupArchive.maxJsonDepth + 3;
      final openings = ''.padRight(depth, '[');
      final closings = ''.padRight(depth, ']');
      final document =
          '{"format":"${BackupArchive.formatId}",'
          '"schemaVersion":${BackupArchive.currentSchemaVersion},'
          '"createdAt":"2026-01-01T00:00:00.000Z",'
          '"data":{"nested":${openings}null$closings}}';

      await expectLater(
        service.decodeArchive(Uint8List.fromList(utf8.encode(document))),
        throwsFormatException,
      );
    });

    test('rejects oversized data before parsing or saving', () async {
      final oversized = Uint8List(BackupService.maxBackupBytes + 1);
      expect(() => service.decodeArchive(oversized), throwsFormatException);

      final archive = BackupArchive.create(
        data: <String, dynamic>{
          'payloads': List<String>.generate(
            270,
            (_) => ''.padRight(BackupArchive.maxStringLength, 'x'),
          ),
        },
      );
      expect(() => service.encodeArchive(archive), throwsFormatException);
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
    'audioDisplay': <String, dynamic>{
      'showAudioInfoPanel': true,
      'showHiResBadge': true,
      'showFileFrequencyInfo': true,
      'showOutputFrequencyInfo': true,
      'showSongListBadges': false,
      'showBitPerfectWarning': true,
    },
    'hasSeenOnboarding': true,
    'crossfadeSeconds': 0,
  },
};

class _MemoryBackupGateway implements BackupFileGateway {
  Uint8List? pickedBytes;
  Uint8List? savedBytes;
  String? savedName;
  String? savedPath = 'memory://backup';

  @override
  Future<Uint8List?> pickBackup({required int maxBytes}) async => pickedBytes;

  @override
  Future<String?> saveBackup({
    required String suggestedName,
    required Uint8List bytes,
  }) async {
    savedName = suggestedName;
    savedBytes = bytes;
    return savedPath;
  }
}
