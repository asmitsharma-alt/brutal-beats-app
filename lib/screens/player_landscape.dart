import 'dart:math' as math;
import 'dart:ui';

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../models/song_model.dart';
import '../providers/music_provider.dart';
import '../utils/duration_formatter.dart';
import '../widgets/artwork_tile.dart';
import '../widgets/lyrics_panel.dart';

class LandscapePlayerLayout extends StatefulWidget {
  const LandscapePlayerLayout({super.key, required this.song});
  final BrutalSong song;

  @override
  State<LandscapePlayerLayout> createState() => _LandscapePlayerLayoutState();
}

class _LandscapePlayerLayoutState extends State<LandscapePlayerLayout> {
  int _slideDir = 1;

  void _swipe(DragEndDetails d, MusicProvider m) {
    final v = d.primaryVelocity ?? 0;
    if (v < -280) { setState(() => _slideDir = 1);  m.next(); }
    else if (v > 280) { setState(() => _slideDir = -1); m.previous(); }
  }

  @override
  Widget build(BuildContext context) {
    final music  = context.watch<MusicProvider>();
    final palette = music.activePalette;
    final tc     = Theme.of(context).textTheme.bodyLarge?.color ?? Colors.white;
    final ac     = palette.pink;
    final dom    = music.dominantColor;
    final screenH = MediaQuery.sizeOf(context).height;
    final artSize = math.min(screenH - 40, 290.0);

    return Row(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [

        // ═══════════════════════════════════════════════
        // LEFT — artwork panel
        // ═══════════════════════════════════════════════
        Expanded(
          flex: 45,
          child: Stack(
            fit: StackFit.expand,
            children: [
              // Artwork + gestures
              GestureDetector(
                behavior: HitTestBehavior.opaque,
                onTap: music.togglePlayPause,
                onHorizontalDragEnd: (d) => _swipe(d, music),
                child: Center(
                  child: Padding(
                    padding: const EdgeInsets.fromLTRB(12, 8, 8, 8),
                    child: AnimatedSwitcher(
                      duration: const Duration(milliseconds: 450),
                      layoutBuilder: (current, previous) => Stack(
                        alignment: Alignment.center,
                        children: [
                          ...previous,
                          ?current,
                        ],
                      ),
                      transitionBuilder: (child, anim) {
                        final isIn =
                            child.key == ValueKey('la-${widget.song.id}');

                        final inCurve = CurvedAnimation(
                          parent: anim,
                          curve: const Cubic(0.16, 1.0, 0.3, 1.0),
                        );
                        final outCurve = CurvedAnimation(
                          parent: anim,
                          curve: Curves.easeInQuart,
                        );
                        final curve = isIn ? inCurve : outCurve;

                        return SlideTransition(
                          position: Tween<Offset>(
                            begin: Offset(
                              isIn ? _slideDir.toDouble() : -_slideDir.toDouble(),
                              0,
                            ),
                            end: Offset.zero,
                          ).animate(curve),
                          child: ScaleTransition(
                            scale: Tween<double>(
                              begin: isIn ? 0.88 : 1.0,
                              end: isIn ? 1.0 : 0.88,
                            ).animate(curve),
                            child: FadeTransition(
                              opacity: Tween<double>(
                                begin: isIn ? 0.0 : 1.0,
                                end: isIn ? 1.0 : 0.0,
                              ).animate(CurvedAnimation(
                                parent: anim,
                                curve: isIn
                                    ? const Interval(0.0, 0.6, curve: Curves.easeOut)
                                    : const Interval(0.0, 0.4, curve: Curves.easeIn),
                              )),
                              child: child,
                            ),
                          ),
                        );
                      },
                      child: _ArtCard(
                        key: ValueKey('la-${widget.song.id}'),
                        song: widget.song,
                        size: artSize,
                        accentColor: ac,
                        dominantColor: dom,
                      ),
                    ),
                  ),
                ),
              ),

              // Back button
              Positioned(
                top: 4, left: 4,
                child: _GlassIconBtn(
                  icon: Icons.arrow_back_rounded,
                  color: tc,
                  onTap: () => Navigator.of(context).pop(),
                ),
              ),

              // Playing indicator dot at bottom-center
              Positioned(
                bottom: 12, left: 0, right: 0,
                child: StreamBuilder<bool>(
                  stream: music.musicService.playingStream,
                  initialData: music.musicService.isPlaying,
                  builder: (_, s) {
                    final playing = s.data ?? false;
                    return Row(
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [
                        AnimatedContainer(
                          duration: const Duration(milliseconds: 300),
                          width: playing ? 28 : 6,
                          height: 4,
                          decoration: BoxDecoration(
                            color: ac.withValues(alpha: playing ? 1 : 0.5),
                            borderRadius: BorderRadius.circular(99),
                          ),
                        ),
                        const SizedBox(width: 4),
                        AnimatedContainer(
                          duration: const Duration(milliseconds: 300),
                          width: playing ? 6 : 28,
                          height: 4,
                          decoration: BoxDecoration(
                            color: tc.withValues(alpha: 0.3),
                            borderRadius: BorderRadius.circular(99),
                          ),
                        ),
                      ],
                    );
                  },
                ),
              ),
            ],
          ),
        ),

        // Thin divider
        VerticalDivider(
          width: 1,
          thickness: 1,
          color: tc.withValues(alpha: 0.12),
        ),

        // ═══════════════════════════════════════════════
        // RIGHT — info, lyrics, controls
        // ═══════════════════════════════════════════════
        Expanded(
          flex: 55,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [

              // Header row: title/artist + queue button
              Padding(
                padding: const EdgeInsets.fromLTRB(14, 10, 10, 0),
                child: Row(
                  children: [
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            widget.song.title,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              color: tc,
                              fontSize: 16,
                              fontWeight: FontWeight.w900,
                              letterSpacing: -0.3,
                            ),
                          ),
                          const SizedBox(height: 1),
                          Text(
                            widget.song.artist,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              color: tc.withValues(alpha: 0.60),
                              fontSize: 12,
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                        ],
                      ),
                    ),
                    _GlassIconBtn(
                      icon: Icons.lyrics_rounded,
                      color: ac,
                      size: 20,
                      onTap: () {},
                    ),
                  ],
                ),
              ),

              // Lyrics — fills remaining space
              Expanded(
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(14, 6, 12, 0),
                  child: LyricsPanel(song: widget.song),
                ),
              ),

