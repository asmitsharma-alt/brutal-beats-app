import 'package:brutal_beats/models/smart_playlist.dart';
import 'package:brutal_beats/models/song_listening_stats.dart';
import 'package:brutal_beats/models/song_model.dart';
import 'package:brutal_beats/providers/music_provider.dart';
import 'package:brutal_beats/screens/playlist_screen.dart';
import 'package:brutal_beats/screens/smart_playlist_screen.dart';
import 'package:brutal_beats/services/music_service.dart';
import 'package:brutal_beats/theme/app_theme.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:just_audio/just_audio.dart';
import 'package:provider/provider.dart';

void main() {
  group('smart playlist navigation', () {
    testWidgets('opens Recently added with the generated queue', (
      tester,
    ) async {
      _setTestView(tester, const Size(430, 860));
      final newest = _song(
        'newest',
        title: 'Newest track',
        data: '/music/Rock/newest.mp3',
      );
      final older = _song(
        'older',
        title: 'Older track',
        data: '/music/Jazz/older.mp3',
      );
      final provider = _SmartUiMusicProvider(
        songs: [older, newest],
        statsBySongId: {
          newest.id: _stats(firstSeenAt: DateTime.utc(2026, 7, 20)),
          older.id: _stats(firstSeenAt: DateTime.utc(2025, 1, 15)),
        },
      );
      addTearDown(provider.dispose);

      await tester.pumpWidget(
        _app(
          provider: provider,
          home: const Scaffold(body: PlaylistScreen()),
        ),
      );

      await tester.tap(find.text('Recently added'));
      await tester.pumpAndSettle();

      expect(find.byType(SmartPlaylistScreen), findsOneWidget);
      expect(find.text('Newest track'), findsOneWidget);
      expect(find.text('Older track'), findsOneWidget);
      expect(
        tester.getTopLeft(find.text('Newest track')).dy,
        lessThan(tester.getTopLeft(find.text('Older track')).dy),
      );

      await tester.tap(find.text('Newest track'));
      await tester.pump();

      expect(provider.playedSongs, [newest]);
      expect(provider.lastPlayedQueue, [newest, older]);
      expect(tester.takeException(), isNull);
    });

    testWidgets('opens By folder and then the selected folder playlist', (
      tester,
    ) async {
      _setTestView(tester, const Size(430, 860));
      final rock = _song(
        'rock',
        title: 'Rock anthem',
        data: '/music/Rock/anthem.mp3',
      );
      final jazz = _song(
        'jazz',
        title: 'Jazz session',
        data: '/music/Jazz/session.mp3',
      );
      final provider = _SmartUiMusicProvider(songs: [rock, jazz]);
      addTearDown(provider.dispose);

      await tester.pumpWidget(
        _app(
          provider: provider,
          home: const Scaffold(body: PlaylistScreen()),
        ),
      );

      await tester.tap(find.text('By folder'));
      await tester.pumpAndSettle();

      expect(find.byType(FolderSmartPlaylistsScreen), findsOneWidget);
      expect(find.text('Rock'), findsOneWidget);
      expect(find.text('/music/Rock'), findsOneWidget);

      await tester.tap(find.text('Rock'));
      await tester.pumpAndSettle();

      expect(find.byType(SmartPlaylistScreen), findsOneWidget);
      expect(find.text('Rock anthem'), findsOneWidget);
      expect(find.text('Jazz session'), findsNothing);
      expect(tester.takeException(), isNull);
    });

    testWidgets('opens listening stats and renders per-song counts', (
      tester,
    ) async {
      _setTestView(tester, const Size(430, 860));
      final popular = _song('popular', title: 'Repeat favorite');
      final unheard = _song('unheard', title: 'Still unheard');
      final provider = _SmartUiMusicProvider(
        songs: [unheard, popular],
        statsBySongId: {
          popular.id: _stats(
            firstSeenAt: DateTime.utc(2026, 1, 1),
            playCount: 7,
            completedCount: 3,
            listened: const Duration(hours: 2, minutes: 5),
          ),
          unheard.id: _stats(firstSeenAt: DateTime.utc(2026, 2, 1)),
        },
      );
      addTearDown(provider.dispose);

      await tester.pumpWidget(
        _app(
          provider: provider,
          home: const Scaffold(body: PlaylistScreen()),
        ),
      );

      await tester.tap(find.byIcon(Icons.query_stats_rounded));
      await tester.pumpAndSettle();

      expect(find.byType(ListeningStatsScreen), findsOneWidget);
      expect(find.text('2h 5m'), findsOneWidget);
      expect(find.text('7 plays'), findsOneWidget);
      expect(find.text('3 finished'), findsOneWidget);
      expect(find.text('1 tracks heard'), findsOneWidget);
      expect(find.text('7 plays · 2h 5m listened'), findsOneWidget);
      expect(find.text('0 plays · 0s listened'), findsOneWidget);
      expect(
        tester.getTopLeft(find.text('Repeat favorite')).dy,
        lessThan(tester.getTopLeft(find.text('Still unheard')).dy),
      );
      expect(tester.takeException(), isNull);
    });
  });

  testWidgets('smart playlist surfaces fit compact screens at 2x text', (
    tester,
  ) async {
    _setTestView(tester, const Size(320, 568));
    final song = _song(
      'long',
      title: 'An intentionally very long track title for compact screens',
      artist: 'An equally long artist name that must remain constrained',
      data: '/music/A very long folder name for compact screens/track.mp3',
    );
    final provider = _SmartUiMusicProvider(
      songs: [song],
      statsBySongId: {
        song.id: _stats(
          firstSeenAt: DateTime.utc(2026, 7, 20),
          playCount: 1234,
          completedCount: 987,
          listened: const Duration(hours: 123, minutes: 45),
        ),
      },
    );
    addTearDown(provider.dispose);

    final surfaces = <Widget>[
      const Scaffold(body: PlaylistScreen()),
      const SmartPlaylistScreen(
        title: 'Recently added with a deliberately long heading',
        query: SmartPlaylistQuery.recentlyAdded(),
        icon: Icons.fiber_new_rounded,
      ),
      const FolderSmartPlaylistsScreen(),
      const ListeningStatsScreen(),
    ];

    for (final surface in surfaces) {
      await tester.pumpWidget(
        _app(provider: provider, home: surface, textScale: 2),
      );
      await tester.pumpAndSettle();

      expect(
        tester.takeException(),
        isNull,
        reason: '${surface.runtimeType} overflowed at 320x568 with 2x text',
      );
    }
  });

  testWidgets(
    'listening stats keeps its sorted library cached for unrelated updates',
    (tester) async {
      _setTestView(tester, const Size(430, 860));
      final provider = _SmartUiMusicProvider(
        songs: <BrutalSong>[
          for (var index = 0; index < 40; index++)
            _song('$index', title: 'Track ${40 - index}'),
        ],
      );
      addTearDown(provider.dispose);

      await tester.pumpWidget(
        _app(provider: provider, home: const ListeningStatsScreen()),
      );

      final initialSongReads = provider.songGetterCalls;
      final initialStatsReads = provider.statsGetterCalls;
      expect(initialSongReads, greaterThan(0));

      provider.notifyUnrelatedListeners();
      await tester.pump();

      expect(provider.statsGetterCalls, initialStatsReads);
      expect(
        provider.songGetterCalls,
        initialSongReads,
        reason: 'an unrelated notification must not rebuild or re-sort songs',
      );
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'listening stats refreshes duration ranking without a catalog revision',
    (tester) async {
      _setTestView(tester, const Size(430, 860));
      final alpha = _song('alpha', title: 'Alpha');
      final beta = _song('beta', title: 'Beta');
      final provider = _SmartUiMusicProvider(
        songs: [alpha, beta],
        statsBySongId: {
          alpha.id: _stats(
            firstSeenAt: DateTime.utc(2026),
            playCount: 1,
            listened: const Duration(minutes: 1),
          ),
          beta.id: _stats(
            firstSeenAt: DateTime.utc(2026),
            playCount: 1,
            listened: const Duration(minutes: 2),
          ),
        },
      );
      addTearDown(provider.dispose);

      await tester.pumpWidget(
        _app(provider: provider, home: const ListeningStatsScreen()),
      );

      expect(
        tester.getTopLeft(find.text('Beta')).dy,
        lessThan(tester.getTopLeft(find.text('Alpha')).dy),
      );

      provider.replaceStats({
        alpha.id: _stats(
          firstSeenAt: DateTime.utc(2026),
          playCount: 1,
          listened: const Duration(minutes: 3),
        ),
        beta.id: _stats(
          firstSeenAt: DateTime.utc(2026),
          playCount: 1,
          listened: const Duration(minutes: 2),
        ),
      });
      await tester.pump();

      expect(find.text('5m'), findsOneWidget);
      expect(
        tester.getTopLeft(find.text('Alpha')).dy,
        lessThan(tester.getTopLeft(find.text('Beta')).dy),
      );
      expect(tester.takeException(), isNull);
    },
  );
}

Widget _app({
  required MusicProvider provider,
  required Widget home,
  double textScale = 1,
}) {
  final palette = AppTheme.palettes.first;
  return ChangeNotifierProvider<MusicProvider>.value(
    value: provider,
    child: MaterialApp(
      theme: AppTheme.build(isDark: false, palette: palette),
      builder: (context, child) => MediaQuery(
        data: MediaQuery.of(
          context,
        ).copyWith(textScaler: TextScaler.linear(textScale)),
        child: child!,
      ),
      home: home,
    ),
  );
}

void _setTestView(WidgetTester tester, Size size) {
  tester.view.devicePixelRatio = 1;
  tester.view.physicalSize = size;
  addTearDown(tester.view.reset);
}

BrutalSong _song(String id, {String? title, String? artist, String? data}) {
  final source = data ?? '/music/$id.mp3';
  return BrutalSong(
    id: id,
    title: title ?? 'Song $id',
    artist: artist ?? 'Test artist',
    album: 'Test album',
    duration: const Duration(minutes: 3),
    uri: Uri.file(source).toString(),
    data: source,
    artworkId: 0,
    fileExtension: 'mp3',
  );
}

SongListeningStats _stats({
  required DateTime firstSeenAt,
  int playCount = 0,
  int completedCount = 0,
  Duration listened = Duration.zero,
}) {
  return SongListeningStats(
    firstSeenAt: firstSeenAt,
    playCount: playCount,
    completedCount: completedCount,
    totalListenedDuration: listened,
  );
}

class _SmartUiMusicProvider extends MusicProvider {
  _SmartUiMusicProvider({
    required List<BrutalSong> songs,
    Map<String, SongListeningStats> statsBySongId =
        const <String, SongListeningStats>{},
  }) : _songs = List<BrutalSong>.unmodifiable(songs),
       _statsBySongId = Map<String, SongListeningStats>.unmodifiable(
         statsBySongId,
       ),
       super(
         musicService: MusicService(
           deck: _FakeMusicDeck(),
           sessionInitializer: _initializeTestSession,
         ),
       );

  static const SmartPlaylistEngine _engine = SmartPlaylistEngine();

  final List<BrutalSong> _songs;
  Map<String, SongListeningStats> _statsBySongId;
  final List<BrutalSong> playedSongs = <BrutalSong>[];
  List<BrutalSong> lastPlayedQueue = const <BrutalSong>[];
  int songGetterCalls = 0;
  int statsGetterCalls = 0;
  int _statsRevision = 0;

  @override
  List<BrutalSong> get songs {
    songGetterCalls++;
    return _songs;
  }

  @override
  List<BrutalSong> get catalogReferencedSongs => songs;

  @override
  int get listeningStatsRevision => _statsRevision;

  @override
  Map<String, SongListeningStats> get listeningStatsBySongId {
    statsGetterCalls++;
    return _statsBySongId;
  }

  @override
  SongListeningStats? listeningStatsFor(String songId) =>
      _statsBySongId[songId];

  @override
  List<String> get smartPlaylistFolders => _engine.foldersFor(_songs);

  @override
  List<BrutalSong> smartPlaylistSongs(SmartPlaylistQuery query) {
    return _engine.resolve(
      query: query,
      songs: _songs,
      statsBySongId: _statsBySongId,
    );
  }

  @override
  Future<void> playSong(BrutalSong song, {List<BrutalSong>? queue}) async {
    playedSongs.add(song);
    lastPlayedQueue = List<BrutalSong>.unmodifiable(queue ?? [song]);
  }

  void notifyUnrelatedListeners() => notifyListeners();

  void replaceStats(Map<String, SongListeningStats> statsBySongId) {
    _statsBySongId = Map<String, SongListeningStats>.unmodifiable(
      statsBySongId,
    );
    _statsRevision++;
    notifyListeners();
  }
}

Future<void> _initializeTestSession() async {}

class _FakeMusicDeck implements MusicDeck {
  @override
  Stream<Duration> get positionStream => const Stream<Duration>.empty();

  @override
  Stream<Duration?> get durationStream => const Stream<Duration?>.empty();

  @override
  Stream<bool> get playingStream => const Stream<bool>.empty();

  @override
  Stream<ProcessingState> get processingStateStream =>
      const Stream<ProcessingState>.empty();

  @override
  Stream<Object> get errorStream => const Stream<Object>.empty();

  @override
  Duration get position => Duration.zero;

  @override
  Duration? get duration => const Duration(minutes: 3);

  @override
  bool get playing => false;

  @override
  ProcessingState get processingState => ProcessingState.ready;

  @override
  Future<void> setSource(Uri uri) async {}

  @override
  Future<void> setVolume(double volume) async {}

  @override
  Future<void> seek(Duration position) async {}

  @override
  Future<void> play() async {}

  @override
  Future<void> pause() async {}

  @override
  Future<void> stop() async {}

  @override
  Future<void> dispose() async {}
}
