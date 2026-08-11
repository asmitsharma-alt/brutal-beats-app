import 'audio_display_settings.dart';
import 'playlist_model.dart';
import 'song_listening_stats.dart';
import 'song_model.dart';

/// Fully validated application state stored inside a [BackupArchive].
///
/// Persistent preferences are intentionally represented as typed values here
/// so restore can reject an invalid archive before changing any live state.
class AppBackupPayload {
  AppBackupPayload({
    required Set<String> favoriteIds,
    required List<String> recentlyPlayedIds,
    required List<PlaylistModel> playlists,
    required Map<String, BrutalSong> savedSongs,
    required Map<String, SongListeningStats> listeningStats,
    required this.settings,
  }) : favoriteIds = Set<String>.unmodifiable(favoriteIds),
       recentlyPlayedIds = List<String>.unmodifiable(recentlyPlayedIds),
       playlists = List<PlaylistModel>.unmodifiable(
         playlists.map(
           (playlist) => playlist.copyWith(
             songIds: List<String>.unmodifiable(playlist.songIds),
           ),
         ),
       ),
       savedSongs = Map<String, BrutalSong>.unmodifiable(savedSongs),
       listeningStats = Map<String, SongListeningStats>.unmodifiable(
         listeningStats,
       ) {
    _validatePayloadValues(
      favoriteIds: this.favoriteIds,
      recentlyPlayedIds: this.recentlyPlayedIds,
      playlists: this.playlists,
      savedSongs: this.savedSongs,
      listeningStats: this.listeningStats,
    );
  }

  factory AppBackupPayload.fromJson(Map<String, dynamic> json) {
    final favoriteList = _stringList(json, 'favorites');
    _requireUnique(favoriteList, 'favorites');
    final favoriteIds = favoriteList.toSet();
    final recentlyPlayedIds = _stringList(json, 'recentlyPlayed');
    _requireUnique(recentlyPlayedIds, 'recentlyPlayed');
    if (recentlyPlayedIds.length > 30) {
      throw const FormatException(
        'Recently played history cannot contain more than 30 songs.',
      );
    }

    final rawPlaylists = _list(json, 'playlists');
    final playlists = <PlaylistModel>[];
    final playlistIds = <String>{};
    for (var index = 0; index < rawPlaylists.length; index++) {
      final item = _mapValue(rawPlaylists[index], 'playlists[$index]');
      _validatePlaylist(item, index);
      final playlist = PlaylistModel.fromJson(item);
      if (!playlistIds.add(playlist.id)) {
        throw FormatException('Duplicate playlist id "${playlist.id}".');
      }
      playlists.add(playlist);
    }

    final savedSongs = <String, BrutalSong>{};
    for (final entry in _map(json, 'songs').entries) {
      if (entry.key.trim().isEmpty) {
        throw const FormatException('Backup song ids cannot be empty.');
      }
      final songJson = _mapValue(entry.value, 'songs.${entry.key}');
      _validateSong(songJson, entry.key);
      final song = BrutalSong.fromJson(songJson);
      if (song.id != entry.key) {
        throw FormatException(
          'Song key "${entry.key}" does not match its id "${song.id}".',
        );
      }
      savedSongs[entry.key] = song;
    }

    final listeningStats = <String, SongListeningStats>{};
    for (final entry in _map(json, 'statistics').entries) {
      if (entry.key.trim().isEmpty) {
        throw const FormatException('Backup statistic ids cannot be empty.');
      }
      final statsJson = _mapValue(entry.value, 'statistics.${entry.key}');
      _validateStats(statsJson, entry.key);
      listeningStats[entry.key] = SongListeningStats.fromJson(statsJson);
    }

    return AppBackupPayload(
      favoriteIds: favoriteIds,
      recentlyPlayedIds: recentlyPlayedIds,
      playlists: playlists,
      savedSongs: savedSongs,
      listeningStats: listeningStats,
      settings: BackupSettings.fromJson(_map(json, 'settings')),
    );
  }

  final Set<String> favoriteIds;
  final List<String> recentlyPlayedIds;
  final List<PlaylistModel> playlists;
  final Map<String, BrutalSong> savedSongs;
  final Map<String, SongListeningStats> listeningStats;
  final BackupSettings settings;

