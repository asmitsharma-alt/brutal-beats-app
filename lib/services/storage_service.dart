import 'dart:convert';
import 'dart:io';
import 'dart:isolate';
import 'dart:math';
import 'dart:typed_data';

import 'package:shared_preferences/shared_preferences.dart';

import '../models/audio_display_settings.dart';
import '../models/backup_payload.dart';
import '../models/playback_snapshot.dart';
import '../models/playlist_model.dart';
import '../models/song_listening_stats.dart';
import '../models/song_model.dart';

const int _legacySplitPlaybackSnapshotSchemaVersion = 2;
const int _playbackSnapshotSchemaVersion = 3;
const String _playbackQueueEncoding = 'gzip+base64';
const int _backupRestoreJournalSchemaVersion = 1;
const String _backupRestoreJournalFormat = 'brutal-beats-restore-journal';
final Random _playbackSnapshotRandom = Random.secure();

class StorageService {
  /// Firm ceiling for the gzip member stored inside a playback queue record.
  static const int maxPlaybackSnapshotCompressedBytes = 8 * 1024 * 1024;

  /// Firm ceiling for queue JSON produced by playback snapshot decompression.
  static const int maxPlaybackSnapshotDecompressedBytes = 16 * 1024 * 1024;

  static const _favoritesKey = 'favorites';
  static const _recentKey = 'recently_played';
  static const _playlistsKey = 'playlists';
  static const _darkModeKey = 'dark_mode';
  static const _accentIndexKey = 'accent_index';
  static const _shuffleDefaultKey = 'shuffle_default';
  static const _musicFoldersKey = 'music_folders';
  static const _playbackSnapshotKey = 'playback_snapshot';
  static const _playbackQueueSnapshotKey = 'playback_queue_snapshot_v2';
  static const _playbackIndexSnapshotKey = 'playback_index_snapshot_v2';
  static const _audioDisplaySettingsKey = 'audio_display_settings';
  static const _hasSeenOnboardingKey = 'has_seen_onboarding';
  static const _savedSongsKey = 'saved_song_snapshots';
  static const _listeningStatsKey = 'song_listening_stats';
  static const _crossfadeSecondsKey = 'crossfade_seconds';
  static const _backupRestoreJournalKey = 'backup_restore_journal_v1';

  Future<Set<String>> loadFavorites() => _loadOrDefault(
    <String>{},
    (prefs) => (prefs.getStringList(_favoritesKey) ?? const <String>[]).toSet(),
  );

  Future<void> saveFavorites(Set<String> ids) async {
    final snapshot = ids.toList(growable: false);
    final prefs = await SharedPreferences.getInstance();
    await _requireSaved(
      prefs.setStringList(_favoritesKey, snapshot),
      _favoritesKey,
    );
  }

  Future<List<String>> loadRecentlyPlayed() => _loadOrDefault(
    <String>[],
    (prefs) => prefs.getStringList(_recentKey) ?? <String>[],
  );

  Future<void> saveRecentlyPlayed(List<String> ids) async {
    final snapshot = List<String>.of(ids, growable: false);
    final prefs = await SharedPreferences.getInstance();
    await _requireSaved(prefs.setStringList(_recentKey, snapshot), _recentKey);
  }

  Future<List<PlaylistModel>> loadPlaylists() =>
      _loadOrDefault(<PlaylistModel>[], (prefs) {
        final payload = prefs.getString(_playlistsKey);
        if (payload == null || payload.isEmpty) return <PlaylistModel>[];
        final decoded = jsonDecode(payload);
        if (decoded is! List) return <PlaylistModel>[];

        final playlists = <PlaylistModel>[];
        for (final item in decoded) {
          if (item is! Map<Object?, Object?>) continue;
          try {
            playlists.add(
              PlaylistModel.fromJson(Map<String, dynamic>.from(item)),
            );
          } catch (_) {
            // Keep valid playlists when one persisted record is malformed.
          }
        }
        return playlists;
      });

  Future<void> savePlaylists(List<PlaylistModel> playlists) async {
    final payload = jsonEncode(playlists.map((item) => item.toJson()).toList());
    final prefs = await SharedPreferences.getInstance();
    await _requireSaved(prefs.setString(_playlistsKey, payload), _playlistsKey);
  }

