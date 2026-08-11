import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../models/song_model.dart';
import '../providers/music_provider.dart';
import '../theme/app_theme.dart';
import 'brutal_button.dart';
import 'operation_feedback.dart';

Future<void> showAddToPlaylistSheet(BuildContext context, BrutalSong song) {
  return showModalBottomSheet<void>(
    context: context,
    useSafeArea: true,
    backgroundColor: Colors.transparent,
    builder: (sheetContext) {
      return ChangeNotifierProvider.value(
        value: context.read<MusicProvider>(),
        child: _AddToPlaylistSheet(song: song),
      );
    },
  );
}

class _AddToPlaylistSheet extends StatelessWidget {
  const _AddToPlaylistSheet({required this.song});

  final BrutalSong song;

  @override
  Widget build(BuildContext context) {
    final music = context.watch<MusicProvider>();
    final palette = music.activePalette;

    return Container(
      margin: const EdgeInsets.all(12),
      padding: const EdgeInsets.all(18),
      decoration: BoxDecoration(
        color: palette.yellow,
        border: Border.all(color: Colors.black, width: 4),
        borderRadius: BorderRadius.circular(28),
        boxShadow: AppTheme.hardShadow,
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Text(
            'Add to playlist',
            style: TextStyle(
              color: Colors.black,
              fontSize: 24,
              fontWeight: FontWeight.w900,
            ),
          ),
          const SizedBox(height: 6),
          Text(
            song.title,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: const TextStyle(
              color: Colors.black,
              fontSize: 14,
              fontWeight: FontWeight.w800,
            ),
          ),
          const SizedBox(height: 16),
          if (music.playlists.isEmpty)
            const Padding(
              padding: EdgeInsets.only(bottom: 14),
              child: Text(
                'No playlists yet. Make one from the Playlists tab.',
                style: TextStyle(
                  color: Colors.black,
                  fontWeight: FontWeight.w800,
                ),
              ),
            )
          else
            Flexible(
              child: ListView.separated(
                shrinkWrap: true,
                itemCount: music.playlists.length,
                separatorBuilder: (context, index) =>
                    const SizedBox(height: 10),
                itemBuilder: (context, index) {
                  final playlist = music.playlists[index];
                  final alreadyAdded = playlist.songIds.contains(song.id);
                  return Container(
                    padding: const EdgeInsets.all(10),
                    decoration: BoxDecoration(
                      color: palette.surface,
                      border: Border.all(color: Colors.black, width: 3),
                      borderRadius: BorderRadius.circular(18),
                    ),
                    child: Row(
                      children: [
                        Expanded(
                          child: Text(
                            playlist.name,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(
                              color: Colors.black,
                              fontSize: 16,
                              fontWeight: FontWeight.w900,
                            ),
                          ),
                        ),
                        BrutalButton(
                          icon: alreadyAdded
                              ? Icons.check_rounded
                              : Icons.add_rounded,
                          label: alreadyAdded ? 'Added' : 'Add',
                          backgroundColor: alreadyAdded
                              ? palette.green
                              : palette.cyan,
                          compact: true,
                          onPressed: alreadyAdded
                              ? null
                              : () async {
                                  try {
                                    await context
                                        .read<MusicProvider>()
                                        .addSongToPlaylist(playlist.id, song);
                                  } catch (error) {
                                    if (!context.mounted) return;
                                    showOperationFailure(
                                      context,
                                      action: 'Could not add song to playlist',
                                      error: error,
                                    );
                                    return;
                                  }
                                  if (context.mounted) {
                                    Navigator.pop(context);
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
