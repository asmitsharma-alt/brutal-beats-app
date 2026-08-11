import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../models/playlist_model.dart';
import '../models/smart_playlist.dart';
import '../models/song_model.dart';
import '../providers/music_provider.dart';
import '../theme/app_theme.dart';
import '../widgets/artwork_tile.dart';
import '../widgets/brutal_button.dart';
import '../widgets/operation_feedback.dart';
import 'smart_playlist_screen.dart';

class PlaylistScreen extends StatelessWidget {
  const PlaylistScreen({super.key});

  @override
  Widget build(BuildContext context) {
    final (palette, playlists) = context.select(
      (MusicProvider music) => (music.activePalette, music.playlists),
    );

    return ListView.builder(
      padding: const EdgeInsets.fromLTRB(18, 14, 18, 130),
      itemCount: 1 + (playlists.isEmpty ? 1 : playlists.length),
      itemBuilder: (context, index) {
        if (index == 0) {
          return Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                children: [
                  Expanded(
                    child: Text(
                      'Playlists',
                      style: Theme.of(context).textTheme.headlineLarge,
                    ),
                  ),
                  BrutalButton(
                    icon: Icons.query_stats_rounded,
                    semanticLabel: 'Open listening statistics',
                    backgroundColor: palette.pink,
                    compact: true,
                    onPressed: () => Navigator.of(context).push(
                      MaterialPageRoute<void>(
                        builder: (_) => const ListeningStatsScreen(),
                      ),
                    ),
                  ),
                  const SizedBox(width: 8),
                  BrutalButton(
                    icon: Icons.add_rounded,
                    label: 'New',
                    backgroundColor: palette.green,
                    onPressed: () => _showCreatePlaylistDialog(context),
                  ),
                ],
              ),
              const SizedBox(height: 16),
              const _AutoMixPanel(),
              const SizedBox(height: 24),
              Text(
                'Your mixes',
                style: Theme.of(context).textTheme.headlineSmall,
              ),
              const SizedBox(height: 12),
            ],
          );
        }

        if (playlists.isEmpty) {
          return Container(
            padding: const EdgeInsets.all(24),
            decoration: BoxDecoration(
              color: palette.orange,
              border: Border.all(color: Colors.black, width: 4),
              borderRadius: BorderRadius.circular(26),
              boxShadow: AppTheme.hardShadow,
            ),
            child: const Column(
              children: [
                Icon(Icons.queue_music_rounded, size: 60, color: Colors.black),
                SizedBox(height: 10),
                Text(
                  'Make a mixtape',
                  textAlign: TextAlign.center,
                  style: TextStyle(
                    color: Colors.black,
                    fontSize: 25,
                    fontWeight: FontWeight.w900,
                  ),
                ),
                SizedBox(height: 8),
                Text(
                  'Create a playlist, then add songs from any song card.',
                  textAlign: TextAlign.center,
                  style: TextStyle(
                    color: Colors.black,
                    fontWeight: FontWeight.w800,
                  ),
                ),
              ],
            ),
          );
        }

        final playlist = playlists[index - 1];
        return _PlaylistCard(
          key: ValueKey<String>('playlist-${playlist.id}'),
          playlist: playlist,
        );
      },
    );
  }

  Future<void> _showCreatePlaylistDialog(BuildContext context) async {
    final music = context.read<MusicProvider>();
    final palette = music.activePalette;

    await showDialog<void>(
      context: context,
      builder: (_) => _CreatePlaylistDialog(music: music, palette: palette),
    );
  }
}

class _CreatePlaylistDialog extends StatefulWidget {
  const _CreatePlaylistDialog({required this.music, required this.palette});

  final MusicProvider music;
  final BrutalPalette palette;

  @override
  State<_CreatePlaylistDialog> createState() => _CreatePlaylistDialogState();
}

