import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../models/smart_playlist.dart';
import '../models/song_listening_stats.dart';
import '../models/song_model.dart';
import '../providers/music_provider.dart';
import '../theme/app_theme.dart';
import '../widgets/artwork_tile.dart';
import '../widgets/brutal_button.dart';
import '../widgets/operation_feedback.dart';

class SmartPlaylistScreen extends StatelessWidget {
  const SmartPlaylistScreen({
    super.key,
    required this.title,
    required this.query,
    required this.icon,
  });

  final String title;
  final SmartPlaylistQuery query;
  final IconData icon;

  @override
  Widget build(BuildContext context) {
    final music = context.watch<MusicProvider>();
    final songs = music.smartPlaylistSongs(query);
    final palette = music.activePalette;

    return Scaffold(
      backgroundColor: Theme.of(context).scaffoldBackgroundColor,
      body: SafeArea(
        child: Column(
          children: [
            _PageHeader(title: title, color: palette.yellow),
            Expanded(
              child: songs.isEmpty
                  ? _EmptySmartPlaylist(title: title, color: palette.orange)
                  : ListView.builder(
                      padding: const EdgeInsets.fromLTRB(18, 10, 18, 28),
                      itemCount: songs.length + 1,
                      itemBuilder: (context, index) {
                        if (index == 0) {
                          return _SmartPlaylistHero(
                            title: title,
                            icon: icon,
                            count: songs.length,
                            color: palette.green,
                            onPlay: () => runOperationWithFeedback(
                              context,
                              action: 'Could not play the smart playlist',
                              operation: () =>
                                  music.playSong(songs.first, queue: songs),
                            ),
                          );
                        }
                        final song = songs[index - 1];
                        return _SmartSongTile(
                          song: song,
                          index: index - 1,
                          queue: songs,
                          stats: music.listeningStatsFor(song.id),
                          kind: query.kind,
                        );
                      },
                    ),
            ),
          ],
        ),
      ),
    );
  }
}

class FolderSmartPlaylistsScreen extends StatelessWidget {
  const FolderSmartPlaylistsScreen({super.key});

  @override
  Widget build(BuildContext context) {
    final music = context.watch<MusicProvider>();
    final folders = music.smartPlaylistFolders;
    final palette = music.activePalette;

    return Scaffold(
      backgroundColor: Theme.of(context).scaffoldBackgroundColor,
      body: SafeArea(
        child: Column(
          children: [
            _PageHeader(title: 'By folder', color: palette.purple),
            Expanded(
              child: folders.isEmpty
                  ? _EmptySmartPlaylist(
                      title: 'No folders found',
                      color: palette.orange,
                    )
                  : ListView.builder(
                      padding: const EdgeInsets.fromLTRB(18, 10, 18, 28),
                      itemCount: folders.length,
                      itemBuilder: (context, index) {
                        final folder = folders[index];
                        return _FolderCard(
                          path: folder,
                          color: <Color>[
                            palette.cyan,
                            palette.green,
                            palette.orange,
                            palette.pink,
                          ][index % 4],
                        );
                      },
                    ),
            ),
          ],
        ),
      ),
    );
  }
}

class ListeningStatsScreen extends StatefulWidget {
  const ListeningStatsScreen({super.key});

  @override
  State<ListeningStatsScreen> createState() => _ListeningStatsScreenState();
}

class _ListeningStatsScreenState extends State<ListeningStatsScreen> {
  _ListeningStatsDataKey? _cachedDataKey;
  _ListeningStatsViewData? _cachedViewData;