  Future<Map<String, BrutalSong>> loadSavedSongs() =>
      _loadOrDefault(<String, BrutalSong>{}, (prefs) {
        final payload = prefs.getString(_savedSongsKey);
        if (payload == null || payload.isEmpty) return <String, BrutalSong>{};
        final decoded = jsonDecode(payload);
        if (decoded is! Map<Object?, Object?>) return <String, BrutalSong>{};

        final songs = <String, BrutalSong>{};
        for (final entry in decoded.entries) {
          final key = entry.key;
          final value = entry.value;
          if (key is! String || value is! Map<Object?, Object?>) continue;
          try {
            songs[key] = BrutalSong.fromJson(Map<String, dynamic>.from(value));
          } catch (_) {
            // Keep valid song snapshots when one record is malformed.
          }
        }
        return songs;
      });

  Future<void> saveSavedSongs(Map<String, BrutalSong> songs) async {
    final payload = jsonEncode({
      for (final entry in songs.entries) entry.key: entry.value.toJson(),
    });
    final prefs = await SharedPreferences.getInstance();
    await _requireSaved(
      prefs.setString(_savedSongsKey, payload),
      _savedSongsKey,
    );
  }

  Future<Map<String, SongListeningStats>> loadListeningStats() =>
      _loadOrDefault(<String, SongListeningStats>{}, (prefs) {
        final payload = prefs.getString(_listeningStatsKey);
        if (payload == null || payload.isEmpty) {
          return <String, SongListeningStats>{};
        }
        final decoded = jsonDecode(payload);
        Object? records = decoded;
        if (decoded is Map<Object?, Object?> &&
            decoded['version'] is num &&
            decoded.containsKey('songs')) {
          records = decoded['songs'];
        }

        final stats = <String, SongListeningStats>{};
        void addRecord(Object? rawId, Object? rawStats) {
          if (rawId is! String || rawId.trim().isEmpty) return;
          if (rawStats is! Map<Object?, Object?>) return;
          try {
            stats[rawId] = SongListeningStats.fromJson(
              Map<String, dynamic>.from(rawStats),
            );
          } catch (_) {
            // Keep valid listening history when one record is malformed.
          }
        }

        if (records is Map<Object?, Object?>) {
          for (final entry in records.entries) {
            addRecord(entry.key, entry.value);
          }
        } else if (records is List<Object?>) {
          // Migrate an early list-shaped schema if it appears in the wild.
          for (final record in records) {
            if (record is! Map<Object?, Object?>) continue;
            addRecord(record['songId'] ?? record['id'], record);
          }
        }
        return stats;
      });

  Future<void> saveListeningStats(
    Map<String, SongListeningStats> statsBySongId,
  ) async {
    final snapshot = Map<String, SongListeningStats>.of(statsBySongId);
    final payload = await Isolate.run(() {
      final songIds = snapshot.keys.toList()..sort();
      return jsonEncode(<String, Object?>{
        'version': 1,
        'songs': <String, Object?>{
          for (final songId in songIds) songId: snapshot[songId]!.toJson(),
        },
      });
    });
    final prefs = await SharedPreferences.getInstance();
    await _requireSaved(
      prefs.setString(_listeningStatsKey, payload),
      _listeningStatsKey,
    );
  }

  Future<bool> loadDarkMode() =>
      _loadOrDefault(false, (prefs) => prefs.getBool(_darkModeKey) ?? false);

  Future<void> saveDarkMode(bool value) async {
    final prefs = await SharedPreferences.getInstance();
    await _requireSaved(prefs.setBool(_darkModeKey, value), _darkModeKey);
  }

  Future<int> loadAccentIndex() =>
      _loadOrDefault(0, (prefs) => prefs.getInt(_accentIndexKey) ?? 0);

  Future<void> saveAccentIndex(int value) async {
    final prefs = await SharedPreferences.getInstance();
    await _requireSaved(prefs.setInt(_accentIndexKey, value), _accentIndexKey);
  }

  Future<bool> loadShuffleDefault() => _loadOrDefault(
    false,
    (prefs) => prefs.getBool(_shuffleDefaultKey) ?? false,
  );

  Future<void> saveShuffleDefault(bool value) async {
    final prefs = await SharedPreferences.getInstance();
    await _requireSaved(
      prefs.setBool(_shuffleDefaultKey, value),
      _shuffleDefaultKey,
    );
  }