class _CreatePlaylistDialogState extends State<_CreatePlaylistDialog> {
  late final TextEditingController _controller = TextEditingController();
  bool _saving = false;

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  Future<void> _create() async {
    if (_saving || _controller.text.trim().isEmpty) return;
    setState(() => _saving = true);
    try {
      await widget.music.createPlaylist(_controller.text);
    } catch (error) {
      if (!mounted) return;
      setState(() => _saving = false);
      showOperationFailure(
        context,
        action: 'Could not create playlist',
        error: error,
      );
      return;
    }
    if (mounted) Navigator.pop(context);
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      backgroundColor: widget.palette.yellow,
      shape: RoundedRectangleBorder(
        side: const BorderSide(color: Colors.black, width: 4),
        borderRadius: BorderRadius.circular(24),
      ),
      title: const Text(
        'New playlist',
        style: TextStyle(color: Colors.black, fontWeight: FontWeight.w900),
      ),
      content: TextField(
        controller: _controller,
        autofocus: true,
        enabled: !_saving,
        style: const TextStyle(
          color: Colors.black,
          fontWeight: FontWeight.w900,
        ),
        decoration: const InputDecoration(
          hintText: 'Road trip bangers',
          hintStyle: TextStyle(color: Colors.black54),
          enabledBorder: OutlineInputBorder(
            borderSide: BorderSide(color: Colors.black, width: 3),
          ),
          focusedBorder: OutlineInputBorder(
            borderSide: BorderSide(color: Colors.black, width: 4),
          ),
        ),
        onSubmitted: (_) => _create(),
      ),
      actions: [
        BrutalButton(
          icon: Icons.close_rounded,
          label: 'Cancel',
          backgroundColor: widget.palette.surface,
          compact: true,
          onPressed: _saving ? null : () => Navigator.pop(context),
        ),
        BrutalButton(
          icon: Icons.check_rounded,
          label: _saving ? 'Saving…' : 'Create',
          backgroundColor: widget.palette.green,
          compact: true,
          onPressed: _saving ? null : _create,
        ),
      ],
    );
  }
}

class _AutoMixPanel extends StatelessWidget {
  const _AutoMixPanel();

  @override
  Widget build(BuildContext context) {
    final summary = context.select(
      (MusicProvider music) => (
        music.activePalette,
        music.songs,
        music.mediaCatalogRevision,
        music.smartPlaylistFolders.length,
      ),
    );
    final palette = summary.$1;
    final songs = summary.$2;
    final folderCount = summary.$4;
    final stats = context.read<MusicProvider>().listeningStatsBySongId;
    var mostPlayedCount = 0;
    for (final song in songs) {
      if ((stats[song.id]?.playCount ?? 0) > 0) mostPlayedCount++;
    }
    final neverPlayedCount = songs.length - mostPlayedCount;

    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: palette.surface,
        border: Border.all(color: Colors.black, width: 4),
        borderRadius: BorderRadius.circular(26),
        boxShadow: AppTheme.hardShadow,
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Row(
            children: [
              Icon(Icons.auto_awesome_rounded, color: Colors.black),
              SizedBox(width: 8),
              Expanded(
                child: Text(
                  'Auto mixes',
                  style: TextStyle(
                    color: Colors.black,
                    fontSize: 22,
                    fontWeight: FontWeight.w900,
                  ),
                ),
              ),
              Text(
                'LIVE',
                style: TextStyle(
                  color: Colors.black,
                  fontSize: 11,
                  fontWeight: FontWeight.w900,
                  letterSpacing: 1.5,
                ),
              ),
            ],
          ),
          const SizedBox(height: 12),
          _AutoMixButton(
            title: 'Recently added',
            subtitle: '${songs.length} tracks',
            icon: Icons.fiber_new_rounded,
            color: palette.yellow,
            onTap: () => _openSmartPlaylist(
              context,
              title: 'Recently added',
              query: const SmartPlaylistQuery.recentlyAdded(),
              icon: Icons.fiber_new_rounded,
            ),
          ),
          const SizedBox(height: 10),
          _AutoMixButton(
            title: 'Most played',
            subtitle: '$mostPlayedCount tracks',
            icon: Icons.local_fire_department_rounded,
            color: palette.orange,
            onTap: () => _openSmartPlaylist(
              context,
              title: 'Most played',
              query: const SmartPlaylistQuery.mostPlayed(),
              icon: Icons.local_fire_department_rounded,
            ),
          ),
          const SizedBox(height: 10),
          _AutoMixButton(
            title: 'Never played',
            subtitle: '$neverPlayedCount tracks',
            icon: Icons.hearing_disabled_rounded,
            color: palette.cyan,
            onTap: () => _openSmartPlaylist(
              context,
              title: 'Never played',
              query: const SmartPlaylistQuery.neverPlayed(),
              icon: Icons.hearing_disabled_rounded,
            ),
          ),
          const SizedBox(height: 10),
          _AutoMixButton(
            title: 'By folder',
            subtitle: '$folderCount folders',
            icon: Icons.folder_copy_rounded,
            color: palette.purple,
            onTap: () => Navigator.of(context).push(
              MaterialPageRoute<void>(
                builder: (_) => const FolderSmartPlaylistsScreen(),
              ),
            ),
          ),
        ],
      ),
    );
  }

  void _openSmartPlaylist(
    BuildContext context, {
    required String title,
    required SmartPlaylistQuery query,
    required IconData icon,
  }) {
    Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) =>
            SmartPlaylistScreen(title: title, query: query, icon: icon),
      ),
    );
  }
}