  /// Whether [song] can safely round-trip through an imported backup.
  ///
  /// This lets export code omit stale legacy snapshots instead of producing
  /// an archive that the stricter importer cannot restore.
  static bool isRestorableSongSnapshot(BrutalSong song) {
    try {
      _validateSong(song.toJson(), song.id);
      return true;
    } on FormatException {
      return false;
    }
  }

  Map<String, dynamic> toJson() {
    final sortedFavoriteIds = favoriteIds.toList()..sort();
    final sortedSongIds = savedSongs.keys.toList()..sort();
    final sortedStatsIds = listeningStats.keys.toList()..sort();
    return <String, dynamic>{
      'favorites': sortedFavoriteIds,
      'recentlyPlayed': recentlyPlayedIds,
      'playlists': playlists.map((playlist) => playlist.toJson()).toList(),
      'songs': <String, dynamic>{
        for (final songId in sortedSongIds)
          songId: savedSongs[songId]!.toJson(),
      },
      'statistics': <String, dynamic>{
        for (final songId in sortedStatsIds)
          songId: listeningStats[songId]!.toJson(),
      },
      'settings': settings.toJson(),
    };
  }
}

class BackupSettings {
  static const int maxAccentIndex = 2;
  static const int maxMusicFolderCount = 32;

  static bool isRestorableMusicFolder(String value) {
    try {
      _validatedFolderKey(value, 0);
      return true;
    } on FormatException {
      return false;
    }
  }

  BackupSettings({
    required this.isDarkMode,
    required this.accentIndex,
    required this.shuffleDefault,
    required List<String> musicFolders,
    required this.audioDisplaySettings,
    required this.hasSeenOnboarding,
    required this.crossfadeDuration,
  }) : musicFolders = List<String>.unmodifiable(musicFolders) {
    if (accentIndex < 0 || accentIndex > maxAccentIndex) {
      throw FormatException(
        'Accent index must be between 0 and $maxAccentIndex.',
      );
    }
    if (!_isValidCrossfade(crossfadeDuration)) {
      throw const FormatException(
        'Crossfade must be disabled or between 2 and 8 seconds.',
      );
    }
    if (this.musicFolders.length > maxMusicFolderCount) {
      throw FormatException(
        'A backup cannot contain more than $maxMusicFolderCount music folders.',
      );
    }
    final folderKeys = <String>{};
    for (var index = 0; index < this.musicFolders.length; index++) {
      final folder = this.musicFolders[index];
      final key = _validatedFolderKey(folder, index);
      if (!folderKeys.add(key)) {
        throw FormatException('Music folder $index is duplicated.');
      }
      if (folderKeys.any(
        (other) => other != key && _folderTreesOverlap(other, key),
      )) {
        throw FormatException(
          'Music folder $index overlaps another selected folder.',
        );
      }
    }
  }

  factory BackupSettings.fromJson(Map<String, dynamic> json) {
    final rawAudioDisplay = _map(json, 'audioDisplay');
    for (final key in const <String>[
      'showAudioInfoPanel',
      'showHiResBadge',
      'showFileFrequencyInfo',
      'showOutputFrequencyInfo',
      'showSongListBadges',
      'showBitPerfectWarning',
    ]) {
      _bool(json: rawAudioDisplay, key: key);
    }

    return BackupSettings(
      isDarkMode: _bool(json: json, key: 'darkMode'),
      accentIndex: _nonNegativeInt(json, 'accentIndex'),
      shuffleDefault: _bool(json: json, key: 'shuffleDefault'),
      musicFolders: _stringList(json, 'musicFolders'),
      audioDisplaySettings: AudioDisplaySettings.fromJson(rawAudioDisplay),
      hasSeenOnboarding: _bool(json: json, key: 'hasSeenOnboarding'),
      crossfadeDuration: Duration(
        seconds: _nonNegativeInt(json, 'crossfadeSeconds'),
      ),
    );
  }

  final bool isDarkMode;
  final int accentIndex;
  final bool shuffleDefault;
  final List<String> musicFolders;
  final AudioDisplaySettings audioDisplaySettings;
  final bool hasSeenOnboarding;
  final Duration crossfadeDuration;

