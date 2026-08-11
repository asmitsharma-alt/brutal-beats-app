import 'dart:math' as math;
import 'dart:ui';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:on_audio_query/on_audio_query.dart' as query;
import 'package:provider/provider.dart';

import '../models/song_model.dart';
import '../providers/music_provider.dart';
import '../services/music_service.dart';
import '../theme/app_theme.dart';
import '../utils/duration_formatter.dart';
import '../widgets/artwork_tile.dart';
import '../widgets/lyrics_panel.dart';
import '../widgets/operation_feedback.dart';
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
    final (song, palette) = context.select(
      (MusicProvider m) => (m.currentSong, m.activePalette),
    );
    final theme = Theme.of(context);

    return Scaffold(
      backgroundColor: theme.scaffoldBackgroundColor,
      body: LayoutBuilder(
        builder: (context, constraints) {
          final useWideLayout =
              constraints.maxWidth >= 700 &&
              constraints.maxWidth > constraints.maxHeight;
          return Stack(
            children: [
              if (song != null) _PlayerBackdrop(song: song, palette: palette),
              SafeArea(
                child: song == null
                    ? const _NoSong()
                    : useWideLayout
                    ? LandscapePlayerLayout(song: song)
                    : _PortraitLayout(song: song),
              ),
              if (song != null && !useWideLayout)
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
          );
        },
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
      runOperationWithFeedback(
        context,
        action: 'Could not play the next track',
        operation: m.next,
      );
    } else if (v > 280) {
      HapticFeedback.selectionClick();
      setState(() => _slideDir = -1);
      runOperationWithFeedback(
        context,
        action: 'Could not play the previous track',
        operation: m.previous,
      );
    }
  }

  void _onTap(MusicProvider m) async {
    HapticFeedback.lightImpact();
    try {
      await _tapPulse.forward();
      if (mounted) _tapPulse.reverse();
    } on TickerCanceled catch (_) {}
    if (!mounted) return;
    try {
      await m.togglePlayPause();
    } catch (error) {
      if (mounted) {
        showOperationFailure(
          context,
          action: 'Could not change playback',
          error: error,
        );
      }
    }
  }

  int _heartToken = 0;

  Future<void> _onDoubleTap(MusicProvider m) async {
    HapticFeedback.mediumImpact();
    try {
      await m.toggleFavorite(widget.song);
    } catch (error) {
      if (!mounted) return;
      showOperationFailure(
        context,
        action: 'Could not update favorites',
        error: error,
      );
      return;
    }
    if (!mounted) return;

    // Token guards against a stale delayed callback from a previous
    // double-tap hiding the heart of a newer one.
    final token = ++_heartToken;
    setState(() => _showHeart = true);
    _heartAnim.forward(from: 0);
    await Future<void>.delayed(const Duration(milliseconds: 750));
    if (mounted && token == _heartToken) {
      setState(() => _showHeart = false);
    }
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
    final music = context.read<MusicProvider>();
    final (palette, dominantColor) = context.select(
      (MusicProvider m) => (m.activePalette, m.dominantColor),
    );
    final isFav = context.select(
      (MusicProvider m) => m.isFavorite(widget.song.id),
    );
    final tc = Theme.of(context).textTheme.bodyLarge?.color ?? Colors.white;
    final ac = palette.pink;
    final size = MediaQuery.sizeOf(context);
    final textScale = MediaQuery.textScalerOf(context).scale(1);
    // Width-only sizing overflows on compact landscape phones. Reserve room
    // for the scaled title/progress block, then use whichever axis is tighter.
    final heightBound = math.max(
      64.0,
      size.height - 250 - math.max(0, textScale - 1) * 90,
    );
    final widthBound = math.max(64.0, size.width - 48);
    final artSize = math.min(math.min(widthBound, heightBound), 340.0);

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
                          semanticLabel: 'Close player',
                          onTap: () => Navigator.of(context).pop(),
                          tc: tc,
                        ),
                        Expanded(
                          child: Row(
                            mainAxisAlignment: MainAxisAlignment.center,
                            children: [
                              Flexible(
                                child: Text(
                                  'NOW PLAYING',
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: TextStyle(
                                    color: tc.withValues(alpha: 0.45),
                                    fontSize: 11,
                                    fontWeight: FontWeight.w900,
                                    letterSpacing: 2.5,
                                  ),
                                ),
                              ),
                              if (isPlaying) ...[
                                const SizedBox(width: 6),
                                _PulsingDot(color: ac),
                              ],
                            ],
                          ),
                        ),
                        const SizedBox(width: 44),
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
                          position:
                              Tween<Offset>(
                                begin: const Offset(0, 0.05),
                                end: Offset.zero,
                              ).animate(
                                CurvedAnimation(
                                  parent: anim,
                                  curve: Curves.easeOutCubic,
                                ),
                              ),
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
                            dominantColor: dominantColor,
                            tc: tc,
                            onTap: () => _onTap(music),
                            onDoubleTap: () => _onDoubleTap(music),
                            onLongPress: () => _onLongPress(context, music),
                            onSwipeH: (d) => _onSwipeH(d, music),
                            onSwipeUp: () => setState(() => _showLyrics = true),
                          ),
                  ),

                  const Spacer(flex: 1),

                  // Song info + progress — fade smoothly with lyrics toggle
                  AnimatedOpacity(
                    opacity: _showLyrics ? 0.0 : 1.0,
                    duration: const Duration(milliseconds: 280),
                    curve: Curves.easeInOut,
                    child: AnimatedSlide(
                      offset: _showLyrics ? const Offset(0, 0.15) : Offset.zero,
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
                    child: _HeartBurst(animation: _heartAnim, isFav: isFav),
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
class _ArtworkPanel extends StatefulWidget {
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
  State<_ArtworkPanel> createState() => _ArtworkPanelState();
}

class _ArtworkPanelState extends State<_ArtworkPanel> {
  static const _swipeStartZone = 0.62;

  bool _verticalDragStartedLow = false;

  @override
  Widget build(BuildContext context) {
    return Center(
      child: GestureDetector(
        onTap: widget.onTap,
        onDoubleTap: widget.onDoubleTap,
        onLongPress: widget.onLongPress,
        behavior: HitTestBehavior.opaque,
        onHorizontalDragEnd: widget.onSwipeH,
        onVerticalDragStart: (details) {
          final coverHeight = widget.isPlaying
              ? widget.size
              : widget.size * 0.86;
          _verticalDragStartedLow =
              details.localPosition.dy >= coverHeight * _swipeStartZone;
        },
        onVerticalDragEnd: (d) {
          if (_verticalDragStartedLow && (d.primaryVelocity ?? 0) < -320) {
            widget.onSwipeUp();
          }
          _verticalDragStartedLow = false;
        },
        onVerticalDragCancel: () {
          _verticalDragStartedLow = false;
        },
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 400),
          curve: Curves.easeOutCubic,
          width: widget.isPlaying ? widget.size : widget.size * 0.86,
          height: widget.isPlaying ? widget.size : widget.size * 0.86,
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(28),
            boxShadow: [
              // Fixed blur/spread — only the alpha animates. Lerping the blur
              // radius forces a fresh shadow rasterization every frame.
              BoxShadow(
                color: (widget.dominantColor ?? widget.accentColor).withValues(
                  alpha: widget.isPlaying ? 0.55 : 0.25,
                ),
                blurRadius: 36,
                spreadRadius: 2,
                offset: const Offset(0, 12),
              ),
            ],
          ),
          child: AnimatedBuilder(
            animation: widget.tapPulse,
            builder: (_, child) => Transform.scale(
              scale: 1.0 - widget.tapPulse.value * 0.04,
              child: child,
            ),
            child: ClipRRect(
              borderRadius: BorderRadius.circular(28),
              child: AnimatedSwitcher(
                duration: const Duration(milliseconds: 450),
                layoutBuilder: (current, previous) => Stack(
                  alignment: Alignment.center,
                  children: [...previous, ?current],
                ),
                transitionBuilder: (child, anim) {
                  final isIn =
                      child.key == ValueKey<String>('art-${widget.song.id}');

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
                        isIn
                            ? widget.slideDir.toDouble()
                            : -widget.slideDir.toDouble(),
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
                        opacity:
                            Tween<double>(
                              begin: isIn ? 0.0 : 1.0,
                              end: isIn ? 1.0 : 0.0,
                            ).animate(
                              CurvedAnimation(
                                parent: anim,
                                curve: isIn
                                    ? const Interval(
                                        0.0,
                                        0.6,
                                        curve: Curves.easeOut,
                                      )
                                    : const Interval(
                                        0.0,
                                        0.4,
                                        curve: Curves.easeIn,
                                      ),
                              ),
                            ),
                        child: child,
                      ),
                    ),
                  );
                },
                child: ArtworkTile(
                  key: ValueKey<String>('art-${widget.song.id}'),
                  song: widget.song,
                  size: widget.size,
                  borderWidth: 0,
                  fallbackColor: Theme.of(context).colorScheme.surface,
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
                    fallbackColor: Theme.of(context).colorScheme.surface,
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
              child: RepaintBoundary(child: LyricsPanel(song: song)),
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
    // Top-aligned stack keeps outgoing/incoming text overlapping so differing
    // title heights don't make the layout jump mid-transition.
    Widget switcher(Widget child) => AnimatedSwitcher(
      duration: const Duration(milliseconds: 300),
      switchInCurve: Curves.easeOutCubic,
      switchOutCurve: Curves.easeInCubic,
      layoutBuilder: (current, previous) => Stack(
        alignment: Alignment.topCenter,
        children: [...previous, ?current],
      ),
      transitionBuilder: (child, anim) => FadeTransition(
        opacity: anim,
        child: SlideTransition(
          position: Tween<Offset>(
            begin: const Offset(0, 0.12),
            end: Offset.zero,
          ).animate(anim),
          child: child,
        ),
      ),
      child: child,
    );

    return Column(
      crossAxisAlignment: CrossAxisAlignment.center,
      children: [
        switcher(
          Text(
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
        switcher(
          Text(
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
class _ThinProgress extends StatefulWidget {
  const _ThinProgress({required this.song, required this.tc, required this.ac});
  final BrutalSong song;
  final Color tc;
  final Color ac;

  @override
  State<_ThinProgress> createState() => _ThinProgressState();
}

class _ThinProgressState extends State<_ThinProgress> {
  double? _dragFraction;
  int _seekGeneration = 0;

  @override
  void didUpdateWidget(covariant _ThinProgress oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.song.id != widget.song.id) {
      _dragFraction = null;
      _seekGeneration++;
    }
  }

  void _previewAt(double localDx, double trackWidth) {
    if (trackWidth <= 0) return;
    _seekGeneration++;
    setState(() {
      _dragFraction = (localDx / trackWidth).clamp(0.0, 1.0);
    });
  }

  void _cancelPreview() {
    _seekGeneration++;
    setState(() => _dragFraction = null);
  }

  Future<void> _commitSeek(Duration duration) async {
    final fraction = _dragFraction;
    if (fraction == null || duration.inMilliseconds <= 0) return;

    final generation = ++_seekGeneration;
    final target = Duration(
      milliseconds: (duration.inMilliseconds * fraction).round(),
    );
    final music = context.read<MusicProvider>();
    try {
      await music.seek(target);
    } catch (error) {
      if (mounted) {
        showOperationFailure(context, action: 'Could not seek', error: error);
      }
    } finally {
      if (mounted && generation == _seekGeneration) {
        setState(() => _dragFraction = null);
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    // The service reference is stable — no need to rebuild on provider
    // notifications; the StreamBuilders below drive all updates.
    final music = context.read<MusicProvider>();

    return StreamBuilder<Duration>(
      stream: music.musicService.positionStream,
      initialData: music.musicService.currentPosition,
      builder: (context, posSnap) {
        final pos = posSnap.data ?? Duration.zero;
        return StreamBuilder<Duration?>(
          stream: music.musicService.durationStream,
          initialData: music.musicService.currentDuration,
          builder: (context, durSnap) {
            final dur = durSnap.data ?? widget.song.duration;
            final streamRatio = dur.inMilliseconds > 0
                ? (pos.inMilliseconds / dur.inMilliseconds).clamp(0.0, 1.0)
                : 0.0;
            final ratio = _dragFraction ?? streamRatio;
            final displayedPosition = _dragFraction == null
                ? pos
                : Duration(milliseconds: (dur.inMilliseconds * ratio).round());
            final canSeek = dur.inMilliseconds > 0;

            return Padding(
              padding: const EdgeInsets.symmetric(horizontal: 32),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  // Drag-to-seek track
                  LayoutBuilder(
                    builder: (context, constraints) {
                      final trackWidth = constraints.maxWidth;
                      return GestureDetector(
                        key: const ValueKey('portrait-seek-track'),
                        behavior: HitTestBehavior.opaque,
                        onTapUp: canSeek
                            ? (details) {
                                _previewAt(
                                  details.localPosition.dx,
                                  trackWidth,
                                );
                                _commitSeek(dur);
                              }
                            : null,
                        onHorizontalDragStart: canSeek
                            ? (details) => _previewAt(
                                details.localPosition.dx,
                                trackWidth,
                              )
                            : null,
                        onHorizontalDragUpdate: canSeek
                            ? (details) => _previewAt(
                                details.localPosition.dx,
                                trackWidth,
                              )
                            : null,
                        onHorizontalDragEnd: canSeek
                            ? (_) => _commitSeek(dur)
                            : null,
                        onHorizontalDragCancel: canSeek ? _cancelPreview : null,
                        child: SizedBox(
                          height: 24,
                          child: Stack(
                            alignment: Alignment.centerLeft,
                            children: [
                              Container(
                                height: 3,
                                decoration: BoxDecoration(
                                  color: widget.tc.withValues(alpha: 0.14),
                                  borderRadius: BorderRadius.circular(99),
                                ),
                              ),
                              FractionallySizedBox(
                                widthFactor: ratio,
                                child: Container(
                                  height: 3,
                                  decoration: BoxDecoration(
                                    color: widget.ac.withValues(alpha: 0.85),
                                    borderRadius: BorderRadius.circular(99),
                                    boxShadow: [
                                      BoxShadow(
                                        color: widget.ac.withValues(alpha: 0.5),
                                        blurRadius: 8,
                                      ),
                                    ],
                                  ),
                                ),
                              ),
                              Align(
                                key: const ValueKey('portrait-seek-thumb'),
                                alignment: Alignment(ratio * 2 - 1, 0),
                                child: Container(
                                  width: 14,
                                  height: 14,
                                  decoration: BoxDecoration(
                                    color: Colors.white,
                                    shape: BoxShape.circle,
                                    boxShadow: [
                                      BoxShadow(
                                        color: widget.ac.withValues(alpha: 0.4),
                                        blurRadius: 8,
                                      ),
                                    ],
                                  ),
                                ),
                              ),
                            ],
                          ),
                        ),
                      );
                    },
                  ),
                  const SizedBox(height: 6),
                  // Timestamps
                  Row(
                    children: [
                      Text(
                        formatDuration(displayedPosition),
                        style: TextStyle(
                          color: widget.tc.withValues(alpha: 0.45),
                          fontSize: 11,
                          fontWeight: FontWeight.w700,
                          fontFeatures: [const FontFeature.tabularFigures()],
                        ),
                      ),
                      const Spacer(),
                      Text(
                        formatDuration(dur),
                        style: TextStyle(
                          color: widget.tc.withValues(alpha: 0.45),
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
  const _PillBtn({
    required this.icon,
    required this.semanticLabel,
    required this.onTap,
    required this.tc,
  });
  final IconData icon;
  final String semanticLabel;
  final VoidCallback onTap;
  final Color tc;

  @override
  Widget build(BuildContext context) {
    return Semantics(
      button: true,
      label: semanticLabel,
      onTap: onTap,
      child: ExcludeSemantics(
        child: GestureDetector(
          onTap: onTap,
          behavior: HitTestBehavior.opaque,
          child: Container(
            width: 44,
            height: 36,
            decoration: BoxDecoration(
              color: tc.withValues(alpha: 0.10),
              borderRadius: BorderRadius.circular(18),
            ),
            child: Icon(icon, color: tc.withValues(alpha: 0.75), size: 24),
          ),
        ),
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
    );
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (MediaQuery.disableAnimationsOf(context)) {
      _ctrl
        ..stop()
        ..value = 1;
    } else if (!_ctrl.isAnimating) {
      _ctrl.repeat(reverse: true);
    }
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
    // Only the two extracted colors matter here — don't rebuild the expensive
    // blurred backdrop on unrelated provider notifications.
    final (dominantColor, ambientColor) = context
        .select<MusicProvider, (Color?, Color?)>(
          (m) => (m.dominantColor, m.ambientColor),
        );
    final dominant = dominantColor ?? palette.background;
    final ambient = ambientColor ?? palette.pink;
    final scaffold = Theme.of(context).scaffoldBackgroundColor;

    return Positioned.fill(
      child: RepaintBoundary(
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
      ),
    );
  }
}

class _BlurredArtLayer extends StatelessWidget {
  const _BlurredArtLayer({required this.song, required this.fallbackColor});

  final BrutalSong song;
  final Color fallbackColor;

  @override
  Widget build(BuildContext context) {
    return Transform.scale(
      scale: 1.18,
      child: ImageFiltered(
        imageFilter: ImageFilter.blur(sigmaX: 32, sigmaY: 32),
        child: _BackdropArtwork(song: song, fallbackColor: fallbackColor),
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
    // This artwork is blurred at sigma 32 — decoding beyond ~400px is pure
    // waste of memory and GPU upload time.
    if (song.imageUrl.isNotEmpty) {
      return Image.network(
        song.imageUrl,
        fit: BoxFit.cover,
        cacheWidth: 400,
        filterQuality: FilterQuality.low,
        gaplessPlayback: true,
        errorBuilder: (_, _, _) => ColoredBox(color: fallbackColor),
      );
    }

    if (song.artworkId > 0) {
      return query.QueryArtworkWidget(
        id: song.artworkId,
        type: query.ArtworkType.AUDIO,
        size: 400,
        quality: 80,
        format: query.ArtworkFormat.JPEG,
        artworkFit: BoxFit.cover,
        artworkQuality: FilterQuality.low,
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
    );
    _shift = Tween<double>(
      begin: 0,
      end: -5,
    ).animate(CurvedAnimation(parent: _bounce, curve: Curves.easeInOut));
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (MediaQuery.disableAnimationsOf(context)) {
      _bounce
        ..stop()
        ..value = 0;
    } else if (!_bounce.isAnimating) {
      _bounce.repeat(reverse: true);
    }
  }

  @override
  void dispose() {
    _bounce.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final textColor =
        Theme.of(context).textTheme.bodyLarge?.color ?? Colors.white;

    return Semantics(
      button: true,
      label: 'Open playback queue',
      hint: 'Tap to open',
      onTap: widget.onTap,
      child: ExcludeSemantics(
        child: GestureDetector(
          onTap: widget.onTap,
          behavior: HitTestBehavior.opaque,
          child: Padding(
            padding: const EdgeInsets.only(bottom: 10),
            child: AnimatedBuilder(
              animation: _shift,
              builder: (_, child) => Transform.translate(
                offset: Offset(0, _shift.value),
                child: child,
              ),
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
                      Flexible(
                        child: Text(
                          'Tap for queue',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            color: textColor.withValues(alpha: 0.50),
                            fontSize: 11,
                            fontWeight: FontWeight.w800,
                            letterSpacing: 0.3,
                          ),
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
        ),
      ),
    );
  }
}

class _QueueSheet extends StatelessWidget {
  const _QueueSheet();

  @override
  Widget build(BuildContext context) {
    final (palette, queue, currentIndex, queueRevision) = context.select(
      (MusicProvider m) => (
        m.activePalette,
        m.musicService.queue,
        m.musicService.currentQueueIndex ?? -1,
        m.musicService.queueRevision,
      ),
    );
    final accentColor = palette.pink;
    final textColor = Theme.of(context).colorScheme.onSurface;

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
            const _SeamlessQueueControls(),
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
                      onReorderItem: (oldIndex, newIndex) {
                        final expectedSongId = queue[oldIndex].id;
                        runOperationWithFeedback(
                          context,
                          action: 'Could not reorder the queue',
                          operation: () async {
                            final moved = await context
                                .read<MusicProvider>()
                                .moveQueueOccurrence(
                                  expectedQueueRevision: queueRevision,
                                  oldIndex: oldIndex,
                                  newIndex: newIndex,
                                  expectedSongId: expectedSongId,
                                );
                            if (!moved) {
                              throw StateError(
                                'The queue changed. Please try again.',
                              );
                            }
                          },
                        );
                      },
                      itemBuilder: (context, index) {
                        final song = queue[index];
                        final entryKey = _queueEntryKey(queue, index);
                        final isActive = index == currentIndex;

                        return Padding(
                          key: ValueKey<String>('queue-$entryKey'),
                          padding: const EdgeInsets.only(bottom: 12),
                          child: Dismissible(
                            key: ValueKey<String>('queue-dismiss-$entryKey'),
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
                            confirmDismiss: (_) async {
                              try {
                                final removed = await context
                                    .read<MusicProvider>()
                                    .removeQueueOccurrence(
                                      expectedQueueRevision: queueRevision,
                                      index: index,
                                      expectedSongId: song.id,
                                    );
                                if (!removed && context.mounted) {
                                  showOperationMessage(
                                    context,
                                    'The queue changed. Please try again.',
                                  );
                                }
                                return removed;
                              } catch (error) {
                                if (context.mounted) {
                                  showOperationFailure(
                                    context,
                                    action: 'Could not remove the track',
                                    error: error,
                                  );
                                }
                                return false;
                              }
                            },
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
                                  try {
                                    final selected = await context
                                        .read<MusicProvider>()
                                        .jumpToQueueOccurrence(
                                          expectedQueueRevision: queueRevision,
                                          index: index,
                                          expectedSongId: song.id,
                                        );
                                    if (!context.mounted) return;
                                    if (selected) {
                                      Navigator.of(context).pop();
                                    } else {
                                      showOperationMessage(
                                        context,
                                        'The queue changed. Please try again.',
                                      );
                                    }
                                  } catch (error) {
                                    if (context.mounted) {
                                      showOperationFailure(
                                        context,
                                        action: 'Could not select the track',
                                        error: error,
                                      );
                                    }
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

class _SeamlessQueueControls extends StatelessWidget {
  const _SeamlessQueueControls();

  @override
  Widget build(BuildContext context) {
    final service = context.read<MusicProvider>().musicService;
    final palette = context.select(
      (MusicProvider music) => music.activePalette,
    );
    return StreamBuilder<SeamlessPlaybackState>(
      stream: service.seamlessPlaybackStateStream,
      initialData: service.seamlessPlaybackState,
      builder: (context, snapshot) {
        final state = snapshot.data ?? service.seamlessPlaybackState;
        final modeLabel = state.crossfadeDuration == Duration.zero
            ? state.nativeGaplessActive
                  ? 'Gapless · next track loaded'
                  : 'Gapless playback'
            : '${state.crossfadeDuration.inSeconds}s crossfade'
                  '${state.preloadedQueueIndex == null ? '' : ' · next track loaded'}';
        final stopAfterCurrent = state.stopAfterCurrent;

        return Padding(
          padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 10),
          child: LayoutBuilder(
            builder: (context, constraints) {
              final mode = Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(
                    state.crossfadeDuration == Duration.zero
                        ? Icons.join_inner_rounded
                        : Icons.multitrack_audio_rounded,
                    size: 20,
                    color: Colors.black,
                  ),
                  const SizedBox(width: 7),
                  Flexible(
                    child: Text(
                      modeLabel,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        color: Colors.black,
                        fontSize: 12,
                        fontWeight: FontWeight.w900,
                      ),
                    ),
                  ),
                ],
              );
              final stopButton = _StopAfterButton(
                enabled: stopAfterCurrent,
                color: palette.orange,
                onTap: () => runOperationWithFeedback(
                  context,
                  action: 'Could not change stop-after-current',
                  operation: () =>
                      service.setStopAfterCurrent(!stopAfterCurrent),
                ),
              );

              if (constraints.maxWidth < 390) {
                return Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [mode, const SizedBox(height: 8), stopButton],
                );
              }
              return Row(
                children: [
                  Expanded(child: mode),
                  const SizedBox(width: 10),
                  stopButton,
                ],
              );
            },
          ),
        );
      },
    );
  }
}

class _StopAfterButton extends StatelessWidget {
  const _StopAfterButton({
    required this.enabled,
    required this.color,
    required this.onTap,
  });

  final bool enabled;
  final Color color;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return Semantics(
      button: true,
      toggled: enabled,
      label: enabled ? 'Cancel stop after this song' : 'Stop after this song',
      child: Material(
        key: const ValueKey('queue-stop-after-current'),
        color: Colors.transparent,
        child: InkWell(
          onTap: onTap,
          borderRadius: BorderRadius.circular(12),
          child: Ink(
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
            decoration: BoxDecoration(
              color: enabled ? color : Colors.white,
              border: Border.all(color: Colors.black, width: 3),
              borderRadius: BorderRadius.circular(12),
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                Icon(
                  enabled ? Icons.stop_circle_rounded : Icons.timer_off_rounded,
                  size: 18,
                  color: Colors.black,
                ),
                const SizedBox(width: 6),
                Text(
                  enabled ? 'Stops here' : 'Stop after this',
                  style: const TextStyle(
                    color: Colors.black,
                    fontSize: 11,
                    fontWeight: FontWeight.w900,
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

String _queueEntryKey(List<BrutalSong> queue, int index) {
  final songId = queue[index].id;
  var occurrence = 0;
  for (var previous = 0; previous < index; previous++) {
    if (queue[previous].id == songId) occurrence++;
  }
  return '$songId-$occurrence';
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
                    const Icon(
                      Icons.play_arrow_rounded,
                      color: Colors.black54,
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
        tween: Tween(
          begin: 0.0,
          end: 1.4,
        ).chain(CurveTween(curve: Curves.easeOutBack)),
        weight: 55,
      ),
      TweenSequenceItem(
        tween: Tween(
          begin: 1.4,
          end: 1.0,
        ).chain(CurveTween(curve: Curves.easeIn)),
        weight: 20,
      ),
      TweenSequenceItem(
        tween: Tween(
          begin: 1.0,
          end: 0.0,
        ).chain(CurveTween(curve: Curves.easeIn)),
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
            shadows: const [Shadow(color: Colors.black26, blurRadius: 24)],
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
    final (playlists, palette) = context.select(
      (MusicProvider m) => (m.playlists, m.activePalette),
    );
    final tc = Theme.of(context).colorScheme.onSurface;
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
                final name = await showDialog<String>(
                  context: context,
                  builder: (_) => _NewPlaylistDialog(
                    palette: palette,
                    textColor: tc,
                    accentColor: ac,
                  ),
                );

                final cleanName = name?.trim() ?? '';
                if (cleanName.isEmpty || !context.mounted) return;

                final provider = context.read<MusicProvider>();
                final previousIds = {
                  for (final playlist in provider.playlists) playlist.id,
                };
                try {
                  await provider.createPlaylist(cleanName);
                } catch (error) {
                  if (!context.mounted) return;
                  showOperationFailure(
                    context,
                    action: 'Could not create playlist',
                    error: error,
                  );
                  return;
                }
                if (!context.mounted) return;

                final createdPlaylists = provider.playlists
                    .where(
                      (playlist) =>
                          !previousIds.contains(playlist.id) &&
                          playlist.name == cleanName,
                    )
                    .toList(growable: false);
                if (createdPlaylists.isEmpty) {
                  showOperationFailure(
                    context,
                    action: 'Could not add song to the new playlist',
                    error: StateError('the new playlist was not found'),
                  );
                  return;
                }

                try {
                  await provider.addSongToPlaylist(
                    createdPlaylists.last.id,
                    song,
                  );
                } catch (error) {
                  if (!context.mounted) return;
                  showOperationFailure(
                    context,
                    action: 'Playlist created, but the song was not added',
                    error: error,
                  );
                  return;
                }
                if (context.mounted) {
                  Navigator.of(context).pop();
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
                        final alreadyIn = playlist.songIds.contains(song.id);
                        return Material(
                          color: Colors.transparent,
                          child: ListTile(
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
                                ? Icon(Icons.check_circle_rounded, color: ac)
                                : Icon(
                                    Icons.add_circle_outline_rounded,
                                    color: tc.withValues(alpha: 0.6),
                                  ),
                            onTap: alreadyIn
                                ? null
                                : () async {
                                    final messenger = ScaffoldMessenger.of(ctx);
                                    try {
                                      await ctx
                                          .read<MusicProvider>()
                                          .addSongToPlaylist(playlist.id, song);
                                    } catch (error) {
                                      if (!ctx.mounted) return;
                                      showOperationFailure(
                                        ctx,
                                        action:
                                            'Could not add song to playlist',
                                        error: error,
                                      );
                                      return;
                                    }
                                    if (ctx.mounted) {
                                      Navigator.of(ctx).pop();
                                      messenger.showSnackBar(
                                        SnackBar(
                                          content: Text(
                                            'Added to "${playlist.name}"',
                                            style: const TextStyle(
                                              fontWeight: FontWeight.w800,
                                            ),
                                          ),
                                          behavior: SnackBarBehavior.floating,
                                          shape: RoundedRectangleBorder(
                                            borderRadius: BorderRadius.circular(
                                              12,
                                            ),
                                          ),
                                          duration: const Duration(seconds: 2),
                                        ),
                                      );
                                    }
                                  },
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

class _NewPlaylistDialog extends StatefulWidget {
  const _NewPlaylistDialog({
    required this.palette,
    required this.textColor,
    required this.accentColor,
  });

  final BrutalPalette palette;
  final Color textColor;
  final Color accentColor;

  @override
  State<_NewPlaylistDialog> createState() => _NewPlaylistDialogState();
}

class _NewPlaylistDialogState extends State<_NewPlaylistDialog> {
  late final TextEditingController _controller = TextEditingController();

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      backgroundColor: widget.palette.surface,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(20),
        side: const BorderSide(color: Colors.black, width: 3),
      ),
      title: Text(
        'New Playlist',
        style: TextStyle(color: widget.textColor, fontWeight: FontWeight.w900),
      ),
      content: TextField(
        controller: _controller,
        autofocus: true,
        style: TextStyle(color: widget.textColor),
        decoration: InputDecoration(
          hintText: 'Playlist name',
          hintStyle: TextStyle(color: widget.textColor.withValues(alpha: 0.45)),
          enabledBorder: UnderlineInputBorder(
            borderSide: BorderSide(color: widget.accentColor, width: 2),
          ),
          focusedBorder: UnderlineInputBorder(
            borderSide: BorderSide(color: widget.accentColor, width: 2),
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: Text(
            'Cancel',
            style: TextStyle(color: widget.textColor.withValues(alpha: 0.6)),
          ),
        ),
        TextButton(
          onPressed: () => Navigator.pop(context, _controller.text),
          child: Text(
            'Create',
            style: TextStyle(
              color: widget.accentColor,
              fontWeight: FontWeight.w900,
            ),
          ),
        ),
      ],
    );
  }
}
