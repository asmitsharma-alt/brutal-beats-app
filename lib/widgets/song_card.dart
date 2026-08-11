import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';

import '../models/audio_file_info.dart';
import '../models/song_model.dart';
import '../providers/music_provider.dart';
import '../theme/app_theme.dart';
import '../utils/duration_formatter.dart';
import 'artwork_tile.dart';
import 'audio_badges.dart';
import 'brutal_button.dart';
import 'operation_feedback.dart';

class SongCard extends StatefulWidget {
  const SongCard({
    super.key,
    required this.song,
    required this.queue,
    this.index,
    this.onAddToPlaylist,
  });

  final BrutalSong song;
  final List<BrutalSong> queue;

  /// Position of [song] in the list, used only to pick the card color.
  /// Passing it avoids an O(queue) scan per card build.
  final int? index;
  final VoidCallback? onAddToPlaylist;

  @override
  State<SongCard> createState() => _SongCardState();
}

class _SongCardState extends State<SongCard> {
  bool _pressed = false;
  Future<AudioFileInfo?>? _audioInfoFuture;

  @override
  void didUpdateWidget(covariant SongCard oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.song.id != widget.song.id ||
        oldWidget.song.data != widget.song.data ||
        oldWidget.song.uri != widget.song.uri) {
      _audioInfoFuture = null;
    }
  }

  @override
  Widget build(BuildContext context) {
    final palette = context.select(
      (MusicProvider music) => music.activePalette,
    );
    final audioDisplaySettings = context.select(
      (MusicProvider music) => music.audioDisplaySettings,
    );
    final outputDeviceInfo = context.select(
      (MusicProvider music) => music.outputDeviceInfo,
    );
    final isFavorite = context.select(
      (MusicProvider music) => music.isFavorite(widget.song.id),
    );
    final audioInfoFuture = audioDisplaySettings.showSongListBadges
        ? _audioInfoFuture ??= context
              .read<MusicProvider>()
              .loadAudioInfoForSong(widget.song)
        : null;
    final index =
        widget.index ??
        widget.queue.indexWhere((song) => song.id == widget.song.id);
    final color = [
      palette.yellow,
      palette.cyan,
      palette.green,
      palette.orange,
      palette.pink,
      palette.purple,
    ][index < 0 ? 0 : index % 6];

    return RepaintBoundary(
      child: GestureDetector(
        onTapDown: (_) => setState(() => _pressed = true),
        onTapCancel: () => setState(() => _pressed = false),
        onTapUp: (_) => setState(() => _pressed = false),
        onTap: () {
          HapticFeedback.mediumImpact();
          runOperationWithFeedback(
            context,
            action: 'Could not play the track',
            operation: () => context.read<MusicProvider>().playSong(
              widget.song,
              queue: widget.queue,
            ),
          );
        },
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 120),
          curve: Curves.easeOut,
          transform: Matrix4.identity()
            ..scaleByDouble(
              _pressed ? 0.985 : 1.0,
              _pressed ? 0.985 : 1.0,
              1,
              1,
            ),
          margin: const EdgeInsets.only(bottom: 16),
          padding: const EdgeInsets.all(12),
          decoration: BoxDecoration(
            color: color,
            border: Border.all(color: Colors.black, width: 3),
            borderRadius: BorderRadius.circular(24),
            boxShadow: AppTheme.hardShadow,
          ),
          child: Row(
            children: [
              ArtworkTile(
                song: widget.song,
                size: 72,
                fallbackColor: Theme.of(context).colorScheme.surface,
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      widget.song.title,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        color: Colors.black,
                        fontSize: 18,
                        fontWeight: FontWeight.w900,
                        letterSpacing: 0,
                      ),
                    ),
                    const SizedBox(height: 4),
                    Text(
                      widget.song.artist,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        color: Colors.black,
                        fontSize: 13,
                        fontWeight: FontWeight.w800,
                      ),
                    ),
                    const SizedBox(height: 6),
                    Text(
                      '${widget.song.album} | ${formatDuration(widget.song.duration)}',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        color: Colors.black,
                        fontSize: 12,
                        fontWeight: FontWeight.w900,
                      ),
                    ),
                    if (audioDisplaySettings.showSongListBadges) ...[
                      const SizedBox(height: 8),
                      FutureBuilder<AudioFileInfo?>(
                        future: audioInfoFuture,
                        builder: (context, snapshot) {
                          return AudioBadgeWrap(
                            songId: widget.song.id,
                            settings: audioDisplaySettings,
                            audioInfo: snapshot.data,
                            outputInfo: outputDeviceInfo,
                          );
                        },
                      ),
                    ],
                  ],
                ),
              ),
              const SizedBox(width: 8),
              Column(
                children: [
                  BrutalButton(
                    icon: isFavorite
                        ? Icons.favorite_rounded
                        : Icons.favorite_border_rounded,
                    semanticLabel: isFavorite
                        ? 'Remove ${widget.song.title} from favorites'
                        : 'Add ${widget.song.title} to favorites',
                    backgroundColor: Colors.white,
                    compact: true,
                    size: 44,
                    isActive: isFavorite,
                    onPressed: () async {
                      try {
                        await context.read<MusicProvider>().toggleFavorite(
                          widget.song,
                        );
                      } catch (error) {
                        if (!context.mounted) return;
                        showOperationFailure(
                          context,
                          action: 'Could not update favorites',
                          error: error,
                        );
                      }
                    },
                  ),
                  const SizedBox(height: 8),
                  BrutalButton(
                    icon: Icons.playlist_add_rounded,
                    semanticLabel: 'Add ${widget.song.title} to a playlist',
                    backgroundColor: Colors.white,
                    compact: true,
                    size: 44,
                    onPressed: widget.onAddToPlaylist,
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}