  Future<Duration> loadCrossfadeDuration() =>
      _loadOrDefault(Duration.zero, (prefs) {
        final seconds = prefs.getInt(_crossfadeSecondsKey) ?? 0;
        return seconds == 0 || (seconds >= 2 && seconds <= 8)
            ? Duration(seconds: seconds)
            : Duration.zero;
      });

  Future<void> saveCrossfadeDuration(Duration value) async {
    final seconds = value.inSeconds;
    final isWholeSecond = value.inMilliseconds == seconds * 1000;
    if (!isWholeSecond || (seconds != 0 && (seconds < 2 || seconds > 8))) {
      throw ArgumentError.value(
        value,
        'value',
        'Crossfade must be disabled or between 2 and 8 whole seconds.',
      );
    }
    final prefs = await SharedPreferences.getInstance();
    await _requireSaved(
      prefs.setInt(_crossfadeSecondsKey, seconds),
      _crossfadeSecondsKey,
    );
  }

  Future<List<String>> loadMusicFolders() => _loadOrDefault(
    <String>[],
    (prefs) => prefs.getStringList(_musicFoldersKey) ?? <String>[],
  );

  Future<void> saveMusicFolders(List<String> paths) async {
    final snapshot = List<String>.of(paths, growable: false);
    final prefs = await SharedPreferences.getInstance();
    await _requireSaved(
      prefs.setStringList(_musicFoldersKey, snapshot),
      _musicFoldersKey,
    );
  }

  Future<PlaybackSnapshot?> loadPlaybackSnapshot() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final queuePayload = prefs.getString(_playbackQueueSnapshotKey);
      final indexPayload = prefs.getString(_playbackIndexSnapshotKey);
      final legacyPayload = prefs.getString(_playbackSnapshotKey);
      final decoded = await Isolate.run(
        () => _decodePlaybackSnapshot(
          queuePayload: queuePayload,
          indexPayload: indexPayload,
          legacyPayload: legacyPayload,
        ),
      );
      if (decoded == null) return null;