  Map<String, dynamic> toJson() {
    return <String, dynamic>{
      'darkMode': isDarkMode,
      'accentIndex': accentIndex,
      'shuffleDefault': shuffleDefault,
      'musicFolders': musicFolders,
      'audioDisplay': audioDisplaySettings.toJson(),
      'hasSeenOnboarding': hasSeenOnboarding,
      'crossfadeSeconds': crossfadeDuration.inSeconds,
    };
  }

  static bool _isValidCrossfade(Duration duration) {
    if (duration == Duration.zero) return true;
    return duration.inMilliseconds == duration.inSeconds * 1000 &&
        duration.inSeconds >= 2 &&
        duration.inSeconds <= 8;
  }
}

List<Object?> _list(Map<String, dynamic> json, String key) {
  final value = json[key];
  if (value is! List<Object?>) {
    throw FormatException('Backup field "$key" must be a list.');
  }
  return value;
}

List<String> _stringList(Map<String, dynamic> json, String key) {
  final values = _list(json, key);
  final result = <String>[];
  for (var index = 0; index < values.length; index++) {
    final value = values[index];
    if (value is! String || value.trim().isEmpty) {
      throw FormatException('Backup field "$key[$index]" is invalid.');
    }
    result.add(value);
  }
  return result;
}

Map<String, dynamic> _map(Map<String, dynamic> json, String key) =>
    _mapValue(json[key], key);

Map<String, dynamic> _mapValue(Object? value, String path) {
  if (value is! Map<Object?, Object?> ||
      value.keys.any((key) => key is! String)) {
    throw FormatException('Backup field "$path" must be an object.');
  }
  return Map<String, dynamic>.from(value);
}

bool _bool({required Map<String, dynamic> json, required String key}) {
  final value = json[key];
  if (value is! bool) {
    throw FormatException('Backup field "$key" must be true or false.');
  }
  return value;
}

int _nonNegativeInt(Map<String, dynamic> json, String key) {
  final value = json[key];
  if (value is! int || value < 0) {
    throw FormatException(
      'Backup field "$key" must be a non-negative integer.',
    );
  }
  return value;
}

String _requiredString(
  Map<String, dynamic> json,
  String key, {
  bool allowEmpty = false,
}) {
  final value = json[key];
  if (value is! String || (!allowEmpty && value.trim().isEmpty)) {
    throw FormatException('Backup field "$key" must be a string.');
  }
  return value;
}

void _validatePlaylist(Map<String, dynamic> json, int index) {
  _requiredString(json, 'id');
  _requiredString(json, 'name');
  final songIds = _stringList(json, 'songIds');
  _requireUnique(songIds, 'playlists[$index].songIds');
  final createdAt = DateTime.tryParse(_requiredString(json, 'createdAt'));
  if (createdAt == null) {
    throw FormatException('Playlist $index has an invalid creation time.');
  }
}

