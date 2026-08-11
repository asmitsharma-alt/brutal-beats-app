import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:provider/provider.dart';

import '../models/song_model.dart';
import '../providers/music_provider.dart';
import '../services/lyrics_service.dart';

class LyricsPanel extends StatefulWidget {
  const LyricsPanel({super.key, required this.song});

  final BrutalSong song;

  @override
  State<LyricsPanel> createState() => _LyricsPanelState();
}

class _LyricsPanelState extends State<LyricsPanel> {
  late Future<LyricsDocument?> _lyricsFuture;

  @override
  void initState() {
    super.initState();
    _lyricsFuture = context.read<MusicProvider>().loadLyrics(widget.song);
  }

  @override
  void didUpdateWidget(covariant LyricsPanel oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.song.id == widget.song.id) return;
    _lyricsFuture = context.read<MusicProvider>().loadLyrics(widget.song);
  }

  @override
  Widget build(BuildContext context) {
    return FutureBuilder<LyricsDocument?>(
      future: _lyricsFuture,
      builder: (context, snapshot) {
        if (snapshot.connectionState != ConnectionState.done) {
          return const _LyricsLoading();
        }

        if (snapshot.hasError) {
          return _LyricsMessage(
            title: 'Lyrics failed to load',
            body: '${snapshot.error}',
          );
        }

        final lyrics = snapshot.data;
        if (lyrics == null) {
          return const _LyricsMessage(
            title: 'No lyrics found',
            body: 'This track has no embedded lyrics and no API match.',
          );
        }

        return _LyricsContent(song: widget.song, lyrics: lyrics);
      },
    );
  }
}

class _LyricsLoading extends StatelessWidget {
  const _LyricsLoading();

  @override
  Widget build(BuildContext context) {
    final textColor =
        Theme.of(context).textTheme.bodyLarge?.color ?? Colors.black;

    return Center(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          SizedBox.square(
            dimension: 34,
            child: CircularProgressIndicator(strokeWidth: 4, color: textColor),
          ),
          const SizedBox(height: 12),
          Text(
            'Loading lyrics',
            textAlign: TextAlign.center,
            style: TextStyle(
              color: textColor,
              fontSize: 18,
              fontWeight: FontWeight.w900,
            ),
          ),
        ],
      ),
    );
  }
}

class _LyricsMessage extends StatelessWidget {
  const _LyricsMessage({required this.title, required this.body});

  final String title;
  final String body;

  @override
  Widget build(BuildContext context) {
    final textColor =
        Theme.of(context).textTheme.bodyLarge?.color ?? Colors.black;

    return Center(
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 14),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(
              title,
              textAlign: TextAlign.center,
              style: TextStyle(
                color: textColor,
                fontSize: 21,
                fontWeight: FontWeight.w900,
              ),
            ),
            const SizedBox(height: 10),
            Text(
              body,
              textAlign: TextAlign.center,
              style: TextStyle(
                color: textColor.withValues(alpha: 0.7),
                fontSize: 14,
                fontWeight: FontWeight.w800,
                height: 1.4,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _LyricsContent extends StatelessWidget {
  const _LyricsContent({required this.song, required this.lyrics});

  final BrutalSong song;
  final LyricsDocument lyrics;

  @override
  Widget build(BuildContext context) {
    final palette = context.select(
      (MusicProvider music) => music.activePalette,
    );
    final textColor =
        Theme.of(context).textTheme.bodyLarge?.color ?? Colors.black;

    final status = [
      lyrics.source,
      lyrics.isSynced ? 'Synced' : 'Plain',
      if (lyrics.isInstrumental) 'Instrumental',
    ].join('  •  ');

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          status,
          style: TextStyle(
            color: textColor.withValues(alpha: 0.56),
            fontSize: 12,
            fontWeight: FontWeight.w900,
          ),
        ),
        const SizedBox(height: 14),
        Expanded(
          child: lyrics.isSynced
              ? _SyncedLyricsView(
                  song: song,
                  lyrics: lyrics,
                  activeColor: palette.pink,
                )
              : _PlainLyricsView(lyrics: lyrics),
        ),
      ],
    );
  }
}

class _PlainLyricsView extends StatelessWidget {
  const _PlainLyricsView({required this.lyrics});