              // Control bar
              _LsControlBar(song: widget.song),
            ],
          ),
        ),
      ],
    );
  }
}

// ─────────────────────────────────────────────────────────────────
// Artwork card with soft shadow + glow ring
// ─────────────────────────────────────────────────────────────────
class _ArtCard extends StatelessWidget {
  const _ArtCard({
    super.key,
    required this.song,
    required this.size,
    required this.accentColor,
    this.dominantColor,
  });

  final BrutalSong song;
  final double size;
  final Color accentColor;
  final Color? dominantColor;

  @override
  Widget build(BuildContext context) {
    return Container(
      width: size,
      height: size,
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(24),
        boxShadow: [
          BoxShadow(
            color: (dominantColor ?? accentColor).withValues(alpha: 0.55),
            blurRadius: 32,
            spreadRadius: 2,
            offset: const Offset(0, 8),
          ),
        ],
      ),
      child: ClipRRect(
        borderRadius: BorderRadius.circular(24),
        child: ArtworkTile(
          song: song,
          size: size,
          borderWidth: 0,
          fallbackColor: dominantColor ?? Theme.of(context).colorScheme.onSurface,
        ),
      ),
    );
  }
}

// ─────────────────────────────────────────────────────────────────
// Glass icon button
// ─────────────────────────────────────────────────────────────────
class _GlassIconBtn extends StatelessWidget {
  const _GlassIconBtn({
    required this.icon,
    required this.color,
    required this.onTap,
    this.size = 22,
  });
  final IconData icon;
  final Color color;
  final double size;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      onTap: onTap,
      child: ClipRRect(
        borderRadius: BorderRadius.circular(12),
        child: BackdropFilter(
          filter: ImageFilter.blur(sigmaX: 10, sigmaY: 10),
          child: Container(
            padding: const EdgeInsets.all(8),
            decoration: BoxDecoration(
              color: Colors.white.withValues(alpha: 0.12),
              borderRadius: BorderRadius.circular(12),
              border: Border.all(
                color: Colors.white.withValues(alpha: 0.18),
                width: 1,
              ),
            ),
            child: Icon(icon, color: color, size: size),
          ),
        ),
      ),
    );
  }
}

// ─────────────────────────────────────────────────────────────────
// Compact control bar
// ─────────────────────────────────────────────────────────────────
class _LsControlBar extends StatelessWidget {
  const _LsControlBar({required this.song});
  final BrutalSong song;

