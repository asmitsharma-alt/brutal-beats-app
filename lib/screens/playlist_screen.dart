import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../models/playlist_model.dart';
import '../models/song_model.dart';
import '../providers/music_provider.dart';
import '../theme/app_theme.dart';
import '../widgets/artwork_tile.dart';
import '../widgets/brutal_button.dart';

class PlaylistScreen extends StatelessWidget {
  const PlaylistScreen({super.key});

  @override
  Widget build(BuildContext context) {
    final music = context.watch<MusicProvider>();
    final palette = music.activePalette;

    return ListView(
      padding: const EdgeInsets.fromLTRB(18, 14, 18, 130),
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
              icon: Icons.add_rounded,
              label: 'New',
              backgroundColor: palette.green,
              onPressed: () => _showCreatePlaylistDialog(context),
            ),
          ],
        ),
        const SizedBox(height: 16),
        if (music.playlists.isEmpty)
          Container(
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
          )
        else
          for (final playlist in music.playlists)
            _PlaylistCard(playlist: playlist),
      ],
    );
  }

  Future<void> _showCreatePlaylistDialog(BuildContext context) async {
    final controller = TextEditingController();
    final music = context.read<MusicProvider>();
    final palette = music.activePalette;

    await showDialog<void>(
      context: context,
      builder: (dialogContext) {
        return AlertDialog(
          backgroundColor: palette.yellow,
          shape: RoundedRectangleBorder(
            side: const BorderSide(color: Colors.black, width: 4),
            borderRadius: BorderRadius.circular(24),
          ),
          title: const Text(
            'New playlist',
            style: TextStyle(color: Colors.black, fontWeight: FontWeight.w900),
          ),
          content: TextField(
            controller: controller,
            autofocus: true,
            style: const TextStyle(fontWeight: FontWeight.w900),
            decoration: const InputDecoration(
              hintText: 'Road trip bangers',
              enabledBorder: OutlineInputBorder(
                borderSide: BorderSide(color: Colors.black, width: 3),
              ),
              focusedBorder: OutlineInputBorder(
                borderSide: BorderSide(color: Colors.black, width: 4),
              ),
            ),
          ),
          actions: [
            BrutalButton(
              icon: Icons.close_rounded,
              label: 'Cancel',
              backgroundColor: palette.surface,
              compact: true,
              onPressed: () => Navigator.pop(dialogContext),
            ),
            BrutalButton(
              icon: Icons.check_rounded,
              label: 'Create',
              backgroundColor: palette.green,
              compact: true,
              onPressed: () async {
                await music.createPlaylist(controller.text);
                if (dialogContext.mounted) Navigator.pop(dialogContext);
              },
            ),
          ],
        );
      },
    );

    controller.dispose();
  }
}

class _PlaylistCard extends StatelessWidget {
  const _PlaylistCard({required this.playlist});

  final PlaylistModel playlist;

  @override
  Widget build(BuildContext context) {
    final music = context.watch<MusicProvider>();
    final palette = music.activePalette;
    final songs = music.songsForPlaylist(playlist);

    return Container(
      margin: const EdgeInsets.only(bottom: 18),
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: palette.cyan,
        border: Border.all(color: Colors.black, width: 4),
        borderRadius: BorderRadius.circular(26),
        boxShadow: AppTheme.hardShadow,
      ),
      child: ExpansionTile(
        tilePadding: EdgeInsets.zero,
        childrenPadding: const EdgeInsets.only(top: 12),
        iconColor: Colors.black,
        collapsedIconColor: Colors.black,
        title: Text(
          playlist.name,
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
                      : () => context.read<MusicProvider>().playSong(
                          songs.first,
                          queue: songs,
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
                  onPressed: () => _showSongPicker(context, playlist),
                ),
              ),
              const SizedBox(width: 10),
              BrutalButton(
                icon: Icons.delete_rounded,
                backgroundColor: palette.pink,
                compact: true,
                onPressed: () =>
                    context.read<MusicProvider>().deletePlaylist(playlist.id),
              ),
            ],
          ),
          const SizedBox(height: 14),
          if (songs.isEmpty)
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
          else
            for (final song in songs)
              _PlaylistSongRow(song: song, playlist: playlist, queue: songs),
        ],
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
    final music = context.watch<MusicProvider>();
    final palette = music.activePalette;

    return Container(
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
            'Add to ${playlist.name}',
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
              itemCount: music.songs.length,
              separatorBuilder: (context, index) => const SizedBox(height: 10),
              itemBuilder: (context, index) {
                final song = music.songs[index];
                final added = playlist.songIds.contains(song.id);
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
                            : () => context
                                  .read<MusicProvider>()
                                  .addSongToPlaylist(playlist.id, song),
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
    final palette = context.watch<MusicProvider>().activePalette;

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
              onTap: () =>
                  context.read<MusicProvider>().playSong(song, queue: queue),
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
            onPressed: () => context
                .read<MusicProvider>()
                .removeSongFromPlaylist(playlist.id, song.id),
          ),
        ],
      ),
    );
  }
}
