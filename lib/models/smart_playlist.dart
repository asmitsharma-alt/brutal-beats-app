import 'song_listening_stats.dart';
import 'song_model.dart';

enum SmartPlaylistKind { recentlyAdded, mostPlayed, neverPlayed, byFolder }

/// A domain query for a generated, read-only song collection.
class SmartPlaylistQuery {
  const SmartPlaylistQuery.recentlyAdded({this.limit})
    : kind = SmartPlaylistKind.recentlyAdded,
      folderPath = null,
      assert(limit == null || limit >= 0);

  const SmartPlaylistQuery.mostPlayed({this.limit})
    : kind = SmartPlaylistKind.mostPlayed,
      folderPath = null,
      assert(limit == null || limit >= 0);

  const SmartPlaylistQuery.neverPlayed({this.limit})
    : kind = SmartPlaylistKind.neverPlayed,
      folderPath = null,
      assert(limit == null || limit >= 0);

  const SmartPlaylistQuery.byFolder(String folderPath, {this.limit})
    : kind = SmartPlaylistKind.byFolder,
      folderPath = folderPath,
      assert(folderPath != ''),
      assert(limit == null || limit >= 0);

  final SmartPlaylistKind kind;
  final String? folderPath;
  final int? limit;

  @override
  bool operator ==(Object other) {
    return other is SmartPlaylistQuery &&
        other.kind == kind &&
        other.folderPath == folderPath &&
        other.limit == limit;
  }

  @override
  int get hashCode => Object.hash(kind, folderPath, limit);
}

/// Pure filtering/ranking logic for generated library collections.
class SmartPlaylistEngine {
  const SmartPlaylistEngine();

  static final SongListeningStats _unknownStats = SongListeningStats.initial(
    DateTime.fromMillisecondsSinceEpoch(0, isUtc: true),
  );

  List<BrutalSong> resolve({
    required SmartPlaylistQuery query,
    required Iterable<BrutalSong> songs,
    required Map<String, SongListeningStats> statsBySongId,
  }) {
    final result = List<BrutalSong>.of(songs, growable: true);

    switch (query.kind) {
      case SmartPlaylistKind.recentlyAdded:
        result.sort((left, right) {
          final added = _statsFor(
            right,
            statsBySongId,
          ).firstSeenAt.compareTo(_statsFor(left, statsBySongId).firstSeenAt);
          return added != 0 ? added : _compareIdentity(left, right);
        });
        break;
      case SmartPlaylistKind.mostPlayed:
        result.removeWhere(
          (song) => _statsFor(song, statsBySongId).playCount == 0,
        );
        result.sort((left, right) {
          final leftStats = _statsFor(left, statsBySongId);
          final rightStats = _statsFor(right, statsBySongId);
          final plays = rightStats.playCount.compareTo(leftStats.playCount);
          return plays != 0 ? plays : _compareIdentity(left, right);
        });
        break;
      case SmartPlaylistKind.neverPlayed:
        result.removeWhere(
          (song) => _statsFor(song, statsBySongId).playCount != 0,
        );
        result.sort(_compareIdentity);
        break;
      case SmartPlaylistKind.byFolder:
        final target = _folderKey(query.folderPath ?? '');
        if (target.isEmpty) return const <BrutalSong>[];
        result.removeWhere((song) {
          final folder = folderFor(song);
          return folder == null || _folderKey(folder) != target;
        });
        result.sort(_compareIdentity);
        break;
    }

    final limit = query.limit;
    if (limit != null) {
      final cappedLimit = limit.clamp(0, result.length);
      if (result.length > cappedLimit) {
        result.removeRange(cappedLimit, result.length);
      }
    }
    return List<BrutalSong>.unmodifiable(result);
  }

  List<String> foldersFor(Iterable<BrutalSong> songs) {
    return List<String>.unmodifiable(songsByFolder(songs).keys);
  }

  /// Groups the complete library in one pass, avoiding one full scan for each
  /// folder when building browse catalogs.
  Map<String, List<BrutalSong>> songsByFolder(Iterable<BrutalSong> songs) {
    final groupsByKey = <String, ({String path, List<BrutalSong> songs})>{};
    for (final song in songs) {
      final folder = folderFor(song);
      if (folder == null) continue;
      final key = _folderKey(folder);
      final group = groupsByKey[key];
      if (group == null) {
        groupsByKey[key] = (path: folder, songs: <BrutalSong>[song]);
      } else {
        group.songs.add(song);
        if (_compareText(folder, group.path) < 0) {
          groupsByKey[key] = (path: folder, songs: group.songs);
        }
      }
    }

    final groups = groupsByKey.values.toList()
      ..sort((left, right) => _compareText(left.path, right.path));
    return Map<String, List<BrutalSong>>.unmodifiable(
      <String, List<BrutalSong>>{
        for (final group in groups)
          group.path: List<BrutalSong>.unmodifiable(
            group.songs..sort(_compareIdentity),
          ),
      },
    );
  }

  String? folderFor(BrutalSong song) {
    var source = song.data.trim();
    if (source.isEmpty) source = song.uri.trim();
    if (source.isEmpty) return null;

    final windowsPath = RegExp(r'^[A-Za-z]:[\\/]').hasMatch(source);
    final parsed = Uri.tryParse(source);
    if (!windowsPath && parsed != null && parsed.hasScheme) {
      if (parsed.scheme.toLowerCase() != 'file') return null;
      source = Uri.decodeComponent(parsed.path);
      if (RegExp(r'^/[A-Za-z]:/').hasMatch(source)) {
        source = source.substring(1);
      }
    }

    var normalized = source.replaceAll('\\', '/').replaceAll(RegExp('/+'), '/');
    while (normalized.length > 1 && normalized.endsWith('/')) {
      normalized = normalized.substring(0, normalized.length - 1);
    }
    final separator = normalized.lastIndexOf('/');
    if (separator < 0) return null;
    if (separator == 0) return '/';
    final folder = normalized.substring(0, separator);
    return RegExp(r'^[A-Za-z]:$').hasMatch(folder) ? '$folder/' : folder;
  }

  SongListeningStats _statsFor(
    BrutalSong song,
    Map<String, SongListeningStats> statsBySongId,
  ) {
    return statsBySongId[song.id] ?? _unknownStats;
  }

  static int _compareIdentity(BrutalSong left, BrutalSong right) {
    final title = _compareText(left.title, right.title);
    if (title != 0) return title;
    final artist = _compareText(left.artist, right.artist);
    if (artist != 0) return artist;
    final album = _compareText(left.album, right.album);
    if (album != 0) return album;
    return left.id.compareTo(right.id);
  }

  static int _compareText(String left, String right) {
    final folded = left.toLowerCase().compareTo(right.toLowerCase());
    return folded != 0 ? folded : left.compareTo(right);
  }

  static String _folderKey(String value) {
    var normalized = value
        .trim()
        .replaceAll('\\', '/')
        .replaceAll(RegExp('/+'), '/');
    while (normalized.length > 1 && normalized.endsWith('/')) {
      normalized = normalized.substring(0, normalized.length - 1);
    }
    return normalized.toLowerCase();
  }
}