class _AutoMixButton extends StatelessWidget {
  const _AutoMixButton({
    required this.title,
    required this.subtitle,
    required this.icon,
    required this.color,
    required this.onTap,
  });

  final String title;
  final String subtitle;
  final IconData icon;
  final Color color;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return Semantics(
      button: true,
      label: '$title, $subtitle',
      child: Material(
        color: Colors.transparent,
        child: InkWell(
          borderRadius: BorderRadius.circular(16),
          onTap: onTap,
          child: Ink(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
            decoration: BoxDecoration(
              color: color,
              border: Border.all(color: Colors.black, width: 3),
              borderRadius: BorderRadius.circular(16),
            ),
            child: Row(
              children: [
                Icon(icon, color: Colors.black, size: 28),
                const SizedBox(width: 10),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        title,
                        style: const TextStyle(
                          color: Colors.black,
                          fontSize: 16,
                          fontWeight: FontWeight.w900,
                        ),
                      ),
                      Text(
                        subtitle,
                        style: const TextStyle(
                          color: Colors.black,
                          fontSize: 12,
                          fontWeight: FontWeight.w800,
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
      ),
    );
  }
}

class _PlaylistCard extends StatefulWidget {
  const _PlaylistCard({super.key, required this.playlist});

  final PlaylistModel playlist;

  @override
  State<_PlaylistCard> createState() => _PlaylistCardState();
}

class _PlaylistCardState extends State<_PlaylistCard> {
  bool _expanded = false;

  @override
  Widget build(BuildContext context) {
    final catalogState = context.select(
      (MusicProvider music) =>
          (music.activePalette, music.mediaCatalogRevision),
    );
    final palette = catalogState.$1;
    final songs = context.read<MusicProvider>().songsForPlaylist(
      widget.playlist,
    );

    return Container(
      margin: const EdgeInsets.only(bottom: 18),
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: palette.cyan,
        border: Border.all(color: Colors.black, width: 4),
        borderRadius: BorderRadius.circular(26),
        boxShadow: AppTheme.hardShadow,
      ),
      child: Material(
        color: Colors.transparent,
        child: ExpansionTile(
          tilePadding: EdgeInsets.zero,
          childrenPadding: const EdgeInsets.only(top: 12),
          iconColor: Colors.black,
          collapsedIconColor: Colors.black,
          onExpansionChanged: (expanded) {
            if (_expanded != expanded) setState(() => _expanded = expanded);
          },
          title: Text(
            widget.playlist.name,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: const TextStyle(
              color: Colors.black,
              fontSize: 22,
              fontWeight: FontWeight.w900,
            ),
          ),
          subtitle: Text(
            '${songs.length} songs',
            style: const TextStyle(
              color: Colors.black,
              fontWeight: FontWeight.w900,
            ),
          ),
          children: [
            Row(
              children: [
                Expanded(
                  child: BrutalButton(
                    icon: Icons.play_arrow_rounded,
                    label: 'Play',
                    backgroundColor: palette.green,
                    compact: true,
                    onPressed: songs.isEmpty
                        ? null
                        : () => runOperationWithFeedback(
                            context,
                            action: 'Could not play the playlist',
                            operation: () => context
                                .read<MusicProvider>()
                                .playSong(songs.first, queue: songs),
                          ),
                  ),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: BrutalButton(
                    icon: Icons.library_add_rounded,
                    label: 'Add',
                    backgroundColor: palette.yellow,
                    compact: true,
                    onPressed: () => _showSongPicker(context, widget.playlist),
                  ),
                ),
                const SizedBox(width: 10),
                BrutalButton(
                  icon: Icons.delete_rounded,
                  backgroundColor: palette.pink,
                  compact: true,
                  onPressed: () async {
                    try {
                      await context.read<MusicProvider>().deletePlaylist(
                        widget.playlist.id,
                      );
                    } catch (error) {
                      if (!context.mounted) return;
                      showOperationFailure(
                        context,
                        action: 'Could not delete playlist',
                        error: error,
                      );
                    }
                  },
                ),
              ],
            ),
            const SizedBox(height: 14),
            if (_expanded && songs.isEmpty)
              Container(
                width: double.infinity,
                padding: const EdgeInsets.all(14),
                decoration: BoxDecoration(
                  color: palette.surface,
                  border: Border.all(color: Colors.black, width: 3),
                  borderRadius: BorderRadius.circular(18),
                ),
                child: const Text(
                  'This playlist is ready for trouble.',
                  textAlign: TextAlign.center,
                  style: TextStyle(
                    color: Colors.black,
                    fontWeight: FontWeight.w900,
                  ),
                ),
              )
            else if (_expanded)
              for (final song in songs)
                _PlaylistSongRow(
                  song: song,
                  playlist: widget.playlist,
                  queue: songs,
                ),
          ],
        ),
      ),
    );
  }

  Future<void> _showSongPicker(
    BuildContext context,
    PlaylistModel playlist,
  ) async {
    await showModalBottomSheet<void>(
      context: context,
      useSafeArea: true,
      backgroundColor: Colors.transparent,
      builder: (sheetContext) {
        return ChangeNotifierProvider.value(
          value: context.read<MusicProvider>(),
          child: _SongPickerSheet(playlist: playlist),
        );
      },
    );
  }
}

class _SongPickerSheet extends StatelessWidget {
  const _SongPickerSheet({required this.playlist});

  final PlaylistModel playlist;

  @override
  Widget build(BuildContext context) {
    final view = context.select(
      (MusicProvider music) =>
          (music.activePalette, music.playlists, music.songs),
    );
    final palette = view.$1;
    final playlists = view.$2;
    final songs = view.$3;
    final currentPlaylist = playlists.firstWhere(
      (item) => item.id == playlist.id,
      orElse: () => playlist,
    );

    return Container(
      key: const ValueKey('song-picker-sheet'),
      margin: const EdgeInsets.all(12),
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: palette.yellow,
        border: Border.all(color: Colors.black, width: 4),
        borderRadius: BorderRadius.circular(28),
        boxShadow: AppTheme.hardShadow,
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            'Add to ${currentPlaylist.name}',
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: const TextStyle(
              color: Colors.black,
              fontSize: 24,
              fontWeight: FontWeight.w900,
            ),
          ),
          const SizedBox(height: 12),
          Expanded(
            child: ListView.separated(
              itemCount: songs.length,
              separatorBuilder: (context, index) => const SizedBox(height: 10),
              itemBuilder: (context, index) {
                final song = songs[index];
                final added = currentPlaylist.songIds.contains(song.id);
                return Container(
                  padding: const EdgeInsets.all(10),
                  decoration: BoxDecoration(
                    color: palette.surface,
                    border: Border.all(color: Colors.black, width: 3),
                    borderRadius: BorderRadius.circular(18),
                  ),
                  child: Row(
                    children: [
                      ArtworkTile(song: song, size: 48),
                      const SizedBox(width: 10),
                      Expanded(
                        child: Text(
                          song.title,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(
                            color: Colors.black,
                            fontWeight: FontWeight.w900,
                          ),
                        ),
                      ),
                      BrutalButton(
                        icon: added ? Icons.check_rounded : Icons.add_rounded,
                        backgroundColor: added ? palette.green : palette.cyan,
                        compact: true,
                        onPressed: added
                            ? null
                            : () async {
                                try {
                                  await context
                                      .read<MusicProvider>()
                                      .addSongToPlaylist(
                                        currentPlaylist.id,
                                        song,
                                      );
                                } catch (error) {
                                  if (!context.mounted) return;
                                  showOperationFailure(
                                    context,
                                    action: 'Could not add song to playlist',
                                    error: error,
                                  );
                                }
                              },
                      ),
                    ],
                  ),
                );
              },
            ),
          ),
        ],
      ),
    );
  }
}