  @override
  Widget build(BuildContext context) {
    final selection = context.select<MusicProvider, _ListeningStatsSelection>(
      _ListeningStatsSelection.capture,
    );
    final dataKey = selection.dataKey;
    if (_cachedDataKey != dataKey) {
      final nextData = _ListeningStatsViewData.build(
        songs: context.read<MusicProvider>().catalogReferencedSongs,
        stats: context.read<MusicProvider>().listeningStatsBySongId,
      );
      _cachedDataKey = dataKey;
      _cachedViewData = nextData;
    }
    final data = _cachedViewData!;

    return Scaffold(
      backgroundColor: Theme.of(context).scaffoldBackgroundColor,
      body: SafeArea(
        child: Column(
          children: [
            _PageHeader(
              title: 'Listening stats',
              color: selection.palette.pink,
            ),
            Expanded(
              child: ListView.builder(
                padding: const EdgeInsets.fromLTRB(18, 10, 18, 28),
                itemCount: data.songs.length + 2,
                itemBuilder: (context, index) {
                  if (index == 0) {
                    return _StatsSummary(
                      listened: data.listened,
                      playCount: data.playCount,
                      completedCount: data.completedCount,
                      playedSongs: data.playedSongs,
                      color: selection.palette.yellow,
                    );
                  }
                  if (index == 1) {
                    return Padding(
                      padding: const EdgeInsets.only(bottom: 12),
                      child: Text(
                        'Every track',
                        style: Theme.of(context).textTheme.headlineSmall,
                      ),
                    );
                  }
                  final song = data.songs[index - 2];
                  return _SmartSongTile(
                    song: song,
                    index: index - 2,
                    queue: data.songs,
                    stats: data.stats[song.id],
                    kind: SmartPlaylistKind.mostPlayed,
                    showFullStats: true,
                  );
                },
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// The provider emits notifications for playback, artwork, output-device, and
/// settings changes that do not affect this screen. Selecting a compact data
/// key keeps those notifications from rebuilding and re-sorting the library.
///
/// Listening counters are monotonic during normal playback. Restore/library
/// replacement paths advance [MusicProvider.mediaCatalogRevision], so the
/// statistics revision detects duration-only updates without scanning or
/// copying the full map for unrelated provider notifications.
class _ListeningStatsDataKey {
  const _ListeningStatsDataKey({
    required this.owner,
    required this.catalogRevision,
    required this.statsRevision,
  });

  factory _ListeningStatsDataKey.capture(MusicProvider music) {
    return _ListeningStatsDataKey(
      owner: music,
      catalogRevision: music.mediaCatalogRevision,
      statsRevision: music.listeningStatsRevision,
    );
  }

  final MusicProvider owner;
  final int catalogRevision;
  final int statsRevision;

  @override
  bool operator ==(Object other) {
    return other is _ListeningStatsDataKey &&
        identical(owner, other.owner) &&
        catalogRevision == other.catalogRevision &&
        statsRevision == other.statsRevision;
  }

  @override
  int get hashCode =>
      Object.hash(identityHashCode(owner), catalogRevision, statsRevision);
}

class _ListeningStatsSelection {
  const _ListeningStatsSelection({
    required this.dataKey,
    required this.palette,
  });

  factory _ListeningStatsSelection.capture(MusicProvider music) {
    return _ListeningStatsSelection(
      dataKey: _ListeningStatsDataKey.capture(music),
      palette: music.activePalette,
    );
  }

  final _ListeningStatsDataKey dataKey;
  final BrutalPalette palette;

  @override
  bool operator ==(Object other) {
    return other is _ListeningStatsSelection &&
        dataKey == other.dataKey &&
        palette == other.palette;
  }

  @override
  int get hashCode => Object.hash(dataKey, palette);
}

class _ListeningStatsViewData {
  const _ListeningStatsViewData({
    required this.songs,
    required this.stats,
    required this.playCount,
    required this.completedCount,
    required this.listened,
    required this.playedSongs,
  });

  factory _ListeningStatsViewData.build({
    required List<BrutalSong> songs,
    required Map<String, SongListeningStats> stats,
  }) {
    var playCount = 0;
    var completedCount = 0;
    var listenedMicroseconds = 0;
    var playedSongs = 0;
    for (final value in stats.values) {
      playCount += value.playCount;
      completedCount += value.completedCount;
      listenedMicroseconds += value.totalListenedDuration.inMicroseconds;
      if (value.playCount > 0) playedSongs++;
    }
    final rankedSongs = <_RankedListeningStatsSong>[
      for (final song in songs)
        _RankedListeningStatsSong(
          song: song,
          stats: stats[song.id],
          normalizedTitle: song.title.toLowerCase(),
        ),
    ]..sort(_compareRankedListeningStatsSongs);
    return _ListeningStatsViewData(
      songs: List<BrutalSong>.unmodifiable(
        rankedSongs.map((ranked) => ranked.song),
      ),
      stats: stats,
      playCount: playCount,
      completedCount: completedCount,
      listened: Duration(microseconds: listenedMicroseconds),
      playedSongs: playedSongs,
    );
  }

  final List<BrutalSong> songs;
  final Map<String, SongListeningStats> stats;
  final int playCount;
  final int completedCount;
  final Duration listened;
  final int playedSongs;
}

class _RankedListeningStatsSong {
  const _RankedListeningStatsSong({
    required this.song,
    required this.stats,
    required this.normalizedTitle,
  });

  final BrutalSong song;
  final SongListeningStats? stats;
  final String normalizedTitle;
}

int _compareRankedListeningStatsSongs(
  _RankedListeningStatsSong left,
  _RankedListeningStatsSong right,
) {
  final plays = (right.stats?.playCount ?? 0).compareTo(
    left.stats?.playCount ?? 0,
  );
  if (plays != 0) return plays;
  final listened = (right.stats?.totalListenedDuration ?? Duration.zero)
      .compareTo(left.stats?.totalListenedDuration ?? Duration.zero);
  if (listened != 0) return listened;
  return left.normalizedTitle.compareTo(right.normalizedTitle);
}

class _PageHeader extends StatelessWidget {
  const _PageHeader({required this.title, required this.color});

  final String title;
  final Color color;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(12, 10, 18, 6),
      child: Row(
        children: [
          BrutalButton(
            icon: Icons.arrow_back_rounded,
            semanticLabel: 'Go back',
            backgroundColor: color,
            compact: true,
            onPressed: () => Navigator.of(context).pop(),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Text(
              title,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: Theme.of(context).textTheme.headlineMedium,
            ),
          ),
        ],
      ),
    );
  }
}

class _SmartPlaylistHero extends StatelessWidget {
  const _SmartPlaylistHero({
    required this.title,
    required this.icon,
    required this.count,
    required this.color,
    required this.onPlay,
  });

  final String title;
  final IconData icon;
  final int count;
  final Color color;
  final VoidCallback onPlay;

  @override
  Widget build(BuildContext context) {
    return Container(
      margin: const EdgeInsets.only(bottom: 20),
      padding: const EdgeInsets.all(18),
      decoration: BoxDecoration(
        color: color,
        border: Border.all(color: Colors.black, width: 4),
        borderRadius: BorderRadius.circular(26),
        boxShadow: AppTheme.hardShadow,
      ),
      child: Row(
        children: [
          Container(
            width: 64,
            height: 64,
            decoration: BoxDecoration(
              color: Colors.white,
              border: Border.all(color: Colors.black, width: 3),
              borderRadius: BorderRadius.circular(18),
            ),
            child: Icon(icon, size: 34, color: Colors.black),
          ),
          const SizedBox(width: 14),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  title,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    color: Colors.black,
                    fontSize: 22,
                    fontWeight: FontWeight.w900,
                  ),
                ),
                Text(
                  '$count ${count == 1 ? 'track' : 'tracks'} · updates itself',
                  style: const TextStyle(
                    color: Colors.black,
                    fontWeight: FontWeight.w800,
                  ),
                ),
              ],
            ),
          ),
          BrutalButton(
            icon: Icons.play_arrow_rounded,
            semanticLabel: 'Play $title',
            backgroundColor: Colors.white,
            compact: true,
            onPressed: onPlay,
          ),
        ],
      ),
    );
  }
}

class _SmartSongTile extends StatelessWidget {
  const _SmartSongTile({
    required this.song,
    required this.index,
    required this.queue,
    required this.stats,
    required this.kind,
    this.showFullStats = false,
  });