void _validatePayloadValues({
  required Set<String> favoriteIds,
  required List<String> recentlyPlayedIds,
  required List<PlaylistModel> playlists,
  required Map<String, BrutalSong> savedSongs,
  required Map<String, SongListeningStats> listeningStats,
}) {
  if (favoriteIds.any((songId) => songId.trim().isEmpty)) {
    throw const FormatException('Favorite song ids cannot be empty.');
  }
  _requireUnique(recentlyPlayedIds, 'recentlyPlayed');
  if (recentlyPlayedIds.length > 30) {
    throw const FormatException(
      'Recently played history cannot contain more than 30 songs.',
    );
  }
  if (recentlyPlayedIds.any((songId) => songId.trim().isEmpty)) {
    throw const FormatException('Recently played song ids cannot be empty.');
  }

  final playlistIds = <String>{};
  for (var index = 0; index < playlists.length; index++) {
    final playlist = playlists[index];
    if (playlist.id.trim().isEmpty || playlist.name.trim().isEmpty) {
      throw FormatException('Playlist $index has an invalid id or name.');
    }
    if (!playlistIds.add(playlist.id)) {
      throw FormatException('Duplicate playlist id "${playlist.id}".');
    }
    _requireUnique(playlist.songIds, 'playlists[$index].songIds');
    if (playlist.songIds.any((songId) => songId.trim().isEmpty)) {
      throw FormatException('Playlist $index contains an empty song id.');
    }
  }

  for (final entry in savedSongs.entries) {
    if (entry.key.trim().isEmpty || entry.key != entry.value.id) {
      throw FormatException(
        'Saved song key "${entry.key}" does not match its song id.',
      );
    }
    _validateSong(entry.value.toJson(), entry.key);
  }

  final activeSongIds = <String>{
    ...favoriteIds,
    ...recentlyPlayedIds,
    for (final playlist in playlists) ...playlist.songIds,
    ...listeningStats.keys,
  };
  final missingSnapshots = activeSongIds.difference(savedSongs.keys.toSet());
  if (missingSnapshots.isNotEmpty) {
    throw FormatException(
      'Backup references songs without identity snapshots: '
      '${missingSnapshots.take(3).join(', ')}.',
    );
  }

  for (final entry in listeningStats.entries) {
    final stats = entry.value;
    if (entry.key.trim().isEmpty ||
        stats.playCount < 0 ||
        stats.completedCount < 0 ||
        stats.completedCount > stats.playCount ||
        stats.totalListenedDuration.isNegative ||
        (stats.lastPlayedAt?.isBefore(stats.firstSeenAt) ?? false)) {
      throw FormatException(
        'Statistics for "${entry.key}" contain invalid values.',
      );
    }
  }
}

void _requireUnique(List<String> values, String path) {
  if (values.toSet().length != values.length) {
    throw FormatException('Backup field "$path" contains duplicates.');
  }
}

void _validateSong(Map<String, dynamic> json, String songId) {
  _requiredString(json, 'id');
  _requiredString(json, 'title');
  _requiredString(json, 'artist');
  _requiredString(json, 'album');
  _nonNegativeInt(json, 'durationMs');
  _requiredString(json, 'uri', allowEmpty: true);
  _requiredString(json, 'data', allowEmpty: true);
  final artworkId = json['artworkId'];
  if (artworkId is! int) {
    throw FormatException('Song "$songId" has an invalid artwork id.');
  }
  _requiredString(json, 'fileExtension', allowEmpty: true);
  final imageUrl = _requiredString(json, 'imageUrl', allowEmpty: true).trim();
  if (imageUrl.isNotEmpty && !_isSafeArtworkUrl(imageUrl)) {
    throw FormatException('Song "$songId" has an unsupported artwork URL.');
  }
  final rawUri = json['uri'] as String;
  final rawData = json['data'] as String;
  final uri = rawUri.trim();
  final data = rawData.trim();
  if (uri.isEmpty && data.isEmpty) {
    throw FormatException('Song "$songId" has no playable source.');
  }
  // MusicService prefers `data` when it is present, so validate that exact
  // source instead of accepting a safe fallback URI beside an unsafe value.
  // Backups are user-selected input and must not be able to inject arbitrary
  // URI handlers into the platform audio player.
  final selectedSource = rawData.isNotEmpty ? rawData : rawUri;
  if (!_isSupportedPlaybackSource(selectedSource)) {
    throw FormatException('Song "$songId" has an unsupported source.');
  }
  final dateAddedMs = json['dateAddedMs'];
  if (dateAddedMs != null && (dateAddedMs is! int || dateAddedMs < 0)) {
    throw FormatException('Song "$songId" has an invalid added date.');
  }
}

bool _isSupportedPlaybackSource(String value) {
  final source = value.trim();
  if (source.isEmpty ||
      source != value ||
      source.length > 4096 ||
      source.contains('\u0000')) {
    return false;
  }
  if (source.startsWith('/') ||
      source.startsWith(r'\\') ||
      RegExp(r'^[A-Za-z]:[\\/]').hasMatch(source)) {
    return true;
  }

  final uri = Uri.tryParse(source);
  if (uri == null || !uri.hasScheme) return false;
  return switch (uri.scheme.toLowerCase()) {
    'https' => uri.host.isNotEmpty && uri.userInfo.isEmpty,
    'http' =>
      uri.host.isNotEmpty &&
          uri.userInfo.isEmpty &&
          _isAllowedCleartextMediaHost(uri.host),
    'file' =>
      uri.path.isNotEmpty &&
          uri.path.startsWith('/') &&
          uri.host.isEmpty &&
          uri.userInfo.isEmpty &&
          !uri.hasPort &&
          !uri.hasQuery &&
          !uri.hasFragment,
    'content' => uri.hasAuthority && uri.path.isNotEmpty,
    'asset' => uri.path.isNotEmpty || uri.hasAuthority,
    _ => false,
  };
}