  final LyricsDocument lyrics;

  @override
  Widget build(BuildContext context) {
    final textColor =
        Theme.of(context).textTheme.bodyLarge?.color ?? Colors.black;

    return ListView.separated(
      padding: const EdgeInsets.fromLTRB(0, 16, 0, 40),
      itemCount: lyrics.lines.length,
      separatorBuilder: (_, _) => const SizedBox(height: 12),
      itemBuilder: (context, index) {
        final line = lyrics.lines[index];
        return Text(
          line.text,
          style: TextStyle(
            color: textColor.withValues(alpha: 0.9),
            fontSize: 20,
            fontWeight: FontWeight.w800,
            height: 1.45,
          ),
        );
      },
    );
  }
}

class _SyncedLyricsView extends StatefulWidget {
  const _SyncedLyricsView({
    required this.song,
    required this.lyrics,
    required this.activeColor,
  });

  final BrutalSong song;
  final LyricsDocument lyrics;
  final Color activeColor;

  @override
  State<_SyncedLyricsView> createState() => _SyncedLyricsViewState();
}

class _SyncedLyricsViewState extends State<_SyncedLyricsView> {
  final ScrollController _scrollController = ScrollController();
  final Map<int, BuildContext> _mountedLineContexts = <int, BuildContext>{};
  late Stream<int> _activeIndexStream;
  Timer? _resyncTimer;
  int _currentActiveIndex = -1;
  int _syncGeneration = 0;
  bool _manualScrollInProgress = false;

  @override
  void initState() {
    super.initState();
    _configureActiveIndexStream();
  }

