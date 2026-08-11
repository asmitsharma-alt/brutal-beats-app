import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';

import '../providers/music_provider.dart';
import '../screens/player_screen.dart';
import '../theme/app_theme.dart';
import 'artwork_tile.dart';
import 'brutal_button.dart';
import 'equalizer_bars.dart';
import 'operation_feedback.dart';

class MiniPlayer extends StatelessWidget {
  const MiniPlayer({super.key});

  @override
  Widget build(BuildContext context) {
    final music = context.read<MusicProvider>();
    final (song, palette) = context.select(
      (MusicProvider provider) =>
          (provider.currentSong, provider.activePalette),
    );
    if (song == null) return const SizedBox.shrink();

    return GestureDetector(
      onTap: () {
        HapticFeedback.lightImpact();
        Navigator.of(context).push(
          PageRouteBuilder<void>(
            pageBuilder: (ctx, anim, sec) => const PlayerScreen(),
            transitionDuration: const Duration(milliseconds: 380),
            reverseTransitionDuration: const Duration(milliseconds: 280),
            transitionsBuilder: (ctx, anim, sec, child) {
              final curved = CurvedAnimation(
                parent: anim,
                curve: Curves.easeOutCubic,
              );
              return SlideTransition(
                position: Tween<Offset>(
                  begin: const Offset(0, 1),
                  end: Offset.zero,
                ).animate(curved),
                child: FadeTransition(
                  opacity: Tween<double>(begin: 0.5, end: 1.0).animate(curved),
                  child: child,
                ),
              );
            },
          ),
        );
      },
      onHorizontalDragEnd: (d) {
        final v = d.primaryVelocity ?? 0;
        if (v < -300) {
          HapticFeedback.selectionClick();
          runOperationWithFeedback(
            context,
            action: 'Could not play the next track',
            operation: music.next,
          );
        } else if (v > 300) {
          HapticFeedback.selectionClick();
          runOperationWithFeedback(
            context,
            action: 'Could not play the previous track',
            operation: music.previous,
          );
        }
      },
      child: Container(
        margin: const EdgeInsets.fromLTRB(12, 8, 12, 0),
        clipBehavior: Clip.antiAlias,
        decoration: BoxDecoration(
          color: palette.green,
          border: Border.all(color: Colors.black, width: 3),
          borderRadius: BorderRadius.circular(22),
          boxShadow: AppTheme.hardShadow,
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Padding(
              padding: const EdgeInsets.all(10),
              child: Row(
                children: [
                  // Artwork — animated on track change
                  AnimatedSwitcher(
                    duration: const Duration(milliseconds: 350),
                    switchInCurve: Curves.easeOutCubic,
                    transitionBuilder: (child, anim) => FadeTransition(
                      opacity: anim,
                      child: ScaleTransition(scale: anim, child: child),
                    ),
                    child: ArtworkTile(
                      key: ValueKey<String>('mini-art-${song.id}'),
                      song: song,
                      size: 52,
                      fallbackColor: palette.yellow,
                    ),
                  ),
                  const SizedBox(width: 10),
                  // Title & artist — animated slide on track change
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        AnimatedSwitcher(
                          duration: const Duration(milliseconds: 300),
                          switchInCurve: Curves.easeOutCubic,
                          transitionBuilder: (child, anim) => FadeTransition(
                            opacity: anim,
                            child: SlideTransition(
                              position: Tween<Offset>(
                                begin: const Offset(0.08, 0),
                                end: Offset.zero,
                              ).animate(anim),
                              child: child,
                            ),
                          ),
                          child: Text(
                            song.title,
                            key: ValueKey<String>('mt-${song.id}'),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(
                              color: Colors.black,
                              fontSize: 16,
                              fontWeight: FontWeight.w900,
                            ),
                          ),
                        ),
                        AnimatedSwitcher(
                          duration: const Duration(milliseconds: 300),
                          switchInCurve: Curves.easeOutCubic,
                          transitionBuilder: (child, anim) =>
                              FadeTransition(opacity: anim, child: child),
                          child: Text(
                            song.artist,
                            key: ValueKey<String>('ma-${song.id}'),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(
                              color: Colors.black,
                              fontSize: 12,
                              fontWeight: FontWeight.w800,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                  // Single StreamBuilder for playing state — no duplicate
                  StreamBuilder<bool>(
                    stream: music.musicService.playingStream,
                    initialData: music.musicService.isPlaying,
                    builder: (context, snapshot) {
                      final playing = snapshot.data ?? false;
                      return Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Padding(
                            padding: const EdgeInsets.only(right: 8),
                            child: RepaintBoundary(
                              child: EqualizerBars(active: playing),
                            ),
                          ),
                          BrutalButton(
                            icon: playing
                                ? Icons.pause_rounded
                                : Icons.play_arrow_rounded,
                            semanticLabel: playing ? 'Pause' : 'Play',
                            backgroundColor: palette.pink,
                            compact: true,
                            onPressed: () {
                              HapticFeedback.lightImpact();
                              runOperationWithFeedback(
                                context,
                                action: 'Could not change playback',
                                operation: context
                                    .read<MusicProvider>()
                                    .togglePlayPause,
                              );
                            },
                          ),
                        ],
                      );
                    },
                  ),
                ],
              ),
            ),
            // Live progress strip at bottom edge
            RepaintBoundary(child: _MiniProgressStrip(palette: palette)),
          ],
        ),
      ),
    );
  }
}

/// Ultra-thin progress strip at the bottom of the mini player.
class _MiniProgressStrip extends StatelessWidget {
  const _MiniProgressStrip({required this.palette});
  final BrutalPalette palette;

  @override
  Widget build(BuildContext context) {
    final music = context.read<MusicProvider>();
    return StreamBuilder<Duration>(
      stream: music.musicService.positionStream,
      initialData: music.musicService.currentPosition,
      builder: (context, posSnap) {
        return StreamBuilder<Duration?>(
          stream: music.musicService.durationStream,
          initialData: music.musicService.currentDuration,
          builder: (context, durSnap) {
            final pos = posSnap.data ?? Duration.zero;
            final dur = durSnap.data ?? Duration.zero;
            final ratio = dur.inMilliseconds > 0
                ? (pos.inMilliseconds / dur.inMilliseconds).clamp(0.0, 1.0)
                : 0.0;
            return SizedBox(
              height: 3,
              child: Stack(
                children: [
                  Container(color: Colors.black.withValues(alpha: 0.10)),
                  FractionallySizedBox(
                    widthFactor: ratio,
                    child: Container(
                      decoration: BoxDecoration(
                        color: palette.pink,
                        boxShadow: [
                          BoxShadow(
                            color: palette.pink.withValues(alpha: 0.6),
                            blurRadius: 6,
                          ),
                        ],
                      ),
                    ),
                  ),
                ],
              ),
            );
          },
        );
      },
    );
  }
}