class _PlaylistSongRow extends StatelessWidget {
  const _PlaylistSongRow({
    required this.song,
    required this.playlist,
    required this.queue,
  });

  final BrutalSong song;
  final PlaylistModel playlist;
  final List<BrutalSong> queue;

  @override
  Widget build(BuildContext context) {
    final palette = context.select(
      (MusicProvider music) => music.activePalette,
    );

    return Container(
      margin: const EdgeInsets.only(bottom: 10),
      padding: const EdgeInsets.all(10),
      decoration: BoxDecoration(
        color: palette.surface,
        border: Border.all(color: Colors.black, width: 3),
        borderRadius: BorderRadius.circular(18),
      ),
      child: Row(
        children: [
          ArtworkTile(song: song, size: 48, fallbackColor: palette.orange),
          const SizedBox(width: 10),
          Expanded(
            child: GestureDetector(
              onTap: () => runOperationWithFeedback(
                context,
                action: 'Could not play the track',
                operation: () =>
                    context.read<MusicProvider>().playSong(song, queue: queue),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    song.title,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                      color: Colors.black,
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
                ],
              ),
            ),
          ),
          BrutalButton(
            icon: Icons.remove_rounded,
            backgroundColor: palette.pink,
            compact: true,
            onPressed: () async {
              try {
                await context.read<MusicProvider>().removeSongFromPlaylist(
                  playlist.id,
                  song.id,
                );
              } catch (error) {
                if (!context.mounted) return;
                showOperationFailure(
                  context,
                  action: 'Could not remove song from playlist',
                  error: error,
                );
              }
            },
          ),
        ],
      ),
    );
  }
}