  @override
  void didUpdateWidget(covariant _SyncedLyricsView oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.song.id != widget.song.id ||
        !identical(oldWidget.lyrics, widget.lyrics)) {
      _configureActiveIndexStream();
      _mountedLineContexts.clear();
      _currentActiveIndex = -1;
      _syncGeneration++;
      _manualScrollInProgress = false;
      _resyncTimer?.cancel();
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && _scrollController.hasClients) {
          _scrollController.jumpTo(0);
        }
      });
    }
  }

  @override
  void dispose() {
    _resyncTimer?.cancel();
    _mountedLineContexts.clear();
    _scrollController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final textColor =
        Theme.of(context).textTheme.bodyLarge?.color ?? Colors.black;

    return StreamBuilder<int>(
      stream: _activeIndexStream,
      initialData: _activeIndexForCurrentPosition(),
      builder: (context, snapshot) {
        final activeIndex = snapshot.data ?? -1;

        if (activeIndex != _currentActiveIndex) {
          _currentActiveIndex = activeIndex;
          _queueSync(immediate: !_manualScrollInProgress);
        }

        return NotificationListener<UserScrollNotification>(
          onNotification: (notification) {
            if (notification.direction == ScrollDirection.idle) {
              _manualScrollInProgress = false;
              _queueSync();
            } else {
              _manualScrollInProgress = true;
              _syncGeneration++;
              _resyncTimer?.cancel();
            }
            return false;
          },
          child: ListView.builder(
            controller: _scrollController,
            padding: const EdgeInsets.fromLTRB(0, 140, 0, 180),
            itemCount: widget.lyrics.lines.length,
            itemBuilder: (context, index) {
              final line = widget.lyrics.lines[index];
              final isActive = index == activeIndex;
              final isPassed = index < activeIndex;
              final positionStream = context.read<MusicProvider>().musicService.positionStream;

              return _MountedLyricsLine(
                index: index,
                onMounted: _registerLineContext,
                onUnmounted: _unregisterLineContext,
                child: InkWell(
                  onTap: () {
                    if (line.start != null) {
                      context.read<MusicProvider>().musicService.seek(line.start!);
                    }
                  },
                  borderRadius: BorderRadius.circular(8),
                  child: _KaraokeLineWidget(
                    line: line,
                    isActive: isActive,
                    isPassed: isPassed,
                    activeColor: widget.activeColor,
                    textColor: textColor,
                    positionStream: positionStream,
                  ),
                ),
              );
            },
          ),
        );
      },
    );
  }

  void _queueSync({bool immediate = false}) {
    if (_currentActiveIndex < 0 ||
        _currentActiveIndex >= widget.lyrics.lines.length) {
      return;
    }

    _resyncTimer?.cancel();
    final index = _currentActiveIndex;
    final generation = ++_syncGeneration;
    if (immediate) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && generation == _syncGeneration) {
          unawaited(_ensureVisible(index, generation));
        }
      });
      return;
    }

    _resyncTimer = Timer(const Duration(milliseconds: 900), () {
      if (!mounted || generation != _syncGeneration) return;
      unawaited(_ensureVisible(index, generation));
    });
  }

  Future<void> _ensureVisible(int index, int generation) async {
    if (!mounted ||
        generation != _syncGeneration ||
        index < 0 ||
        index >= widget.lyrics.lines.length ||
        _manualScrollInProgress) {
      return;
    }

    var targetContext = _mountedLineContexts[index];
    if (targetContext == null && _scrollController.hasClients) {
      final position = _scrollController.position;
      if (position.hasContentDimensions && position.maxScrollExtent > 0) {
        // ListView only builds nearby rows. Move close enough to materialize a
        // distant active line before asking ensureVisible for exact alignment.
        final denominator = math.max(1, widget.lyrics.lines.length - 1);
        final fraction = index / denominator;
        final estimatedOffset = (position.maxScrollExtent * fraction)
            .clamp(0.0, position.maxScrollExtent)
            .toDouble();
        try {
          await _scrollController.animateTo(
            estimatedOffset,
            duration: const Duration(milliseconds: 280),
            curve: Curves.easeOutCubic,
          );
        } catch (_) {
          return;
        }
        if (!mounted ||
            generation != _syncGeneration ||
            _manualScrollInProgress) {
          return;
        }
        targetContext = _mountedLineContexts[index];
      }
    }

    if (targetContext == null || !targetContext.mounted) return;
    try {
      await Scrollable.ensureVisible(
        targetContext,
        alignment: 0.36,
        duration: const Duration(milliseconds: 360),
        curve: Curves.easeOutCubic,
      );
    } catch (_) {
      // A route or song change can detach the target during the animation.
    }
  }

  void _configureActiveIndexStream() {
    final music = context.read<MusicProvider>();
    _activeIndexStream = music.musicService.positionStream
        .map(
          (position) => music.currentSong?.id == widget.song.id
              ? activeLyricsLineIndex(widget.lyrics.lines, position)
              : -1,
        )
        .distinct();
  }

  int _activeIndexForCurrentPosition() {
    final music = context.read<MusicProvider>();
    if (music.currentSong?.id != widget.song.id) return -1;
    return activeLyricsLineIndex(
      widget.lyrics.lines,
      music.musicService.currentPosition,
    );
  }

  void _registerLineContext(int index, BuildContext context) {
    _mountedLineContexts[index] = context;
  }

  void _unregisterLineContext(int index, BuildContext context) {
    if (identical(_mountedLineContexts[index], context)) {
      _mountedLineContexts.remove(index);
    }
  }
}

typedef _LyricsLineContextCallback =
    void Function(int index, BuildContext context);

/// Registers only rows materialized by the lazy list. Unlike one GlobalKey per
/// lyric line, this map stays proportional to the visible/cache window even for
/// the maximum accepted 20,000-line document.
class _MountedLyricsLine extends StatefulWidget {
  const _MountedLyricsLine({
    required this.index,
    required this.onMounted,
    required this.onUnmounted,
    required this.child,
  });

  final int index;
  final _LyricsLineContextCallback onMounted;
  final _LyricsLineContextCallback onUnmounted;
  final Widget child;

  @override
  State<_MountedLyricsLine> createState() => _MountedLyricsLineState();
}

class _MountedLyricsLineState extends State<_MountedLyricsLine> {
  @override
  void didUpdateWidget(covariant _MountedLyricsLine oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.index != widget.index) {
      oldWidget.onUnmounted(oldWidget.index, context);
    }
  }

  @override
  void dispose() {
    widget.onUnmounted(widget.index, context);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    widget.onMounted(widget.index, context);
    return widget.child;
  }
}

