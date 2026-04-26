import 'dart:async';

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
    final music = context.watch<MusicProvider>();
    final palette = music.activePalette;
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
  late List<GlobalKey> _lineKeys;
  Timer? _resyncTimer;
  int _currentActiveIndex = -1;
  bool _manualScrollInProgress = false;

  @override
  void initState() {
    super.initState();
    _lineKeys = List.generate(widget.lyrics.lines.length, (_) => GlobalKey());
  }

  @override
  void didUpdateWidget(covariant _SyncedLyricsView oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.song.id != widget.song.id ||
        oldWidget.lyrics.lines.length != widget.lyrics.lines.length) {
      _lineKeys = List.generate(widget.lyrics.lines.length, (_) => GlobalKey());
      _currentActiveIndex = -1;
      _manualScrollInProgress = false;
      _resyncTimer?.cancel();
    }
  }

  @override
  void dispose() {
    _resyncTimer?.cancel();
    _scrollController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final music = context.watch<MusicProvider>();
    final textColor =
        Theme.of(context).textTheme.bodyLarge?.color ?? Colors.black;

    return StreamBuilder<Duration>(
      stream: music.musicService.positionStream,
      initialData: music.musicService.currentPosition,
      builder: (context, snapshot) {
        final activeIndex = music.currentSong?.id == widget.song.id
            ? _activeLineIndex(
                widget.lyrics.lines,
                snapshot.data ?? Duration.zero,
              )
            : -1;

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

              return Padding(
                key: _lineKeys[index],
                padding: const EdgeInsets.only(bottom: 12),
                child: AnimatedDefaultTextStyle(
                  duration: const Duration(milliseconds: 180),
                  style: TextStyle(
                    color: isActive
                        ? widget.activeColor
                        : textColor.withValues(alpha: isPassed ? 0.7 : 0.52),
                    fontSize: isActive ? 26 : 21,
                    fontWeight: isActive ? FontWeight.w900 : FontWeight.w700,
                    height: 1.42,
                  ),
                  child: Text(line.text),
                ),
              );
            },
          ),
        );
      },
    );
  }

  void _queueSync({bool immediate = false}) {
    if (_currentActiveIndex < 0 || _currentActiveIndex >= _lineKeys.length) {
      return;
    }

    _resyncTimer?.cancel();
    if (immediate) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        _ensureVisible(_currentActiveIndex);
      });
      return;
    }

    _resyncTimer = Timer(const Duration(milliseconds: 900), () {
      if (!mounted) return;
      _ensureVisible(_currentActiveIndex);
    });
  }

  void _ensureVisible(int index) {
    if (!mounted || index < 0 || index >= _lineKeys.length) return;
    final targetContext = _lineKeys[index].currentContext;
    if (targetContext == null) return;

    Scrollable.ensureVisible(
      targetContext,
      alignment: 0.36,
      duration: const Duration(milliseconds: 360),
      curve: Curves.easeOutCubic,
    );
  }

  int _activeLineIndex(List<LyricsLine> lines, Duration position) {
    var active = -1;
    for (var index = 0; index < lines.length; index++) {
      final start = lines[index].start;
      if (start == null) continue;
      if (position >= start) {
        active = index;
        continue;
      }
      break;
    }
    return active;
  }
}