  final BrutalSong song;
  final int index;
  final List<BrutalSong> queue;
  final SongListeningStats? stats;
  final SmartPlaylistKind kind;
  final bool showFullStats;

  @override
  Widget build(BuildContext context) {
    final palette = context.select(
      (MusicProvider music) => music.activePalette,
    );
    final colors = <Color>[
      palette.cyan,
      palette.orange,
      palette.purple,
      palette.green,
    ];
    return Semantics(
      button: true,
      label: 'Play ${song.title} by ${song.artist}',
      child: InkWell(
        borderRadius: BorderRadius.circular(20),
        onTap: () => runOperationWithFeedback(
          context,
          action: 'Could not play the track',
          operation: () =>
              context.read<MusicProvider>().playSong(song, queue: queue),
        ),
        child: Container(
          margin: const EdgeInsets.only(bottom: 12),
          padding: const EdgeInsets.all(10),
          decoration: BoxDecoration(
            color: colors[index % colors.length],
            border: Border.all(color: Colors.black, width: 3),
            borderRadius: BorderRadius.circular(20),
            boxShadow: AppTheme.hardShadow,
          ),
          child: Row(
            children: [
              ArtworkTile(song: song, size: 54, fallbackColor: Colors.white),
              const SizedBox(width: 10),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      song.title,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        color: Colors.black,
                        fontSize: 16,
                        fontWeight: FontWeight.w900,
                      ),
                    ),
                    Text(
                      song.artist,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        color: Colors.black,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                    const SizedBox(height: 3),
                    Text(
                      _statsLabel(stats, kind, showFullStats: showFullStats),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        color: Colors.black,
                        fontSize: 11,
                        fontWeight: FontWeight.w900,
                      ),
                    ),
                  ],
                ),
              ),
              const Icon(Icons.play_arrow_rounded, color: Colors.black),
            ],
          ),
        ),
      ),
    );
  }
}