      // Migrate the original single-JSON record and tokenless v2 split record
      // only after they have decoded. Migration remains best effort so a
      // preferences write failure never prevents an otherwise valid queue
      // from being restored.
      if (decoded.needsFullMigration && decoded.snapshot.queue.isNotEmpty) {
        try {
          await savePlaybackQueueSnapshot(
            decoded.snapshot,
            queueRevision: decoded.queueRevision,
          );
        } catch (_) {
          // The intact legacy record remains available for the next launch.
        }
      } else if (decoded.indexNeedsRepair &&
          decoded.snapshot.queue.isNotEmpty) {
        try {
          await savePlaybackSnapshotIndex(
            currentIndex: decoded.snapshot.currentIndex,
            queueRevision: decoded.queueRevision,
            queueWriteToken: decoded.queueWriteToken!,
          );
        } catch (_) {
          // The queue record carries an embedded fallback index.
        }
      }
      return decoded.snapshot;
    } catch (error) {
      if (_isMalformedPersistedValue(error)) return null;
      rethrow;
    }
  }

  /// Backward-compatible full-snapshot API for simple callers.
  ///
  /// Performance-sensitive callers should pass their logical queue revision
  /// to [savePlaybackQueueSnapshot] and use [savePlaybackSnapshotIndex] while
  /// that revision is unchanged.
  Future<void> savePlaybackSnapshot(PlaybackSnapshot snapshot) async {
    await savePlaybackQueueSnapshot(snapshot, queueRevision: 0);
  }

  /// Writes the queue once for [queueRevision], followed by its small index.
  ///
  /// Queue JSON encoding and gzip compression happen off the UI isolate. The
  /// queue record also embeds [PlaybackSnapshot.currentIndex], so an
  /// interrupted two-key write still restores a consistent queue position.
  /// The returned identity token must accompany later index-only writes for
  /// this exact queue record.
  Future<String> savePlaybackQueueSnapshot(
    PlaybackSnapshot snapshot, {
    required int queueRevision,
  }) async {
    if (queueRevision < 0) {
      throw ArgumentError.value(
        queueRevision,
        'queueRevision',
        'Queue revision must be non-negative.',
      );
    }
    final queue = snapshot.queue;
    final currentIndex = queue.isEmpty
        ? 0
        : snapshot.currentIndex.clamp(0, queue.length - 1);
    final queueWriteToken = _newPlaybackQueueWriteToken();
    final payload = await Isolate.run(
      () => _encodePlaybackQueueSnapshot(
        queue: queue,
        currentIndex: currentIndex,
        queueRevision: queueRevision,
        queueWriteToken: queueWriteToken,
      ),
    );
    final prefs = await SharedPreferences.getInstance();
    await _requireSaved(
      prefs.setString(_playbackQueueSnapshotKey, payload),
      _playbackQueueSnapshotKey,
    );
    await _savePlaybackSnapshotIndex(
      prefs,
      currentIndex: currentIndex,
      queueRevision: queueRevision,
      queueWriteToken: queueWriteToken,
    );
    await _requireSaved(
      prefs.remove(_playbackSnapshotKey),
      _playbackSnapshotKey,
    );
    return queueWriteToken;
  }

  /// Updates playback position without re-encoding or rewriting the queue.
  ///
  /// [queueWriteToken] must be the token returned by the successful full queue
  /// write. Restore ignores an index whose revision or token does not match.
  Future<void> savePlaybackSnapshotIndex({
    required int currentIndex,
    required int queueRevision,
    required String queueWriteToken,
  }) async {
    if (currentIndex < 0) {
      throw ArgumentError.value(
        currentIndex,
        'currentIndex',
        'Current index must be non-negative.',
      );
    }
    if (queueRevision < 0) {
      throw ArgumentError.value(
        queueRevision,
        'queueRevision',
        'Queue revision must be non-negative.',
      );
    }
    if (!_isValidPlaybackQueueWriteToken(queueWriteToken)) {
      throw ArgumentError.value(
        queueWriteToken,
        'queueWriteToken',
        'Queue write token is invalid.',
      );
    }
    final prefs = await SharedPreferences.getInstance();
    await _savePlaybackSnapshotIndex(
      prefs,
      currentIndex: currentIndex,
      queueRevision: queueRevision,
      queueWriteToken: queueWriteToken,
    );
  }

  Future<void> clearPlaybackSnapshot() async {
    final prefs = await SharedPreferences.getInstance();
    final results = await Future.wait(<Future<bool>>[
      prefs.remove(_playbackQueueSnapshotKey),
      prefs.remove(_playbackIndexSnapshotKey),
      prefs.remove(_playbackSnapshotKey),
    ]);
    if (results.every((result) => result)) return;
    throw StateError('Could not clear the persisted playback snapshot.');
  }

  Future<void> _savePlaybackSnapshotIndex(
    SharedPreferences prefs, {
    required int currentIndex,
    required int queueRevision,
    required String queueWriteToken,
  }) {
    final payload = jsonEncode(<String, Object?>{
      'version': _playbackSnapshotSchemaVersion,
      'queueRevision': queueRevision,
      'queueWriteToken': queueWriteToken,
      'currentIndex': currentIndex,
    });
    return _requireSaved(
      prefs.setString(_playbackIndexSnapshotKey, payload),
      _playbackIndexSnapshotKey,
    );
  }

  Future<AudioDisplaySettings> loadAudioDisplaySettings() => _loadOrDefault(
    const AudioDisplaySettings(),
    (prefs) {
      final payload = prefs.getString(_audioDisplaySettingsKey);
      if (payload == null || payload.isEmpty) {
        return const AudioDisplaySettings();
      }
      final decoded = jsonDecode(payload);
      if (decoded is! Map<Object?, Object?>) {
        return const AudioDisplaySettings();
      }
      return AudioDisplaySettings.fromJson(Map<String, dynamic>.from(decoded));
    },
  );

  Future<void> saveAudioDisplaySettings(AudioDisplaySettings settings) async {
    final prefs = await SharedPreferences.getInstance();
    await _requireSaved(
      prefs.setString(_audioDisplaySettingsKey, jsonEncode(settings.toJson())),
      _audioDisplaySettingsKey,
    );
  }

  Future<bool> loadHasSeenOnboarding() => _loadOrDefault(
    false,
    (prefs) => prefs.getBool(_hasSeenOnboardingKey) ?? false,
  );

  Future<void> saveHasSeenOnboarding(bool value) async {
    final prefs = await SharedPreferences.getInstance();
    await _requireSaved(
      prefs.setBool(_hasSeenOnboardingKey, value),
      _hasSeenOnboardingKey,
    );
  }

  /// Persists all restorable sections. Callers should retain the previous
  /// payload and write it back if one of these platform writes fails.
  Future<void> saveBackupPayload(AppBackupPayload payload) async {
    await saveFavorites(payload.favoriteIds);
    await saveRecentlyPlayed(payload.recentlyPlayedIds);
    await savePlaylists(payload.playlists);
    await saveSavedSongs(payload.savedSongs);
    await saveListeningStats(payload.listeningStats);
    await saveDarkMode(payload.settings.isDarkMode);
    await saveAccentIndex(payload.settings.accentIndex);
    await saveShuffleDefault(payload.settings.shuffleDefault);
    await saveMusicFolders(payload.settings.musicFolders);
    await saveAudioDisplaySettings(payload.settings.audioDisplaySettings);
    await saveHasSeenOnboarding(payload.settings.hasSeenOnboarding);
    await saveCrossfadeDuration(payload.settings.crossfadeDuration);
  }

  /// Atomically stages the last known-good application state before a
  /// multi-key backup restore starts.
  ///
  /// The payload is round-trip validated before the single journal record is
  /// persisted. An existing journal is never overwritten: it represents an
  /// older interrupted restore that must be recovered first.
  Future<void> stageBackupRestore(AppBackupPayload previousPayload) async {
    final journal = await Isolate.run(
      () => _encodeBackupRestoreJournal(previousPayload),
    );
    final prefs = await SharedPreferences.getInstance();
    if (prefs.containsKey(_backupRestoreJournalKey)) {
      throw StateError(
        'An interrupted backup restore must be recovered before another '
        'restore can start.',
      );
    }
    await _requireSaved(
      prefs.setString(_backupRestoreJournalKey, journal),
      _backupRestoreJournalKey,
    );
  }

  /// Rolls an interrupted restore back before callers load persisted state.
  ///
  /// The journal is cleared only after every payload key has been restored.
  /// Decode and write failures intentionally leave it available for retry on
  /// the next startup.
  Future<bool> recoverInterruptedBackupRestore() async {
    final prefs = await SharedPreferences.getInstance();
    final journal = prefs.getString(_backupRestoreJournalKey);
    if (journal == null) return false;
    final previousPayload = await Isolate.run(
      () => _decodeBackupRestoreJournal(journal),
    );
    await saveBackupPayload(previousPayload);
    await _clearBackupRestoreJournal(prefs);
    return true;
  }

  /// Commits a completed restore, or completes a successful runtime rollback.
  Future<void> clearBackupRestoreJournal() async {
    final prefs = await SharedPreferences.getInstance();
    await _clearBackupRestoreJournal(prefs);
  }

  Future<void> _clearBackupRestoreJournal(SharedPreferences prefs) =>
      _requireSaved(
        prefs.remove(_backupRestoreJournalKey),
        _backupRestoreJournalKey,
      );

  Future<T> _loadOrDefault<T>(
    T fallback,
    T Function(SharedPreferences prefs) read,
  ) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      return read(prefs);
    } catch (error) {
      if (_isMalformedPersistedValue(error)) return fallback;
      rethrow;
    }
  }

  Future<void> _requireSaved(Future<bool> operation, String key) async {
    if (await operation) return;
    throw StateError('Could not persist application setting "$key".');
  }
}

