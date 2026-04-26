import 'dart:math' as math;
import 'dart:ui';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:on_audio_query/on_audio_query.dart' as query;
import 'package:provider/provider.dart';

import '../models/song_model.dart';
import '../providers/music_provider.dart';
import '../theme/app_theme.dart';
import '../utils/duration_formatter.dart';
import '../widgets/artwork_tile.dart';
import '../widgets/lyrics_panel.dart';
import 'player_landscape.dart';

class PlayerScreen extends StatefulWidget {
  const PlayerScreen({super.key});

  @override
  State<PlayerScreen> createState() => _PlayerScreenState();
}

class _PlayerScreenState extends State<PlayerScreen> {
  void _openQueue(BuildContext ctx) {
    final music = ctx.read<MusicProvider>();
    if (music.musicService.queue.isEmpty) return;
    showModalBottomSheet<void>(
      context: ctx,
      useSafeArea: true,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (_) => const _QueueSheet(),
    );
  }

  @override
  Widget build(BuildContext context) {
    final music = context.watch<MusicProvider>();
    final song = music.currentSong;
    final palette = music.activePalette;
    final theme = Theme.of(context);

    return Scaffold(
      backgroundColor: theme.scaffoldBackgroundColor,
      body: GestureDetector(
        behavior: HitTestBehavior.translucent,
        onVerticalDragEnd: (details) {
          final velocity = details.primaryVelocity ?? 0;
          if (velocity < -350) _openQueue(context);
        },
        child: Stack(
          children: [
            if (song != null)
              RepaintBoundary(
                child: _PlayerBackdrop(song: song, palette: palette),
              ),
            SafeArea(
              child: song == null
                  ? const _NoSong()
                  : OrientationBuilder(
                      builder: (context, orientation) {
                        return orientation == Orientation.landscape
                            ? LandscapePlayerLayout(song: song)
                            : _PortraitLayout(song: song);
                      },
                    ),
            ),
            // Swipe-up hint — portrait only
            if (song != null &&
                MediaQuery.orientationOf(context) == Orientation.portrait)
              Positioned(
                left: 0,
                right: 0,
                bottom: 0,
                child: SafeArea(
                  child: _SwipeQueueHint(
                    palette: palette,
                    onTap: () => _openQueue(context),
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }
}

// ---------------------------------------------------------------------------
// Brand-new portrait layout — gesture only, fully immersive
// ---------------------------------------------------------------------------
class _PortraitLayout extends StatefulWidget {
  const _PortraitLayout({required this.song});
  final BrutalSong song;

  @override
  State<_PortraitLayout> createState() => _PortraitLayoutState();
}

class _PortraitLayoutState extends State<_PortraitLayout>
    with TickerProviderStateMixin {
  int _slideDir = 1;
  bool _showLyrics = false;
  bool _showHeart = false;
  late final AnimationController _tapPulse;
  late final AnimationController _heartAnim;

  @override
  void initState() {
    super.initState();
    _tapPulse = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 160),
      lowerBound: 0.0,
      upperBound: 1.0,
    );
    _heartAnim = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 700),
    );
  }

  @override
  void didUpdateWidget(covariant _PortraitLayout old) {
    super.didUpdateWidget(old);
    if (old.song.id != widget.song.id) {
      _showLyrics = false;
    }
  }



  @override
  void dispose() {
    _tapPulse.dispose();
    _heartAnim.dispose();
    super.dispose();
  }

  void _onSwipeH(DragEndDetails d, MusicProvider m) {
    final v = d.primaryVelocity ?? 0;
    if (v < -280) {
      HapticFeedback.selectionClick();
      setState(() => _slideDir = 1);
      m.next();
    } else if (v > 280) {
      HapticFeedback.selectionClick();
      setState(() => _slideDir = -1);
      m.previous();
    }
  }

  void _onTap(MusicProvider m) async {
    HapticFeedback.lightImpact();
    try {
      await _tapPulse.forward();
      if (mounted) _tapPulse.reverse();
    } on TickerCanceled catch (_) {}
    if (mounted) m.togglePlayPause();
  }

  Future<void> _onDoubleTap(MusicProvider m) async {
    HapticFeedback.mediumImpact();
    await m.toggleFavorite(widget.song);
    if (!mounted) return;

    setState(() => _showHeart = true);
    _heartAnim.forward(from: 0);
    await Future<void>.delayed(const Duration(milliseconds: 750));
    if (mounted) setState(() => _showHeart = false);
  }

  void _onLongPress(BuildContext ctx, MusicProvider m) {
    HapticFeedback.heavyImpact();
    showModalBottomSheet<void>(
      context: ctx,
      backgroundColor: Colors.transparent,
      isScrollControlled: true,
      useSafeArea: true,
      builder: (_) => _AddToPlaylistSheet(song: widget.song),
    );
  }

  @override
  Widget build(BuildContext context) {
    final music = context.watch<MusicProvider>();
    final palette = music.activePalette;
    final tc = Theme.of(context).textTheme.bodyLarge?.color ?? Colors.white;
    final ac = palette.pink;
    final size = MediaQuery.sizeOf(context);
    final artSize = math.min(size.width - 48, 340.0);
    final isFav = music.isFavorite(widget.song.id);

    return GestureDetector(
      // Swipe down anywhere to go back
      onVerticalDragEnd: (d) {
        if ((d.primaryVelocity ?? 0) > 420) {
          HapticFeedback.lightImpact();
          Navigator.of(context).pop();
        }
      },
      child: StreamBuilder<bool>(
        stream: music.musicService.playingStream,
        initialData: music.musicService.isPlaying,
        builder: (context, playSnap) {
          final isPlaying = playSnap.data ?? false;

          return Stack(
            fit: StackFit.expand,
            children: [
              Column(
                children: [
                  // Top bar
                  Padding(
                    padding: const EdgeInsets.fromLTRB(8, 8, 8, 0),
                    child: Row(
                      children: [
                        _PillBtn(
                          icon: Icons.keyboard_arrow_down_rounded,
                          onTap: () => Navigator.of(context).pop(),
                          tc: tc,
                        ),
                        const Spacer(),
                        Text(
                          'NOW PLAYING',
                          style: TextStyle(
                            color: tc.withValues(alpha: 0.45),
                            fontSize: 11,
                            fontWeight: FontWeight.w900,
                            letterSpacing: 2.5,
                          ),
                        ),
                        if (isPlaying) ...[
                          const SizedBox(width: 6),
                          _PulsingDot(color: ac),
                        ],
                        const Spacer(),
                        const SizedBox(width: 12),
                      ],
                    ),
                  ),

                  const Spacer(flex: 2),

                  // Artwork ↔ Lyrics
                  AnimatedSwitcher(
                    duration: const Duration(milliseconds: 340),
                    switchInCurve: Curves.easeOutCubic,
                    switchOutCurve: Curves.easeInCubic,
                    transitionBuilder: (child, anim) {
                      return FadeTransition(
                        opacity: anim,
                        child: SlideTransition(
                          position: Tween<Offset>(
                            begin: const Offset(0, 0.05),
                            end: Offset.zero,
                          ).animate(CurvedAnimation(
                            parent: anim,
                            curve: Curves.easeOutCubic,
                          )),
                          child: child,
                        ),
                      );
                    },
                    child: _showLyrics
                        ? _LyricsOverlayPanel(
                            key: const ValueKey('lyrics'),
                            song: widget.song,
                            artSize: 72,
                            tc: tc,
                            slideDir: _slideDir,
                            onTap: () => _onTap(music),
                            onDoubleTap: () => _onDoubleTap(music),
                            onLongPress: () => _onLongPress(context, music),
                            onSwipeH: (d) => _onSwipeH(d, music),
                            onSwipeDown: () =>
                                setState(() => _showLyrics = false),
                          )
                        : _ArtworkPanel(
                            key: const ValueKey('artwork'),
                            song: widget.song,
                            size: artSize,
                            slideDir: _slideDir,
                            tapPulse: _tapPulse,
                            isPlaying: isPlaying,
                            accentColor: ac,
                            dominantColor: music.dominantColor,
                            tc: tc,
                            onTap: () => _onTap(music),
                            onDoubleTap: () => _onDoubleTap(music),
                            onLongPress: () => _onLongPress(context, music),
                            onSwipeH: (d) => _onSwipeH(d, music),
                            onSwipeUp: () =>
                                setState(() => _showLyrics = true),
                          ),
                  ),

                  const Spacer(flex: 1),

                  // Song info + progress — fade smoothly with lyrics toggle
                  AnimatedOpacity(
                    opacity: _showLyrics ? 0.0 : 1.0,
                    duration: const Duration(milliseconds: 280),
                    curve: Curves.easeInOut,
                    child: AnimatedSlide(
                      offset: _showLyrics
                          ? const Offset(0, 0.15)
                          : Offset.zero,
                      duration: const Duration(milliseconds: 280),
                      curve: Curves.easeInOut,
                      child: IgnorePointer(
                        ignoring: _showLyrics,
                        child: Column(
                          children: [
                            Padding(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 32,
                              ),
                              child: _SongInfo(song: widget.song, tc: tc),
                            ),
                            const SizedBox(height: 20),
                            _ThinProgress(song: widget.song, tc: tc, ac: ac),
                          ],
                        ),
                      ),
                    ),
                  ),

                  const Spacer(flex: 3),
                ],
              ),

              // ── Heart burst overlay ─────────────────────────────────────
              if (_showHeart)
                IgnorePointer(
                  child: Center(
                    child: _HeartBurst(
                      animation: _heartAnim,
                      isFav: isFav,
                    ),
                  ),
                ),
            ],
          );
        },
      ),
    );
  }
}

// ─────────────────────────────────────────────────────────────────────────────
// Artwork panel — large, centered, animated
// ─────────────────────────────────────────────────────────────────────────────
class _ArtworkPanel extends StatelessWidget {
  const _ArtworkPanel({
    super.key,
    required this.song,
    required this.size,
    required this.slideDir,
    required this.tapPulse,
    required this.isPlaying,
    required this.accentColor,
    required this.dominantColor,
    required this.tc,
    required this.onTap,
    required this.onDoubleTap,
    required this.onLongPress,
    required this.onSwipeH,
    required this.onSwipeUp,
  });

  final BrutalSong song;
  final double size;
  final int slideDir;
  final AnimationController tapPulse;
  final bool isPlaying;
  final Color accentColor;
  final Color? dominantColor;
  final Color tc;
  final VoidCallback onTap;
  final VoidCallback onDoubleTap;
  final VoidCallback onLongPress;
  final void Function(DragEndDetails) onSwipeH;
  final VoidCallback onSwipeUp;

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      onTap: onTap,
      onDoubleTap: onDoubleTap,
      onLongPress: onLongPress,
      behavior: HitTestBehavior.opaque,
      onHorizontalDragEnd: onSwipeH,
      onVerticalDragEnd: (d) {
        if ((d.primaryVelocity ?? 0) < -320) onSwipeUp();
      },
      child: Center(
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 400),
          curve: Curves.easeOutCubic,
          width: isPlaying ? size : size * 0.86,
          height: isPlaying ? size : size * 0.86,
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(28),
            boxShadow: [
              BoxShadow(
                color: (dominantColor ?? accentColor).withValues(
                  alpha: isPlaying ? 0.65 : 0.30,
                ),
                blurRadius: isPlaying ? 48 : 20,
                spreadRadius: isPlaying ? 4 : 0,
                offset: const Offset(0, 12),
              ),
            ],
          ),
          child: AnimatedBuilder(
            animation: tapPulse,
            builder: (_, child) => Transform.scale(
              scale: 1.0 - tapPulse.value * 0.04,
              child: child,
            ),
            child: ClipRRect(
              borderRadius: BorderRadius.circular(28),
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
                      child.key == ValueKey<String>('art-${song.id}');

                  // Incoming: fast start, silky deceleration
                  final inCurve = CurvedAnimation(
                    parent: anim,
                    curve: const Cubic(0.16, 1.0, 0.3, 1.0), // easeOutQuint
                  );
                  // Outgoing: accelerates away quickly
                  final outCurve = CurvedAnimation(
                    parent: anim,
                    curve: Curves.easeInQuart,
                  );
                  final curve = isIn ? inCurve : outCurve;

                  return SlideTransition(
                    position: Tween<Offset>(
                      begin: Offset(
                        isIn ? slideDir.toDouble() : -slideDir.toDouble(),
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
                child: ArtworkTile(
                  key: ValueKey<String>('art-${song.id}'),
                  song: song,
                  size: size,
                  borderWidth: 0,
                  fallbackColor: Theme.of(context).colorScheme.onSurface,
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

// ─────────────────────────────────────────────────────────────────────────────
// Lyrics overlay — small art + full lyrics, swipe down to dismiss
// ─────────────────────────────────────────────────────────────────────────────
class _LyricsOverlayPanel extends StatelessWidget {
  const _LyricsOverlayPanel({
    super.key,
    required this.song,
    required this.artSize,
    required this.tc,
    required this.slideDir,
    required this.onTap,
    required this.onDoubleTap,
    required this.onLongPress,
    required this.onSwipeH,
    required this.onSwipeDown,
  });

  final BrutalSong song;
  final double artSize;
  final Color tc;
  final int slideDir;
  final VoidCallback onTap;
  final VoidCallback onDoubleTap;
  final VoidCallback onLongPress;
  final void Function(DragEndDetails) onSwipeH;
  final VoidCallback onSwipeDown;

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      height: MediaQuery.sizeOf(context).height * 0.72,
      child: Column(
        children: [
          GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTap: onTap,
            onDoubleTap: onDoubleTap,
            onLongPress: onLongPress,
            onHorizontalDragEnd: onSwipeH,
            onVerticalDragEnd: (d) {
              if ((d.primaryVelocity ?? 0) > 280) onSwipeDown();
            },
            child: Column(
              children: [
                ClipRRect(
                  borderRadius: BorderRadius.circular(18),
                  child: ArtworkTile(
                    song: song,
                    size: artSize,
                    borderWidth: 0,
                    fallbackColor:
                        Theme.of(context).colorScheme.onSurface,
                  ),
                ),
                const SizedBox(height: 8),
                Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(
                      Icons.keyboard_arrow_down_rounded,
                      color: tc.withValues(alpha: 0.45),
                      size: 16,
                    ),
                    Text(
                      'swipe down',
                      style: TextStyle(
                        color: tc.withValues(alpha: 0.45),
                        fontSize: 11,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),
          const SizedBox(height: 12),
          Expanded(
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 28),
              child: RepaintBoundary(
                child: LyricsPanel(song: song),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

// ─────────────────────────────────────────────────────────────────────────────
// Song info block
// ─────────────────────────────────────────────────────────────────────────────
class _SongInfo extends StatelessWidget {
  const _SongInfo({required this.song, required this.tc});
  final BrutalSong song;
  final Color tc;

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.center,
      children: [
        AnimatedSwitcher(
          duration: const Duration(milliseconds: 300),
          child: Text(
            song.title,
            key: ValueKey<String>('title-${song.id}'),
            textAlign: TextAlign.center,
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(
              color: tc,
              fontSize: 26,
              fontWeight: FontWeight.w900,
              height: 1.1,
              letterSpacing: -0.5,
            ),
          ),
        ),
        const SizedBox(height: 6),
        AnimatedSwitcher(
          duration: const Duration(milliseconds: 300),
          child: Text(
            song.artist,
            key: ValueKey<String>('artist-${song.id}'),
            textAlign: TextAlign.center,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(
              color: tc.withValues(alpha: 0.55),
              fontSize: 15,
              fontWeight: FontWeight.w600,
              letterSpacing: 0.2,
            ),
          ),
        ),
      ],
    );
  }
}

// ─────────────────────────────────────────────────────────────────────────────
// Ultra-thin progress bar with timestamps + drag-to-seek
// ─────────────────────────────────────────────────────────────────────────────
class _ThinProgress extends StatelessWidget {
  const _ThinProgress({
    required this.song,
    required this.tc,
    required this.ac,
  });
  final BrutalSong song;
  final Color tc;
  final Color ac;

  @override
  Widget build(BuildContext context) {
    final music = context.watch<MusicProvider>();

    return StreamBuilder<Duration>(
      stream: music.musicService.positionStream,
      initialData: music.musicService.currentPosition,
      builder: (context, posSnap) {
        final pos = posSnap.data ?? Duration.zero;
        return StreamBuilder<Duration?>(
          stream: music.musicService.durationStream,
          initialData: music.musicService.currentDuration,
          builder: (context, durSnap) {
            final dur = durSnap.data ?? song.duration;
            final ratio = dur.inMilliseconds > 0
                ? (pos.inMilliseconds / dur.inMilliseconds).clamp(0.0, 1.0)
                : 0.0;

            return Padding(
              padding: const EdgeInsets.symmetric(horizontal: 32),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  // Drag-to-seek track
                  GestureDetector(
                    behavior: HitTestBehavior.opaque,
                    onHorizontalDragUpdate: (d) {
                      final box =
                          context.findRenderObject() as RenderBox?;
                      if (box == null) return;
                      final x = d.localPosition.dx
                          .clamp(0.0, box.size.width);
                      context.read<MusicProvider>().seek(Duration(
                        milliseconds:
                            (x / box.size.width * dur.inMilliseconds)
                                .round(),
                      ));
                    },
                    child: SizedBox(
                      height: 24,
                      child: Stack(
                        alignment: Alignment.centerLeft,
                        children: [
                          // Track
                          Container(
                            height: 3,
                            decoration: BoxDecoration(
                              color: tc.withValues(alpha: 0.14),
                              borderRadius: BorderRadius.circular(99),
                            ),
                          ),
                          // Fill
                          FractionallySizedBox(
                            widthFactor: ratio,
                            child: Container(
                              height: 3,
                              decoration: BoxDecoration(
                                color: ac.withValues(alpha: 0.85),
                                borderRadius: BorderRadius.circular(99),
                                boxShadow: [
                                  BoxShadow(
                                    color: ac.withValues(alpha: 0.5),
                                    blurRadius: 8,
                                  ),
                                ],
                              ),
                            ),
                          ),
                          // Thumb
                          Align(
                            alignment: Alignment(ratio * 2 - 1, 0),
                            child: Container(
                              width: 14,
                              height: 14,
                              decoration: BoxDecoration(
                                color: Colors.white,
                                shape: BoxShape.circle,
                                boxShadow: [
                                  BoxShadow(
                                    color: ac.withValues(alpha: 0.4),
                                    blurRadius: 8,
                                  ),
                                ],
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                  const SizedBox(height: 6),
                  // Timestamps
                  Row(
                    children: [
                      Text(
                        formatDuration(pos),
                        style: TextStyle(
                          color: tc.withValues(alpha: 0.45),
                          fontSize: 11,
                          fontWeight: FontWeight.w700,
                          fontFeatures: [const FontFeature.tabularFigures()],
                        ),
                      ),
                      const Spacer(),
                      Text(
                        formatDuration(dur),
                        style: TextStyle(
                          color: tc.withValues(alpha: 0.45),
                          fontSize: 11,
                          fontWeight: FontWeight.w700,
                          fontFeatures: [const FontFeature.tabularFigures()],
                        ),
                      ),
                    ],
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

// ─────────────────────────────────────────────────────────────────────────────
// Minimal pill icon button (only for back nav)
// ─────────────────────────────────────────────────────────────────────────────
class _PillBtn extends StatelessWidget {
  const _PillBtn({required this.icon, required this.onTap, required this.tc});
  final IconData icon;
  final VoidCallback onTap;
  final Color tc;

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      onTap: onTap,
      child: Container(
        width: 44,
        height: 36,
        decoration: BoxDecoration(
          color: tc.withValues(alpha: 0.10),
          borderRadius: BorderRadius.circular(18),
        ),
        child: Icon(icon, color: tc.withValues(alpha: 0.75), size: 24),
      ),
    );
  }
}

// ─────────────────────────────────────────────────────────────────────────────
// Pulsing dot — subtle "live" indicator next to NOW PLAYING
// ─────────────────────────────────────────────────────────────────────────────
class _PulsingDot extends StatefulWidget {
  const _PulsingDot({required this.color});
  final Color color;

  @override
  State<_PulsingDot> createState() => _PulsingDotState();
}

class _PulsingDotState extends State<_PulsingDot>
    with SingleTickerProviderStateMixin {
  late final AnimationController _ctrl;

  @override
  void initState() {
    super.initState();
    _ctrl = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 1200),
    )..repeat(reverse: true);
  }

  @override
  void dispose() {
    _ctrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: _ctrl,
      builder: (context, child) => Opacity(
        opacity: 0.4 + _ctrl.value * 0.6,
        child: Container(
          width: 7,
          height: 7,
          decoration: BoxDecoration(
            color: widget.color,
            shape: BoxShape.circle,
            boxShadow: [
              BoxShadow(
                color: widget.color.withValues(alpha: 0.5),
                blurRadius: 6,
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _PlayerBackdrop extends StatelessWidget {
  const _PlayerBackdrop({required this.song, required this.palette});

  final BrutalSong song;
  final BrutalPalette palette;

  @override
  Widget build(BuildContext context) {
    final music = context.watch<MusicProvider>();
    final dominant = music.dominantColor ?? palette.background;
    final ambient = music.ambientColor ?? palette.pink;
    final scaffold = Theme.of(context).scaffoldBackgroundColor;

    return Positioned.fill(
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 400),
        curve: Curves.easeInOut,
        color: dominant.withValues(alpha: 0.82),
        child: Stack(
          fit: StackFit.expand,
          children: [
            // Blurred album art layer
            IgnorePointer(
              child: _BlurredArtLayer(song: song, fallbackColor: dominant),
            ),
            // Dark-to-scaffold gradient overlay
            IgnorePointer(
              child: AnimatedContainer(
                duration: const Duration(milliseconds: 400),
                curve: Curves.easeInOut,
                decoration: BoxDecoration(
                  gradient: LinearGradient(
                    begin: Alignment.topCenter,
                    end: Alignment.bottomCenter,
                    colors: [
                      dominant.withValues(alpha: 0.45),
                      scaffold.withValues(alpha: 0.72),
                      scaffold.withValues(alpha: 0.96),
                    ],
                  ),
                ),
              ),
            ),
            // Ambient orb — top-left (dominant)
            IgnorePointer(
              child: _AmbientOrb(
                color: dominant,
                alignment: const Alignment(-0.7, -0.65),
                size: 320,
              ),
            ),
            // Ambient orb — bottom-right (vibrant)
            IgnorePointer(
              child: _AmbientOrb(
                color: ambient,
                alignment: const Alignment(0.75, 0.7),
                size: 260,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _BlurredArtLayer extends StatelessWidget {
  const _BlurredArtLayer({
    required this.song,
    required this.fallbackColor,
  });

  final BrutalSong song;
  final Color fallbackColor;

  @override
  Widget build(BuildContext context) {
    return Transform.scale(
      scale: 1.18,
      child: ImageFiltered(
        imageFilter: ImageFilter.blur(sigmaX: 32, sigmaY: 32),
        child: _BackdropArtwork(
          song: song,
          fallbackColor: fallbackColor,
        ),
      ),
    );
  }
}

/// Floating ambient light orb – a big soft radial glow blob.
class _AmbientOrb extends StatelessWidget {
  const _AmbientOrb({
    required this.color,
    required this.alignment,
    required this.size,
  });

  final Color color;
  final Alignment alignment;
  final double size;

  @override
  Widget build(BuildContext context) {
    return Align(
      alignment: alignment,
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 700),
        curve: Curves.easeInOut,
        width: size,
        height: size,
        decoration: BoxDecoration(
          shape: BoxShape.circle,
          gradient: RadialGradient(
            colors: [
              color.withValues(alpha: 0.38),
              color.withValues(alpha: 0.0),
            ],
          ),
        ),
      ),
    );
  }
}

class _BackdropArtwork extends StatelessWidget {
  const _BackdropArtwork({required this.song, required this.fallbackColor});

  final BrutalSong song;
  final Color fallbackColor;

  @override
  Widget build(BuildContext context) {
    if (song.imageUrl.isNotEmpty) {
      return Image.network(
        song.imageUrl,
        fit: BoxFit.cover,
        filterQuality: FilterQuality.high,
        errorBuilder: (_, _, _) => ColoredBox(color: fallbackColor),
      );
    }

    if (song.artworkId > 0) {
      return query.QueryArtworkWidget(
        id: song.artworkId,
        type: query.ArtworkType.AUDIO,
        size: 1200,
        quality: 100,
        format: query.ArtworkFormat.PNG,
        artworkFit: BoxFit.cover,
        artworkQuality: FilterQuality.high,
        nullArtworkWidget: ColoredBox(color: fallbackColor),
      );
    }

    return ColoredBox(color: fallbackColor);
  }
}



class _NoSong extends StatelessWidget {
  const _NoSong();

  @override
  Widget build(BuildContext context) {
    final textColor =
        Theme.of(context).textTheme.bodyLarge?.color ?? Colors.black;

    return Center(
      child: Padding(
        padding: const EdgeInsets.all(24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(Icons.music_off_rounded, size: 62, color: textColor),
            const SizedBox(height: 12),
            Text(
              'Pick a track first',
              textAlign: TextAlign.center,
              style: TextStyle(
                color: textColor,
                fontSize: 26,
                fontWeight: FontWeight.w900,
              ),
            ),
            const SizedBox(height: 14),
            TextButton.icon(
              onPressed: () => Navigator.of(context).pop(),
              icon: Icon(Icons.arrow_back_rounded, color: textColor),
              label: Text(
                'Back',
                style: TextStyle(color: textColor, fontWeight: FontWeight.w900),
              ),
            ),
          ],
        ),
      ),
    );
  }
}




class _SwipeQueueHint extends StatefulWidget {
  const _SwipeQueueHint({required this.palette, required this.onTap});

  final BrutalPalette palette;
  final VoidCallback onTap;

  @override
  State<_SwipeQueueHint> createState() => _SwipeQueueHintState();
}

class _SwipeQueueHintState extends State<_SwipeQueueHint>
    with SingleTickerProviderStateMixin {
  late final AnimationController _bounce;
  late final Animation<double> _shift;

  @override
  void initState() {
    super.initState();
    _bounce = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 900),
    )..repeat(reverse: true);
    _shift = Tween<double>(begin: 0, end: -5).animate(
      CurvedAnimation(parent: _bounce, curve: Curves.easeInOut),
    );
  }

  @override
  void dispose() {
    _bounce.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final textColor = Theme.of(context).textTheme.bodyLarge?.color ?? Colors.white;

    return GestureDetector(
      onTap: widget.onTap,
      behavior: HitTestBehavior.opaque,
      child: Padding(
        padding: const EdgeInsets.only(bottom: 10),
        child: AnimatedBuilder(
          animation: _shift,
          builder: (_, child) =>
              Transform.translate(offset: Offset(0, _shift.value), child: child),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(
                Icons.keyboard_arrow_up_rounded,
                color: textColor.withValues(alpha: 0.55),
                size: 22,
              ),
              const SizedBox(height: 2),
              Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(
                    Icons.queue_music_rounded,
                    size: 13,
                    color: textColor.withValues(alpha: 0.50),
                  ),
                  const SizedBox(width: 4),
                  Text(
                    'Swipe up for queue',
                    style: TextStyle(
                      color: textColor.withValues(alpha: 0.50),
                      fontSize: 11,
                      fontWeight: FontWeight.w800,
                      letterSpacing: 0.3,
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 6),
              Container(
                width: 36,
                height: 4,
                decoration: BoxDecoration(
                  color: textColor.withValues(alpha: 0.28),
                  borderRadius: BorderRadius.circular(99),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _QueueSheet extends StatelessWidget {
  const _QueueSheet();

  @override
  Widget build(BuildContext context) {
    final music = context.watch<MusicProvider>();
    final palette = music.activePalette;
    final accentColor = music.activePalette.pink;
    final queue = music.musicService.queue;
    final currentSong = music.currentSong;
    final currentIndex = music.musicService.currentQueueIndex ?? -1;
    final textColor =
        Theme.of(context).textTheme.bodyLarge?.color ?? Colors.black;

    return FractionallySizedBox(
      heightFactor: 0.72,
      child: Container(
        decoration: BoxDecoration(
          color: palette.surface,
          borderRadius: const BorderRadius.vertical(top: Radius.circular(30)),
          border: Border.all(color: Colors.black, width: 3),
          boxShadow: AppTheme.hardShadow,
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(22, 18, 22, 12),
              child: Row(
                children: [
                  Container(
                    width: 44,
                    height: 44,
                    decoration: BoxDecoration(
                      color: accentColor,
                      borderRadius: BorderRadius.circular(14),
                      border: Border.all(color: Colors.black, width: 3),
                    ),
                    child: const Icon(
                      Icons.queue_music_rounded,
                      color: Colors.black,
                    ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          'Queue',
                          style: TextStyle(
                            color: textColor,
                            fontSize: 22,
                            fontWeight: FontWeight.w900,
                          ),
                        ),
                        Text(
                          '${queue.length} tracks in sequence',
                          style: TextStyle(
                            color: textColor.withValues(alpha: 0.65),
                            fontSize: 12,
                            fontWeight: FontWeight.w800,
                          ),
                        ),
                        const SizedBox(height: 2),
                        Text(
                          'Hold to move. Swipe right to remove.',
                          style: TextStyle(
                            color: textColor.withValues(alpha: 0.52),
                            fontSize: 11,
                            fontWeight: FontWeight.w800,
                          ),
                        ),
                      ],
                    ),
                  ),
                  IconButton(
                    onPressed: () => Navigator.of(context).pop(),
                    icon: const Icon(
                      Icons.close_rounded,
                      color: Colors.black,
                      size: 26,
                    ),
                  ),
                ],
              ),
            ),
            const Divider(height: 1, thickness: 3, color: Colors.black),
            Expanded(
              child: queue.isEmpty
                  ? Center(
                      child: Text(
                        'No songs in queue yet.',
                        style: TextStyle(
                          color: textColor,
                          fontSize: 16,
                          fontWeight: FontWeight.w900,
                        ),
                      ),
                    )
                  : ReorderableListView.builder(
                      padding: const EdgeInsets.fromLTRB(18, 16, 18, 24),
                      itemCount: queue.length,
                      buildDefaultDragHandles: false,
                      proxyDecorator: (child, _, animation) {
                        return AnimatedBuilder(
                          animation: animation,
                          builder: (context, _) {
                            return Transform.scale(
                              scale: 1 + (animation.value * 0.02),
                              child: child,
                            );
                          },
                        );
                      },
                      onReorder: (oldIndex, newIndex) {
                        if (oldIndex < newIndex) newIndex--;
                        context.read<MusicProvider>().moveQueueItem(
                          oldIndex,
                          newIndex,
                        );
                      },
                      itemBuilder: (context, index) {
                        final song = queue[index];
                        final isActive =
                            song.id == currentSong?.id || index == currentIndex;

                        return Padding(
                          key: ValueKey<String>('queue-${song.id}'),
                          padding: const EdgeInsets.only(bottom: 12),
                          child: Dismissible(
                            key: ValueKey<String>('queue-dismiss-${song.id}'),
                            direction: DismissDirection.startToEnd,
                            background: Container(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 18,
                              ),
                              decoration: BoxDecoration(
                                color: const Color(0xFFFFD7D7),
                                borderRadius: BorderRadius.circular(24),
                                border: Border.all(
                                  color: Colors.black,
                                  width: 3,
                                ),
                              ),
                              alignment: Alignment.centerLeft,
                              child: const Row(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  Icon(
                                    Icons.delete_rounded,
                                    color: Colors.black,
                                    size: 24,
                                  ),
                                  SizedBox(width: 8),
                                  Text(
                                    'REMOVE',
                                    style: TextStyle(
                                      color: Colors.black,
                                      fontSize: 12,
                                      fontWeight: FontWeight.w900,
                                    ),
                                  ),
                                ],
                              ),
                            ),
                            onDismissed: (_) => context
                                .read<MusicProvider>()
                                .removeQueueItem(index),
                            child: ReorderableDelayedDragStartListener(
                              index: index,
                              child: _QueueTile(
                                song: song,
                                index: index,
                                isActive: isActive,
                                accentColor: isActive
                                    ? accentColor
                                    : palette.yellow,
                                onTap: () async {
                                  await context
                                      .read<MusicProvider>()
                                      .jumpToQueueIndex(index);
                                  if (context.mounted) {
                                    Navigator.of(context).pop();
                                  }
                                },
                              ),
                            ),
                          ),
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

class _QueueTile extends StatelessWidget {
  const _QueueTile({
    required this.song,
    required this.index,
    required this.isActive,
    required this.accentColor,
    required this.onTap,
  });

  final BrutalSong song;
  final int index;
  final bool isActive;
  final Color accentColor;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final textColor =
        Theme.of(context).textTheme.bodyLarge?.color ?? Colors.black;

    return Material(
      color: Colors.transparent,
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(24),
        child: Ink(
          padding: const EdgeInsets.all(12),
          decoration: BoxDecoration(
            color: accentColor.withValues(alpha: isActive ? 1 : 0.72),
            borderRadius: BorderRadius.circular(24),
            border: Border.all(color: Colors.black, width: 3),
            boxShadow: isActive ? AppTheme.hardShadow : const [],
          ),
          child: Row(
            children: [
              Container(
                width: 34,
                height: 34,
                alignment: Alignment.center,
                decoration: BoxDecoration(
                  color: Colors.white,
                  shape: BoxShape.circle,
                  border: Border.all(color: Colors.black, width: 3),
                ),
                child: Text(
                  '${index + 1}',
                  style: const TextStyle(
                    color: Colors.black,
                    fontSize: 12,
                    fontWeight: FontWeight.w900,
                  ),
                ),
              ),
              const SizedBox(width: 10),
              ArtworkTile(song: song, size: 54, fallbackColor: Colors.white),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      song.title,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        color: Colors.black,
                        fontSize: 15,
                        fontWeight: FontWeight.w900,
                      ),
                    ),
                    const SizedBox(height: 3),
                    Text(
                      song.artist,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        color: Colors.black.withValues(alpha: 0.74),
                        fontSize: 12,
                        fontWeight: FontWeight.w800,
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 10),
              Column(
                crossAxisAlignment: CrossAxisAlignment.end,
                children: [
                  if (isActive)
                    Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 8,
                        vertical: 4,
                      ),
                      decoration: BoxDecoration(
                        color: Colors.white,
                        borderRadius: BorderRadius.circular(999),
                        border: Border.all(color: Colors.black, width: 2),
                      ),
                      child: const Text(
                        'PLAYING',
                        style: TextStyle(
                          color: Colors.black,
                          fontSize: 10,
                          fontWeight: FontWeight.w900,
                        ),
                      ),
                    )
                  else
                    Icon(
                      Icons.play_arrow_rounded,
                      color: textColor.withValues(alpha: 0.7),
                      size: 22,
                    ),
                  const SizedBox(height: 6),
                  Text(
                    formatDuration(song.duration),
                    style: TextStyle(
                      color: Colors.black.withValues(alpha: 0.74),
                      fontSize: 11,
                      fontWeight: FontWeight.w900,
                    ),
                  ),
                  const SizedBox(height: 6),
                  Icon(
                    Icons.drag_indicator_rounded,
                    color: Colors.black.withValues(alpha: 0.65),
                    size: 20,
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

// ─────────────────────────────────────────────────────────────────────────────
// Heart burst overlay — shown on double-tap
// ─────────────────────────────────────────────────────────────────────────────
class _HeartBurst extends StatelessWidget {
  const _HeartBurst({required this.animation, required this.isFav});
  final Animation<double> animation;
  final bool isFav;

  @override
  Widget build(BuildContext context) {
    // Scale: 0 → 1.3 → 1.0 (overshoot then settle)
    final scaleAnim = TweenSequence<double>([
      TweenSequenceItem(
        tween: Tween(begin: 0.0, end: 1.4)
            .chain(CurveTween(curve: Curves.easeOutBack)),
        weight: 55,
      ),
      TweenSequenceItem(
        tween: Tween(begin: 1.4, end: 1.0)
            .chain(CurveTween(curve: Curves.easeIn)),
        weight: 20,
      ),
      TweenSequenceItem(
        tween: Tween(begin: 1.0, end: 0.0)
            .chain(CurveTween(curve: Curves.easeIn)),
        weight: 25,
      ),
    ]).animate(animation);

    final opacityAnim = TweenSequence<double>([
      TweenSequenceItem(tween: Tween(begin: 0.0, end: 1.0), weight: 15),
      TweenSequenceItem(tween: Tween(begin: 1.0, end: 1.0), weight: 60),
      TweenSequenceItem(tween: Tween(begin: 1.0, end: 0.0), weight: 25),
    ]).animate(animation);

    return AnimatedBuilder(
      animation: animation,
      builder: (context, child) => Opacity(
        opacity: opacityAnim.value.clamp(0.0, 1.0),
        child: Transform.scale(
          scale: scaleAnim.value.clamp(0.0, 2.0),
          child: Icon(
            isFav ? Icons.favorite_rounded : Icons.heart_broken_rounded,
            color: isFav ? Colors.redAccent : Colors.white60,
            size: 96,
            shadows: const [
              Shadow(color: Colors.black26, blurRadius: 24),
            ],
          ),
        ),
      ),
    );
  }
}

// ─────────────────────────────────────────────────────────────────────────────
// Add-to-playlist bottom sheet
// ─────────────────────────────────────────────────────────────────────────────
class _AddToPlaylistSheet extends StatelessWidget {
  const _AddToPlaylistSheet({required this.song});
  final BrutalSong song;

  @override
  Widget build(BuildContext context) {
    final music = context.watch<MusicProvider>();
    final playlists = music.playlists;
    final palette = music.activePalette;
    final tc = Theme.of(context).textTheme.bodyLarge?.color ?? Colors.white;
    final ac = palette.pink;

    return FractionallySizedBox(
      heightFactor: 0.6,
      child: Container(
        decoration: BoxDecoration(
          color: palette.surface,
          borderRadius: const BorderRadius.vertical(top: Radius.circular(28)),
          border: Border.all(color: Colors.black, width: 3),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            // Handle
            Center(
              child: Padding(
                padding: const EdgeInsets.only(top: 12, bottom: 8),
                child: Container(
                  width: 36,
                  height: 4,
                  decoration: BoxDecoration(
                    color: tc.withValues(alpha: 0.28),
                    borderRadius: BorderRadius.circular(99),
                  ),
                ),
              ),
            ),
            // Title
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 4, 20, 12),
              child: Row(
                children: [
                  Container(
                    padding: const EdgeInsets.all(8),
                    decoration: BoxDecoration(
                      color: ac,
                      borderRadius: BorderRadius.circular(12),
                      border: Border.all(color: Colors.black, width: 2),
                    ),
                    child: const Icon(
                      Icons.playlist_add_rounded,
                      color: Colors.black,
                      size: 20,
                    ),
                  ),
                  const SizedBox(width: 12),
                  Text(
                    'Add to Playlist',
                    style: TextStyle(
                      color: tc,
                      fontSize: 20,
                      fontWeight: FontWeight.w900,
                    ),
                  ),
                ],
              ),
            ),
            const Divider(height: 1, thickness: 2, color: Colors.black),
            // Create new playlist row
            InkWell(
              onTap: () async {
                final ctrl = TextEditingController();
                final name = await showDialog<String>(
                  context: context,
                  builder: (ctx) => AlertDialog(
                    backgroundColor: palette.surface,
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(20),
                      side: const BorderSide(color: Colors.black, width: 3),
                    ),
                    title: Text(
                      'New Playlist',
                      style: TextStyle(
                        color: tc,
                        fontWeight: FontWeight.w900,
                      ),
                    ),
                    content: TextField(
                      controller: ctrl,
                      autofocus: true,
                      style: TextStyle(color: tc),
                      decoration: InputDecoration(
                        hintText: 'Playlist name',
                        hintStyle: TextStyle(
                          color: tc.withValues(alpha: 0.45),
                        ),
                        enabledBorder: UnderlineInputBorder(
                          borderSide: BorderSide(color: ac, width: 2),
                        ),
                        focusedBorder: UnderlineInputBorder(
                          borderSide: BorderSide(color: ac, width: 2),
                        ),
                      ),
                    ),
                    actions: [
                      TextButton(
                        onPressed: () => Navigator.pop(ctx),
                        child: Text(
                          'Cancel',
                          style: TextStyle(color: tc.withValues(alpha: 0.6)),
                        ),
                      ),
                      TextButton(
                        onPressed: () => Navigator.pop(ctx, ctrl.text),
                        child: Text(
                          'Create',
                          style: TextStyle(
                            color: ac,
                            fontWeight: FontWeight.w900,
                          ),
                        ),
                      ),
                    ],
                  ),
                );
                if (name != null && name.trim().isNotEmpty && context.mounted) {
                  final provider = context.read<MusicProvider>();
                  await provider.createPlaylist(name.trim());
                  // Add song to the newly-created playlist
                  final updated = provider.playlists;
                  if (updated.isNotEmpty && context.mounted) {
                    await provider.addSongToPlaylist(updated.last.id, song);
                    if (context.mounted) Navigator.of(context).pop();
                  }
                }
              },
              child: Padding(
                padding: const EdgeInsets.symmetric(
                  horizontal: 20,
                  vertical: 14,
                ),
                child: Row(
                  children: [
                    Icon(Icons.add_rounded, color: ac, size: 24),
                    const SizedBox(width: 14),
                    Text(
                      'Create new playlist',
                      style: TextStyle(
                        color: ac,
                        fontSize: 15,
                        fontWeight: FontWeight.w800,
                      ),
                    ),
                  ],
                ),
              ),
            ),
            const Divider(height: 1, thickness: 1, color: Colors.black26),
            // Existing playlists
            Expanded(
              child: playlists.isEmpty
                  ? Center(
                      child: Text(
                        'No playlists yet.\nCreate one above.',
                        textAlign: TextAlign.center,
                        style: TextStyle(
                          color: tc.withValues(alpha: 0.55),
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                    )
                  : ListView.separated(
                      padding: const EdgeInsets.symmetric(vertical: 8),
                      itemCount: playlists.length,
                      separatorBuilder: (context, index) => const Divider(
                        height: 1,
                        indent: 20,
                        endIndent: 20,
                        color: Colors.black12,
                      ),
                      itemBuilder: (ctx, i) {
                        final playlist = playlists[i];
                        final alreadyIn =
                            playlist.songIds.contains(song.id);
                        return ListTile(
                          contentPadding: const EdgeInsets.symmetric(
                            horizontal: 20,
                            vertical: 2,
                          ),
                          leading: Container(
                            width: 40,
                            height: 40,
                            decoration: BoxDecoration(
                              color: palette.yellow,
                              borderRadius: BorderRadius.circular(12),
                              border: Border.all(
                                color: Colors.black,
                                width: 2,
                              ),
                            ),
                            child: const Icon(
                              Icons.queue_music_rounded,
                              color: Colors.black,
                              size: 20,
                            ),
                          ),
                          title: Text(
                            playlist.name,
                            style: TextStyle(
                              color: tc,
                              fontWeight: FontWeight.w800,
                            ),
                          ),
                          subtitle: Text(
                            '${playlist.songIds.length} songs',
                            style: TextStyle(
                              color: tc.withValues(alpha: 0.55),
                              fontSize: 12,
                            ),
                          ),
                          trailing: alreadyIn
                              ? Icon(
                                  Icons.check_circle_rounded,
                                  color: ac,
                                )
                              : Icon(
                                  Icons.add_circle_outline_rounded,
                                  color: tc.withValues(alpha: 0.6),
                                ),
                          onTap: alreadyIn
                              ? null
                              : () async {
                                  await ctx
                                      .read<MusicProvider>()
                                      .addSongToPlaylist(playlist.id, song);
                                  if (ctx.mounted) {
                                    Navigator.of(ctx).pop();
                                    ScaffoldMessenger.of(ctx).showSnackBar(
                                      SnackBar(
                                        content: Text(
                                          'Added to "${playlist.name}"',
                                          style: const TextStyle(
                                            fontWeight: FontWeight.w800,
                                          ),
                                        ),
                                        behavior: SnackBarBehavior.floating,
                                        shape: RoundedRectangleBorder(
                                          borderRadius:
                                              BorderRadius.circular(12),
                                        ),
                                        duration:
                                            const Duration(seconds: 2),
                                      ),
                                    );
                                  }
                                },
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