class _FolderCard extends StatelessWidget {
  const _FolderCard({required this.path, required this.color});

  final String path;
  final Color color;

  @override
  Widget build(BuildContext context) {
    final title = _folderName(path);
    return Semantics(
      button: true,
      label: 'Open folder playlist $title',
      child: InkWell(
        borderRadius: BorderRadius.circular(22),
        onTap: () => Navigator.of(context).push(
          MaterialPageRoute<void>(
            builder: (_) => SmartPlaylistScreen(
              title: title,
              query: SmartPlaylistQuery.byFolder(path),
              icon: Icons.folder_open_rounded,
            ),
          ),
        ),
        child: Container(
          margin: const EdgeInsets.only(bottom: 14),
          padding: const EdgeInsets.all(14),
          decoration: BoxDecoration(
            color: color,
            border: Border.all(color: Colors.black, width: 4),
            borderRadius: BorderRadius.circular(22),
            boxShadow: AppTheme.hardShadow,
          ),
          child: Row(
            children: [
              const Icon(Icons.folder_rounded, color: Colors.black, size: 34),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      title,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        color: Colors.black,
                        fontSize: 18,
                        fontWeight: FontWeight.w900,
                      ),
                    ),
                    Text(
                      path,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        color: Colors.black,
                        fontSize: 11,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  ],
                ),
              ),
              const Icon(Icons.chevron_right_rounded, color: Colors.black),
            ],
          ),
        ),
      ),
    );
  }
}

class _StatsSummary extends StatelessWidget {
  const _StatsSummary({
    required this.listened,
    required this.playCount,
    required this.completedCount,
    required this.playedSongs,
    required this.color,
  });

  final Duration listened;
  final int playCount;
  final int completedCount;
  final int playedSongs;
  final Color color;