/// Returns the last timed line at or before [position] in O(log n).
///
/// Synced lyric documents are timestamp-sorted by [LyricsDocument]. Null
/// timestamps, which do not occur in parsed synced documents, sort after timed
/// lines for defensive callers.
@visibleForTesting
int activeLyricsLineIndex(List<LyricsLine> lines, Duration position) {
  var lower = 0;
  var upper = lines.length;
  final positionMicroseconds = position.inMicroseconds;

  while (lower < upper) {
    final middle = lower + ((upper - lower) >> 1);
    final start = lines[middle].start;
    if (start != null && start.inMicroseconds <= positionMicroseconds) {
      lower = middle + 1;
    } else {
      upper = middle;
    }
  }

  return lower - 1;
}

class _KaraokeLineWidget extends StatelessWidget {
  const _KaraokeLineWidget({
    required this.line,
    required this.isActive,
    required this.isPassed,
    required this.activeColor,
    required this.textColor,
    required this.positionStream,
  });

  final LyricsLine line;
  final bool isActive;
  final bool isPassed;
  final Color activeColor;
  final Color textColor;
  final Stream<Duration> positionStream;

  @override
  Widget build(BuildContext context) {
    if (!isActive || !line.hasWordSync) {
      return Padding(
        padding: const EdgeInsets.only(bottom: 14),
        child: AnimatedDefaultTextStyle(
          duration: const Duration(milliseconds: 180),
          style: TextStyle(
            color: isActive
                ? activeColor
                : textColor.withValues(alpha: isPassed ? 0.7 : 0.52),
            fontSize: isActive ? 26 : 21,
            fontWeight: isActive ? FontWeight.w900 : FontWeight.w700,
            height: 1.42,
          ),
          child: Text(line.text),
        ),
      );
    }

    return StreamBuilder<Duration>(
      stream: positionStream,
      builder: (context, snapshot) {
        final position = snapshot.data ?? Duration.zero;

        return Padding(
          padding: const EdgeInsets.only(bottom: 14),
          child: Wrap(
            spacing: 6,
            runSpacing: 6,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              for (final word in line.words)
                _KaraokeWord(
                  word: word,
                  position: position,
                  activeColor: activeColor,
                  textColor: textColor,
                ),
            ],
          ),
        );
      },
    );
  }
}

class _KaraokeWord extends StatelessWidget {
  const _KaraokeWord({
    required this.word,
    required this.position,
    required this.activeColor,
    required this.textColor,
  });

  final LyricsWord word;
  final Duration position;
  final Color activeColor;
  final Color textColor;

  @override
  Widget build(BuildContext context) {
    final isWordActive = position >= word.start &&
        (word.end == null || position <= word.end!);
    final isWordPassed = word.end != null && position > word.end!;

    final color = isWordActive
        ? activeColor
        : isWordPassed
            ? textColor.withValues(alpha: 0.95)
            : textColor.withValues(alpha: 0.45);

    final fontSize = isWordActive ? 27.0 : 22.0;
    final fontWeight = isWordActive
        ? FontWeight.w900
        : isWordPassed
            ? FontWeight.w800
            : FontWeight.w600;

    return AnimatedContainer(
      duration: const Duration(milliseconds: 100),
      padding: EdgeInsets.symmetric(
        horizontal: isWordActive ? 6 : 2,
        vertical: isWordActive ? 3 : 0,
      ),
      decoration: BoxDecoration(
        color: isWordActive
            ? activeColor.withValues(alpha: 0.2)
            : Colors.transparent,
        borderRadius: BorderRadius.circular(6),
        border: isWordActive
            ? Border.all(color: activeColor.withValues(alpha: 0.6), width: 1.5)
            : null,
      ),
      child: AnimatedDefaultTextStyle(
        duration: const Duration(milliseconds: 100),
        style: TextStyle(
          color: color,
          fontSize: fontSize,
          fontWeight: fontWeight,
          height: 1.35,
          shadows: isWordActive
              ? [
                  Shadow(
                    color: activeColor.withValues(alpha: 0.6),
                    blurRadius: 8,
                  ),
                ]
              : null,
        ),
        child: Text(word.text),
      ),
    );
  }
}