bool _isMalformedPersistedValue(Object error) {
  return error is FormatException ||
      error is TypeError ||
      error is ArgumentError;
}

String _encodeBackupRestoreJournal(AppBackupPayload previousPayload) {
  final validated = AppBackupPayload.fromJson(previousPayload.toJson());
  final journal = jsonEncode(<String, Object?>{
    'format': _backupRestoreJournalFormat,
    'schemaVersion': _backupRestoreJournalSchemaVersion,
    'previousPayload': validated.toJson(),
  });
  // Validate the exact encoded record that will be written, rather than only
  // trusting the in-memory source object.
  _decodeBackupRestoreJournal(journal);
  return journal;
}

AppBackupPayload _decodeBackupRestoreJournal(String journal) {
  final decoded = jsonDecode(journal);
  if (decoded is! Map<Object?, Object?> ||
      decoded.keys.any((key) => key is! String)) {
    throw const FormatException('Backup restore journal is invalid.');
  }
  final record = Map<String, dynamic>.from(decoded);
  if (record['format'] != _backupRestoreJournalFormat ||
      record['schemaVersion'] is! int ||
      record['schemaVersion'] != _backupRestoreJournalSchemaVersion) {
    throw const FormatException(
      'Backup restore journal uses an unsupported format.',
    );
  }
  final rawPayload = record['previousPayload'];
  if (rawPayload is! Map<Object?, Object?> ||
      rawPayload.keys.any((key) => key is! String)) {
    throw const FormatException('Backup restore journal payload is invalid.');
  }
  return AppBackupPayload.fromJson(Map<String, dynamic>.from(rawPayload));
}