  @override
  Widget build(BuildContext context) {
    return Container(
      margin: const EdgeInsets.only(bottom: 22),
      padding: const EdgeInsets.all(18),
      decoration: BoxDecoration(
        color: color,
        border: Border.all(color: Colors.black, width: 4),
        borderRadius: BorderRadius.circular(26),
        boxShadow: AppTheme.hardShadow,
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Text(
            'YOUR LISTENING TAPE',
            style: TextStyle(
              color: Colors.black,
              fontSize: 13,
              fontWeight: FontWeight.w900,
              letterSpacing: 1.8,
            ),
          ),
          const SizedBox(height: 8),
          Text(
            _longDuration(listened),
            style: const TextStyle(
              color: Colors.black,
              fontSize: 34,
              fontWeight: FontWeight.w900,
              height: 1,
            ),
          ),
          const Text(
            'total listening time',
            style: TextStyle(color: Colors.black, fontWeight: FontWeight.w800),
          ),
          const SizedBox(height: 16),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              _MetricChip(value: '$playCount', label: 'plays'),
              _MetricChip(value: '$completedCount', label: 'finished'),
              _MetricChip(value: '$playedSongs', label: 'tracks heard'),
            ],
          ),
        ],
      ),
    );
  }
}

class _MetricChip extends StatelessWidget {
  const _MetricChip({required this.value, required this.label});

  final String value;
  final String label;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 7),
      decoration: BoxDecoration(
        color: Colors.white,
        border: Border.all(color: Colors.black, width: 3),
        borderRadius: BorderRadius.circular(12),
      ),
      child: Text(
        '$value $label',
        style: const TextStyle(
          color: Colors.black,
          fontWeight: FontWeight.w900,
        ),
      ),
    );
  }
}

class _EmptySmartPlaylist extends StatelessWidget {
  const _EmptySmartPlaylist({required this.title, required this.color});

  final String title;
  final Color color;

  @override
  Widget build(BuildContext context) {
    return Center(
      child: SingleChildScrollView(
        padding: const EdgeInsets.all(22),
        child: Container(
          padding: const EdgeInsets.all(24),
          decoration: BoxDecoration(
            color: color,
            border: Border.all(color: Colors.black, width: 4),
            borderRadius: BorderRadius.circular(26),
            boxShadow: AppTheme.hardShadow,
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const Icon(
                Icons.auto_awesome_rounded,
                size: 56,
                color: Colors.black,
              ),
              const SizedBox(height: 10),
              Text(
                title,
                textAlign: TextAlign.center,
                style: const TextStyle(
                  color: Colors.black,
                  fontSize: 22,
                  fontWeight: FontWeight.w900,
                ),
              ),
              const SizedBox(height: 6),
              const Text(
                'This mix will fill itself as your library and listening history grow.',
                textAlign: TextAlign.center,
                style: TextStyle(
                  color: Colors.black,
                  fontWeight: FontWeight.w800,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

String _statsLabel(
  SongListeningStats? stats,
  SmartPlaylistKind kind, {
  required bool showFullStats,
}) {
  final value = stats;
  if (value == null) return 'Not played yet';
  if (showFullStats || kind == SmartPlaylistKind.mostPlayed) {
    return '${value.playCount} plays · ${_longDuration(value.totalListenedDuration)} listened';
  }
  if (kind == SmartPlaylistKind.recentlyAdded) {
    return 'Added ${_shortDate(value.firstSeenAt)}';
  }
  if (kind == SmartPlaylistKind.neverPlayed) return 'Ready for a first spin';
  return value.playCount == 0 ? 'Not played yet' : '${value.playCount} plays';
}

String _shortDate(DateTime value) {
  final local = value.toLocal();
  return '${local.year}-${local.month.toString().padLeft(2, '0')}-'
      '${local.day.toString().padLeft(2, '0')}';
}

String _longDuration(Duration duration) {
  final totalMinutes = duration.inMinutes;
  final hours = totalMinutes ~/ 60;
  final minutes = totalMinutes % 60;
  if (hours > 0) return '${hours}h ${minutes}m';
  if (minutes > 0) return '${minutes}m';
  return '${duration.inSeconds}s';
}

String _folderName(String path) {
  final normalized = path.replaceAll('\\', '/');
  final segments = normalized.split('/').where((part) => part.isNotEmpty);
  return segments.isEmpty ? path : segments.last;
}