bool _isSafeArtworkUrl(String value) {
  final uri = Uri.tryParse(value);
  return uri != null &&
      uri.scheme.toLowerCase() == 'https' &&
      uri.host.isNotEmpty &&
      uri.userInfo.isEmpty;
}

bool _isAllowedCleartextMediaHost(String value) {
  final host = value.toLowerCase();
  for (final domain in const <String>{
    'jiosaavn.com',
    'saavn.com',
    'saavncdn.com',
    'jiocdn.com',
    'jiomedia.com',
  }) {
    if (host == domain || host.endsWith('.$domain')) return true;
  }
  return false;
}

void _validateStats(Map<String, dynamic> json, String songId) {
  if (json['version'] is! int || json['version'] != 1) {
    throw FormatException(
      'Statistics for "$songId" use an unsupported version.',
    );
  }
  final playCount = _nonNegativeInt(json, 'playCount');
  final completedCount = _nonNegativeInt(json, 'completedCount');
  if (completedCount > playCount) {
    throw FormatException(
      'Statistics for "$songId" contain more completions than plays.',
    );
  }
  _nonNegativeInt(json, 'totalListenedMs');
  final firstSeenAt = DateTime.tryParse(_requiredString(json, 'firstSeenAt'));
  if (firstSeenAt == null) {
    throw FormatException('Statistics for "$songId" have an invalid date.');
  }
  final lastPlayedAt = json['lastPlayedAt'];
  if (lastPlayedAt != null &&
      (lastPlayedAt is! String || DateTime.tryParse(lastPlayedAt) == null)) {
    throw FormatException(
      'Statistics for "$songId" have an invalid last-played date.',
    );
  }
  if (lastPlayedAt is String &&
      DateTime.parse(lastPlayedAt).isBefore(firstSeenAt)) {
    throw FormatException(
      'Statistics for "$songId" were played before they were first seen.',
    );
  }
}

String _validatedFolderKey(String value, int index) {
  final trimmed = value.trim();
  if (trimmed.isEmpty || trimmed.length > 1024 || trimmed.contains('\u0000')) {
    throw FormatException('Music folder $index is invalid.');
  }
  final withForwardSlashes = trimmed.replaceAll('\\', '/');
  if (withForwardSlashes.startsWith('//')) {
    throw FormatException('Music folder $index cannot be a network root.');
  }
  var normalized = withForwardSlashes.replaceAll(RegExp('/+'), '/');
  while (normalized.length > 1 && normalized.endsWith('/')) {
    normalized = normalized.substring(0, normalized.length - 1);
  }
  final isUnixAbsolute = normalized.startsWith('/');
  final isWindowsAbsolute = RegExp(r'^[A-Za-z]:/').hasMatch(normalized);
  if (!isUnixAbsolute) {
    if (!isWindowsAbsolute) {
      throw FormatException('Music folder $index must be an absolute path.');
    }
  }
  final lower = normalized.toLowerCase();
  final isRoot = normalized == '/' || RegExp(r'^[a-z]:/?$').hasMatch(lower);
  const broadAndroidRoots = <String>{
    '/sdcard',
    '/storage',
    '/storage/emulated',
    '/storage/emulated/0',
    '/storage/self/primary',
  };
  final segments = normalized.split('/');
  if (isRoot ||
      broadAndroidRoots.contains(lower) ||
      segments.any((segment) => segment == '.' || segment == '..')) {
    throw FormatException('Music folder $index is too broad or unsafe.');
  }
  return lower;
}

bool _folderTreesOverlap(String first, String second) {
  return first.startsWith('$second/') || second.startsWith('$first/');
}