class _DecodedPlaybackSnapshot {
  const _DecodedPlaybackSnapshot({
    required this.snapshot,
    required this.queueRevision,
    required this.queueWriteToken,
    required this.needsFullMigration,
    required this.indexNeedsRepair,
  });

  final PlaybackSnapshot snapshot;
  final int queueRevision;
  final String? queueWriteToken;
  final bool needsFullMigration;
  final bool indexNeedsRepair;
}

String _encodePlaybackQueueSnapshot({
  required List<BrutalSong> queue,
  required int currentIndex,
  required int queueRevision,
  required String queueWriteToken,
}) {
  final queueJson = jsonEncode(<String, Object?>{
    'version': _playbackSnapshotSchemaVersion,
    'queueRevision': queueRevision,
    'queueWriteToken': queueWriteToken,
    'currentIndex': currentIndex,
    'queue': <Object?>[for (final song in queue) song.toJson()],
  });
  final queueBytes = utf8.encode(queueJson);
  if (queueBytes.length > StorageService.maxPlaybackSnapshotDecompressedBytes) {
    throw StateError('Playback queue snapshot is too large.');
  }
  final compressed = gzip.encode(queueBytes);
  if (compressed.length > StorageService.maxPlaybackSnapshotCompressedBytes) {
    throw StateError('Compressed playback queue snapshot is too large.');
  }
  return jsonEncode(<String, Object?>{
    'version': _playbackSnapshotSchemaVersion,
    'encoding': _playbackQueueEncoding,
    'data': base64Encode(compressed),
  });
}

_DecodedPlaybackSnapshot? _decodePlaybackSnapshot({
  required String? queuePayload,
  required String? indexPayload,
  required String? legacyPayload,
}) {
  final split = _decodeSplitPlaybackSnapshot(queuePayload, indexPayload);
  if (split != null) return split;

  if (legacyPayload == null || legacyPayload.isEmpty) return null;
  try {
    final decoded = jsonDecode(legacyPayload);
    if (decoded is! Map<Object?, Object?>) return null;
    return _DecodedPlaybackSnapshot(
      snapshot: PlaybackSnapshot.fromJson(Map<String, dynamic>.from(decoded)),
      queueRevision: 0,
      queueWriteToken: null,
      needsFullMigration: true,
      indexNeedsRepair: false,
    );
  } catch (_) {
    return null;
  }
}

_DecodedPlaybackSnapshot? _decodeSplitPlaybackSnapshot(
  String? queuePayload,
  String? indexPayload,
) {
  if (queuePayload == null || queuePayload.isEmpty) return null;
  try {
    final envelope = jsonDecode(queuePayload);
    if (envelope is! Map<Object?, Object?> ||
        envelope['encoding'] != _playbackQueueEncoding ||
        envelope['data'] is! String) {
      return null;
    }
    final schemaVersion = _playbackSnapshotVersion(envelope['version']);
    if (schemaVersion == null) return null;
    final encodedData = envelope['data'] as String;
    final maxEncodedCharacters =
        ((StorageService.maxPlaybackSnapshotCompressedBytes + 2) ~/ 3) * 4;
    if (encodedData.length > maxEncodedCharacters) return null;
    final compressed = base64Decode(encodedData);
    if (compressed.length > StorageService.maxPlaybackSnapshotCompressedBytes) {
      return null;
    }
    final queueJson = utf8.decode(_gzipDecodePlaybackSnapshot(compressed));
    final decodedQueue = jsonDecode(queueJson);
    if (decodedQueue is! Map<Object?, Object?> ||
        decodedQueue['version'] != schemaVersion ||
        decodedQueue['queue'] is! List<Object?>) {
      return null;
    }
    final queueRevision = _nonNegativeInt(decodedQueue['queueRevision']);
    if (queueRevision == null) return null;
    final queueWriteToken = schemaVersion == _playbackSnapshotSchemaVersion
        ? _playbackQueueWriteToken(decodedQueue['queueWriteToken'])
        : null;
    if (schemaVersion == _playbackSnapshotSchemaVersion &&
        queueWriteToken == null) {
      return null;
    }

    final embeddedIndex = _nonNegativeInt(decodedQueue['currentIndex']) ?? 0;
    var requestedIndex = embeddedIndex;
    var indexNeedsRepair = true;
    if (indexPayload != null && indexPayload.isNotEmpty) {
      try {
        final decodedIndex = jsonDecode(indexPayload);
        if (decodedIndex is Map<Object?, Object?> &&
            decodedIndex['version'] == schemaVersion &&
            _nonNegativeInt(decodedIndex['queueRevision']) == queueRevision &&
            (schemaVersion == _legacySplitPlaybackSnapshotSchemaVersion ||
                _playbackQueueWriteToken(decodedIndex['queueWriteToken']) ==
                    queueWriteToken)) {
          final storedIndex = _nonNegativeInt(decodedIndex['currentIndex']);
          if (storedIndex != null) {
            requestedIndex = storedIndex;
            indexNeedsRepair = false;
          }
        }
      } catch (_) {
        // Use the queue record's embedded index.
      }
    }

    final snapshotJson = Map<String, dynamic>.from(decodedQueue);
    snapshotJson['currentIndex'] = requestedIndex;
    final snapshot = PlaybackSnapshot.fromJson(snapshotJson);
    if (snapshot.currentIndex != requestedIndex) indexNeedsRepair = true;
    return _DecodedPlaybackSnapshot(
      snapshot: snapshot,
      queueRevision: queueRevision,
      queueWriteToken: queueWriteToken,
      needsFullMigration:
          schemaVersion == _legacySplitPlaybackSnapshotSchemaVersion,
      indexNeedsRepair: indexNeedsRepair,
    );
  } catch (_) {
    return null;
  }
}