  @override
  Widget build(BuildContext context) {
    final music = context.watch<MusicProvider>();
    final palette = music.activePalette;
    final tc = Theme.of(context).textTheme.bodyLarge?.color ?? Colors.white;
    final ac = palette.pink;
    final dom = music.dominantColor;

    return ClipRect(
      child: BackdropFilter(
        filter: ImageFilter.blur(sigmaX: 18, sigmaY: 18),
        child: Container(
          padding: const EdgeInsets.fromLTRB(14, 8, 14, 10),
          decoration: BoxDecoration(
            color: (dom ?? Colors.black).withValues(alpha: 0.22),
            border: Border(
              top: BorderSide(color: tc.withValues(alpha: 0.14), width: 1),
            ),
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              // Progress row: time — scrubber — time
              StreamBuilder<Duration>(
                stream: music.musicService.positionStream,
                initialData: music.musicService.currentPosition,
                builder: (_, posSnap) {
                  final pos = posSnap.data ?? Duration.zero;
                  return StreamBuilder<Duration?>(
                    stream: music.musicService.durationStream,
                    initialData: music.musicService.currentDuration,
                    builder: (_, durSnap) {
                      final dur = durSnap.data ?? song.duration;
                      final ratio = dur.inMilliseconds > 0
                          ? (pos.inMilliseconds / dur.inMilliseconds).clamp(0.0, 1.0)
                          : 0.0;
                      return Row(
                        children: [
                          Text(
                            formatDuration(pos),
                            style: TextStyle(
                              color: tc.withValues(alpha: 0.65),
                              fontSize: 10,
                              fontWeight: FontWeight.w800,
                              fontFeatures: [const FontFeature.tabularFigures()],
                            ),
                          ),
                          const SizedBox(width: 8),
                          Expanded(
                            child: GestureDetector(
                              behavior: HitTestBehavior.opaque,
                              onHorizontalDragUpdate: (d) {
                                final box = context.findRenderObject() as RenderBox?;
                                if (box == null) return;
                                final x = d.localPosition.dx.clamp(0.0, box.size.width);
                                context.read<MusicProvider>().seek(Duration(
                                  milliseconds: (x / box.size.width * dur.inMilliseconds).round(),
                                ));
                              },
                              child: SizedBox(
                                height: 18,
                                child: Stack(
                                  alignment: Alignment.centerLeft,
                                  children: [
                                    // Track
                                    Container(
                                      height: 4,
                                      decoration: BoxDecoration(
                                        color: tc.withValues(alpha: 0.18),
                                        borderRadius: BorderRadius.circular(99),
                                      ),
                                    ),
                                    // Fill
                                    FractionallySizedBox(
                                      widthFactor: ratio,
                                      child: Container(
                                        height: 4,
                                        decoration: BoxDecoration(
                                          color: ac,
                                          borderRadius: BorderRadius.circular(99),
                                          boxShadow: [
                                            BoxShadow(
                                              color: ac.withValues(alpha: 0.6),
                                              blurRadius: 6,
                                            ),
                                          ],
                                        ),
                                      ),
                                    ),
                                    // Thumb
                                    Align(
                                      alignment: Alignment(ratio * 2 - 1, 0),
                                      child: Container(
                                        width: 12,
                                        height: 12,
                                        decoration: BoxDecoration(
                                          color: Colors.white,
                                          shape: BoxShape.circle,
                                          boxShadow: [
                                            BoxShadow(
                                              color: ac.withValues(alpha: 0.5),
                                              blurRadius: 6,
                                            ),
                                          ],
                                        ),
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                            ),
                          ),
                          const SizedBox(width: 8),
                          Text(
                            formatDuration(dur),
                            style: TextStyle(
                              color: tc.withValues(alpha: 0.65),
                              fontSize: 10,
                              fontWeight: FontWeight.w800,
                              fontFeatures: [const FontFeature.tabularFigures()],
                            ),
                          ),
                        ],
                      );
                    },
                  );
                },
              ),
              const SizedBox(height: 6),
              // Buttons row
              Row(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  _CtrlBtn(
                    icon: Icons.skip_previous_rounded,
                    color: tc,
                    size: 28,
                    onTap: music.previous,
                  ),
                  const SizedBox(width: 12),
                  StreamBuilder<bool>(
                    stream: music.musicService.playingStream,
                    initialData: music.musicService.isPlaying,
                    builder: (_, s) {
                      final playing = s.data ?? false;
                      return _PlayPauseBtn(
                        playing: playing,
                        accentColor: ac,
                        onTap: music.togglePlayPause,
                      );
                    },
                  ),
                  const SizedBox(width: 12),
                  _CtrlBtn(
                    icon: Icons.skip_next_rounded,
                    color: tc,
                    size: 28,
                    onTap: music.next,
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

class _CtrlBtn extends StatelessWidget {
  const _CtrlBtn({
    required this.icon,
    required this.color,
    required this.onTap,
    this.size = 26,
  });
  final IconData icon;
  final Color color;
  final double size;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      onTap: onTap,
      behavior: HitTestBehavior.opaque,
      child: Padding(
        padding: const EdgeInsets.all(6),
        child: Icon(icon, color: color, size: size),
      ),
    );
  }
}

class _PlayPauseBtn extends StatelessWidget {
  const _PlayPauseBtn({
    required this.playing,
    required this.accentColor,
    required this.onTap,
  });
  final bool playing;
  final Color accentColor;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      onTap: onTap,
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 200),
        width: 50,
        height: 50,
        decoration: BoxDecoration(
          shape: BoxShape.circle,
          color: accentColor,
          boxShadow: [
            BoxShadow(
              color: accentColor.withValues(alpha: 0.5),
              blurRadius: 16,
              spreadRadius: 1,
            ),
          ],
        ),
        child: Icon(
          playing ? Icons.pause_rounded : Icons.play_arrow_rounded,
          color: Colors.black,
          size: 26,
        ),
      ),
    );
  }
}