Uint8List _gzipDecodePlaybackSnapshot(Uint8List compressed) {
  final output = _BoundedPlaybackSnapshotSink(
    StorageService.maxPlaybackSnapshotDecompressedBytes,
  );
  gzip.decoder.startChunkedConversion(output)
    ..add(compressed)
    ..close();
  return output.takeBytes();
}

final class _BoundedPlaybackSnapshotSink extends ByteConversionSink {
  _BoundedPlaybackSnapshotSink(this.maxBytes);

  final int maxBytes;
  final BytesBuilder _bytes = BytesBuilder(copy: false);
  bool _closed = false;

  @override
  void add(List<int> chunk) {
    addSlice(chunk, 0, chunk.length, false);
  }

  @override
  void addSlice(List<int> chunk, int start, int end, bool isLast) {
    if (_closed) return;
    RangeError.checkValidRange(start, end, chunk.length);
    final chunkLength = end - start;
    if (chunkLength > maxBytes - _bytes.length) {
      _closed = true;
      throw const FormatException(
        'Playback queue snapshot expands beyond the size limit.',
      );
    }
    if (chunk is Uint8List) {
      _bytes.add(Uint8List.sublistView(chunk, start, end));
    } else {
      _bytes.add(chunk.sublist(start, end));
    }
    if (isLast) close();
  }

  @override
  void close() {
    _closed = true;
  }

  Uint8List takeBytes() => _bytes.takeBytes();
}

int? _nonNegativeInt(Object? value) {
  if (value is! int || value < 0) return null;
  return value;
}

int? _playbackSnapshotVersion(Object? value) {
  return switch (value) {
    _legacySplitPlaybackSnapshotSchemaVersion ||
    _playbackSnapshotSchemaVersion => value as int,
    _ => null,
  };
}

String _newPlaybackQueueWriteToken() {
  final bytes = List<int>.generate(
    16,
    (_) => _playbackSnapshotRandom.nextInt(256),
    growable: false,
  );
  return base64UrlEncode(bytes).replaceAll('=', '');
}

String? _playbackQueueWriteToken(Object? value) {
  return value is String && _isValidPlaybackQueueWriteToken(value)
      ? value
      : null;
}

bool _isValidPlaybackQueueWriteToken(String value) {
  if (value.length != 22) return false;
  for (final codeUnit in value.codeUnits) {
    final isDigit = codeUnit >= 0x30 && codeUnit <= 0x39;
    final isUppercase = codeUnit >= 0x41 && codeUnit <= 0x5a;
    final isLowercase = codeUnit >= 0x61 && codeUnit <= 0x7a;
    if (!isDigit &&
        !isUppercase &&
        !isLowercase &&
        codeUnit != 0x2d &&
        codeUnit != 0x5f) {
      return false;
    }
  }
  return true;
}
