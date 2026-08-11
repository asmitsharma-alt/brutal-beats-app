import 'dart:async';

import 'package:brutal_beats/models/audio_display_settings.dart';
import 'package:brutal_beats/models/audio_file_info.dart';
import 'package:brutal_beats/models/playlist_model.dart';
import 'package:brutal_beats/models/song_model.dart';
import 'package:brutal_beats/providers/music_provider.dart';
import 'package:brutal_beats/screens/app_shell.dart';
import 'package:brutal_beats/screens/favorites_screen.dart';
import 'package:brutal_beats/screens/home_screen.dart';
import 'package:brutal_beats/screens/jiosaavn_screen.dart';
import 'package:brutal_beats/screens/onboarding_screen.dart';
import 'package:brutal_beats/screens/player_screen.dart';
import 'package:brutal_beats/screens/playlist_screen.dart';
import 'package:brutal_beats/screens/search_screen.dart';
import 'package:brutal_beats/screens/settings_screen.dart';
import 'package:brutal_beats/services/lyrics_service.dart';
import 'package:brutal_beats/services/music_service.dart';
import 'package:brutal_beats/theme/app_theme.dart';
import 'package:brutal_beats/widgets/add_to_playlist_sheet.dart';
import 'package:brutal_beats/widgets/brutal_button.dart';
import 'package:brutal_beats/widgets/equalizer_bars.dart';
import 'package:brutal_beats/widgets/lyrics_panel.dart';
import 'package:brutal_beats/widgets/mini_player.dart';
import 'package:brutal_beats/widgets/song_card.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:just_audio/just_audio.dart';
import 'package:provider/provider.dart';

void main() {
  group('BrutalButton sizing', () {
    testWidgets('honors explicit compact size while preserving defaults', (
      tester,
    ) async {
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Column(
              children: [
                BrutalButton(
                  key: const ValueKey('explicit'),
                  icon: Icons.play_arrow,
                  backgroundColor: Colors.yellow,
                  compact: true,
                  size: 40,
                  onPressed: () {},
                ),
                BrutalButton(
                  key: const ValueKey('compact-default'),
                  icon: Icons.play_arrow,
                  backgroundColor: Colors.yellow,
                  compact: true,
                  onPressed: () {},
                ),
                BrutalButton(
                  key: const ValueKey('regular-default'),
                  icon: Icons.play_arrow,
                  backgroundColor: Colors.yellow,
                  onPressed: () {},
                ),
              ],
            ),
          ),
        ),
      );

      expect(tester.getSize(find.byKey(const ValueKey('explicit'))).height, 40);
      expect(
        tester.getSize(find.byKey(const ValueKey('compact-default'))).height,
        48,
      );
      expect(
        tester.getSize(find.byKey(const ValueKey('regular-default'))).height,
        54,
      );
    });
  });

  group('SongCard audio metadata', () {
    testWidgets('loads only while list badges are enabled', (tester) async {
      final provider = _TestMusicProvider();
      addTearDown(provider.dispose);
      final firstSong = _song('first');
      final secondSong = _song('second');

      await tester.pumpWidget(_songCardApp(provider, firstSong));
      expect(provider.audioInfoLoads, isEmpty);

      provider.setSongListBadges(true);
      await tester.pump();
      expect(provider.audioInfoLoads, ['first']);

      provider.setSongListBadges(false);
      await tester.pump();
      await tester.pumpWidget(_songCardApp(provider, secondSong));
      expect(provider.audioInfoLoads, ['first']);

      provider.setSongListBadges(true);
      await tester.pump();
      expect(provider.audioInfoLoads, ['first', 'second']);
    });

    testWidgets('favorite persistence failure is reported and rolled back', (
      tester,
    ) async {
      final song = _song('favorite-failure');
      final provider = _TestMusicProvider(favoriteSongs: const []);
      provider.favoriteMutationError = StateError('favorite write failed');
      addTearDown(provider.dispose);

      await tester.pumpWidget(_songCardApp(provider, song));
      await tester.tap(
        find.widgetWithIcon(BrutalButton, Icons.favorite_border_rounded),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 350));

      expect(
        find.text('Could not update favorites: favorite write failed'),
        findsOneWidget,
      );
      expect(provider.isFavorite(song.id), isFalse);
      expect(tester.takeException(), isNull);
    });
  });

  group('Onboarding navigation', () {
    testWidgets('reopened guide pops back to the existing shell route', (
      tester,
    ) async {
      _setTestView(tester, const Size(800, 1000));
      final provider = _TestMusicProvider();
      addTearDown(provider.dispose);
      final navigatorKey = GlobalKey<NavigatorState>();

      await tester.pumpWidget(
        _providerApp(
          provider,
          MaterialApp(
            navigatorKey: navigatorKey,
            home: const Scaffold(body: Text('Existing shell')),
          ),
        ),
      );
      navigatorKey.currentState!.push(
        MaterialPageRoute<void>(
          builder: (_) => const OnboardingScreen(markSeenOnFinish: false),
        ),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));

      await tester.tap(find.text('Skip'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));

      expect(find.text('Existing shell'), findsOneWidget);
      expect(provider.completeOnboardingCalls, 0);
      expect(navigatorKey.currentState!.canPop(), isFalse);
    });

    testWidgets('first run completes once and replaces onboarding', (
      tester,
    ) async {
      _setTestView(tester, const Size(800, 1000));
      final provider = _TestMusicProvider();
      addTearDown(provider.dispose);
      provider.onboardingGate = Completer<void>();
      final navigatorKey = GlobalKey<NavigatorState>();

      await tester.pumpWidget(
        _providerApp(
          provider,
          MaterialApp(
            navigatorKey: navigatorKey,
            home: const OnboardingScreen(),
          ),
        ),
      );

      await tester.tap(find.text('Skip'));
      await tester.tap(find.text('Skip'));
      expect(provider.completeOnboardingCalls, 1);

      provider.onboardingGate!.complete();
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));
      await tester.pump(const Duration(milliseconds: 400));

      expect(find.byType(BrutalBeatsShell), findsOneWidget);
      expect(find.byType(OnboardingScreen), findsNothing);
      expect(navigatorKey.currentState!.canPop(), isFalse);
    });

    testWidgets('save failure remains on onboarding and reports the error', (
      tester,
    ) async {
      _setTestView(tester, const Size(800, 1000));
      final provider = _TestMusicProvider();
      provider.completeOnboardingError = StateError('settings write failed');
      addTearDown(provider.dispose);

      await tester.pumpWidget(
        _providerApp(provider, const MaterialApp(home: OnboardingScreen())),
      );
      await tester.tap(find.text('Skip'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 350));

      expect(find.byType(OnboardingScreen), findsOneWidget);
      expect(
        find.text('Could not save onboarding progress: settings write failed'),
        findsOneWidget,
      );
      expect(
        tester
            .widget<TextButton>(find.widgetWithText(TextButton, 'Skip'))
            .onPressed,
        isNotNull,
      );
      expect(tester.takeException(), isNull);
    });
  });

  group('Compact large-text layouts', () {
    for (final (size, textScale) in [
      (const Size(640, 360), 1.6),
      (const Size(320, 568), 2.0),
    ]) {
      testWidgets('portrait player fits $size at ${textScale}x text', (
        tester,
      ) async {
        _setTestView(tester, size);
        final provider = _TestMusicProvider(
          song: _song(
            'compact',
            title: 'A deliberately long song title for compact screens',
            artist: 'A deliberately long artist name',
          ),
        );
        addTearDown(provider.dispose);

        await tester.pumpWidget(
          _providerApp(
            provider,
            _testApp(home: const PlayerScreen(), textScale: textScale),
          ),
        );
        await tester.pump();

        expect(tester.takeException(), isNull);
      });
    }

    testWidgets('onboarding copy scrolls instead of overflowing', (
      tester,
    ) async {
      _setTestView(tester, const Size(320, 568));
      final provider = _TestMusicProvider();
      addTearDown(provider.dispose);

      await tester.pumpWidget(
        _providerApp(
          provider,
          _testApp(home: const OnboardingScreen(), textScale: 2),
        ),
      );
      await tester.pump();
      expect(tester.takeException(), isNull);

      expect(find.byType(SingleChildScrollView), findsOneWidget);
    });
  });

  group('Player seek tracks', () {
    testWidgets('portrait backdrop is valid and seek commits only on release', (
      tester,
    ) async {
      _setTestView(tester, const Size(500, 900));
      final provider = _TestMusicProvider(song: _song('portrait'));
      addTearDown(provider.dispose);

      await tester.pumpWidget(
        _providerApp(provider, const MaterialApp(home: PlayerScreen())),
      );
      await tester.pump();

      expect(tester.takeException(), isNull);
      await _dragSeekToEnd(
        tester,
        trackKey: 'portrait-seek-track',
        thumbKey: 'portrait-seek-thumb',
        provider: provider,
      );
    });

    testWidgets('landscape seek uses its own rendered track width', (
      tester,
    ) async {
      _setTestView(tester, const Size(900, 600));
      final provider = _TestMusicProvider(song: _song('landscape'));
      addTearDown(provider.dispose);

      await tester.pumpWidget(
        _providerApp(provider, const MaterialApp(home: PlayerScreen())),
      );
      await tester.pump();

      expect(tester.takeException(), isNull);
      await _dragSeekToEnd(
        tester,
        trackKey: 'landscape-seek-track',
        thumbKey: 'landscape-seek-thumb',
        provider: provider,
      );
    });
  });

  testWidgets('queue accepts duplicates and toggles stop-after-current', (
    tester,
  ) async {
    _setTestView(tester, const Size(500, 900));
    final song = _song('duplicate');
    final nightPalette = AppTheme.palettes[2];
    final provider = _TestMusicProvider(song: song, palette: nightPalette);
    addTearDown(provider.dispose);
    await provider.musicService.loadQueue([song, song]);
    final theme = AppTheme.build(isDark: true, palette: nightPalette);

    await tester.pumpWidget(
      _providerApp(
        provider,
        _testApp(home: const PlayerScreen(), theme: theme),
      ),
    );
    await tester.pump();
    await tester.tap(find.text('Tap for queue'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));

    expect(tester.takeException(), isNull);
    expect(
      find.descendant(
        of: find.byType(ReorderableListView),
        matching: find.text('Song duplicate'),
      ),
      findsNWidgets(2),
    );
    expect(find.text('PLAYING'), findsOneWidget);
    final queueHeading = tester.widget<Text>(find.text('Queue'));
    expect(queueHeading.style?.color, theme.colorScheme.onSurface);

    final stopAfterButton = find.byKey(
      const ValueKey('queue-stop-after-current'),
    );
    expect(stopAfterButton, findsOneWidget);
    expect(provider.musicService.stopAfterCurrent, isFalse);
    await tester.tap(stopAfterButton);
    await tester.pump();
    expect(provider.musicService.stopAfterCurrent, isTrue);
    expect(find.text('Stops here'), findsOneWidget);

    await tester.tap(stopAfterButton);
    await tester.pump();
    expect(provider.musicService.stopAfterCurrent, isFalse);
    expect(find.text('Stop after this'), findsOneWidget);
  });

  testWidgets('maximum-size distant lyric stays lazy and scrolls into view', (
    tester,
  ) async {
    _setTestView(tester, const Size(320, 500));
    final song = _song('lyrics');
    const activeLine = LyricsDocument.maxParsedLines - 20;
    final lyrics = LyricsDocument(
      lines: List.generate(
        LyricsDocument.maxParsedLines,
        (index) => LyricsLine(
          text: 'Line $index',
          start: Duration(seconds: index),
        ),
      ),
      source: 'Test',
      isSynced: true,
    );
    final provider = _TestMusicProvider(
      song: song,
      lyrics: lyrics,
      initialPosition: const Duration(seconds: activeLine),
    );
    addTearDown(provider.dispose);

    await tester.pumpWidget(
      _providerApp(
        provider,
        _testApp(
          home: Scaffold(
            body: Padding(
              padding: const EdgeInsets.all(12),
              child: LyricsPanel(song: song),
            ),
          ),
        ),
      ),
    );
    await tester.pump();
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    await tester.pump(const Duration(milliseconds: 400));

    final scrollable = tester.state<ScrollableState>(find.byType(Scrollable));
    expect(scrollable.position.pixels, greaterThan(0));
    expect(find.text('Line $activeLine'), findsOneWidget);
    expect(
      find.byType(AnimatedDefaultTextStyle).evaluate().length,
      lessThan(100),
    );
    expect(tester.takeException(), isNull);
  });

  testWidgets('playlist picker reacts to current playlist membership', (
    tester,
  ) async {
    _setTestView(tester, const Size(500, 800));
    final song = _song('picker');
    final playlist = PlaylistModel(
      id: 'playlist',
      name: 'Test playlist',
      songIds: const [],
      createdAt: DateTime(2026),
    );
    final provider = _TestMusicProvider(songs: [song], playlists: [playlist]);
    addTearDown(provider.dispose);

    await tester.pumpWidget(
      _providerApp(
        provider,
        _testApp(home: const Scaffold(body: PlaylistScreen())),
      ),
    );
    await tester.tap(find.text('Test playlist'));
    await tester.pumpAndSettle();
    final openPicker = find.widgetWithText(BrutalButton, 'Add');
    await tester.ensureVisible(openPicker);
    await tester.tap(openPicker);
    await tester.pumpAndSettle();

    final picker = find.byKey(const ValueKey('song-picker-sheet'));
    expect(picker, findsOneWidget);
    final addButton = find.descendant(
      of: picker,
      matching: find.widgetWithIcon(BrutalButton, Icons.add_rounded),
    );
    expect(addButton, findsOneWidget);
    await tester.tap(addButton);
    await tester.pump();

    expect(
      find.descendant(
        of: picker,
        matching: find.widgetWithIcon(BrutalButton, Icons.check_rounded),
      ),
      findsOneWidget,
    );
    expect(tester.takeException(), isNull);
  });

  group('persistent collection failure feedback', () {
    testWidgets('playlist create failure keeps its dialog open', (
      tester,
    ) async {
      _setTestView(tester, const Size(500, 800));
      final provider = _TestMusicProvider(playlists: const []);
      provider.createPlaylistError = StateError('storage unavailable');
      addTearDown(provider.dispose);

      await tester.pumpWidget(
        _providerApp(
          provider,
          _testApp(home: const Scaffold(body: PlaylistScreen())),
        ),
      );
      await tester.tap(find.widgetWithText(BrutalButton, 'New'));
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(TextField), 'Offline mix');
      await tester.tap(find.widgetWithText(BrutalButton, 'Create'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 350));

      expect(find.text('New playlist'), findsOneWidget);
      expect(
        find.text('Could not create playlist: storage unavailable'),
        findsOneWidget,
      );
      expect(provider.playlists, isEmpty);
      expect(tester.takeException(), isNull);
    });

    testWidgets(
      'playlist create success closes after its controller unmounts',
      (tester) async {
        _setTestView(tester, const Size(500, 800));
        final provider = _TestMusicProvider(playlists: const []);
        addTearDown(provider.dispose);

        await tester.pumpWidget(
          _providerApp(
            provider,
            _testApp(home: const Scaffold(body: PlaylistScreen())),
          ),
        );
        await tester.tap(find.widgetWithText(BrutalButton, 'New'));
        await tester.pumpAndSettle();
        await tester.enterText(find.byType(TextField), 'Saved mix');
        await tester.tap(find.widgetWithText(BrutalButton, 'Create'));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 400));

        expect(find.text('New playlist'), findsNothing);
        expect(provider.playlists.single.name, 'Saved mix');
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets('player playlist failure keeps its sheet open', (tester) async {
      _setTestView(tester, const Size(500, 900));
      final song = _song('player-sheet');
      final playlist = PlaylistModel(
        id: 'player-playlist',
        name: 'Player mix',
        songIds: const [],
        createdAt: DateTime(2026),
      );
      final provider = _TestMusicProvider(song: song, playlists: [playlist]);
      provider.playlistSongMutationError = StateError('write failed');
      addTearDown(provider.dispose);

      await tester.pumpWidget(
        _providerApp(provider, const MaterialApp(home: PlayerScreen())),
      );
      await tester.pump();
      await tester.longPress(find.byKey(const ValueKey('artwork')));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));
      expect(find.text('Add to Playlist'), findsOneWidget);

      await tester.tap(find.text('Player mix'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 350));

      expect(find.text('Add to Playlist'), findsOneWidget);
      expect(
        find.text('Could not add song to playlist: write failed'),
        findsOneWidget,
      );
      expect(provider.playlists.single.songIds, isEmpty);
      expect(tester.takeException(), isNull);
    });

    testWidgets('player keeps sheet open when adding to a new playlist fails', (
      tester,
    ) async {
      _setTestView(tester, const Size(500, 900));
      final provider = _TestMusicProvider(
        song: _song('new-player-sheet'),
        playlists: const [],
      );
      provider.playlistSongMutationError = StateError('song write failed');
      addTearDown(provider.dispose);

      await tester.pumpWidget(
        _providerApp(provider, const MaterialApp(home: PlayerScreen())),
      );
      await tester.pump();
      await tester.longPress(find.byKey(const ValueKey('artwork')));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));
      await tester.tap(find.text('Create new playlist'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
      await tester.enterText(find.byType(TextField), 'New offline mix');
      await tester.tap(find.widgetWithText(TextButton, 'Create'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 350));

      expect(find.text('Add to Playlist'), findsOneWidget);
      expect(
        find.text(
          'Playlist created, but the song was not added: song write failed',
        ),
        findsOneWidget,
      );
      expect(provider.playlists.single.name, 'New offline mix');
      expect(provider.playlists.single.songIds, isEmpty);
      expect(tester.takeException(), isNull);
    });

    testWidgets('folder removal failure is reported and retained', (
      tester,
    ) async {
      _setTestView(tester, const Size(420, 900));
      const folder = r'C:\Music';
      final provider = _TestMusicProvider(musicFolders: const [folder]);
      provider.musicFolderMutationError = StateError('folder write failed');
      addTearDown(provider.dispose);

      await tester.pumpWidget(
        _providerApp(
          provider,
          _testApp(home: const Scaffold(body: SettingsScreen())),
        ),
      );
      final removeButton = find.byKey(ValueKey('remove-music-folder-$folder'));
      await tester.scrollUntilVisible(
        removeButton,
        250,
        scrollable: find.byType(Scrollable).first,
      );
      await tester.tap(removeButton);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 350));

      expect(
        find.text('Could not remove music folder: folder write failed'),
        findsOneWidget,
      );
      expect(provider.musicFolders, const [folder]);
      expect(tester.takeException(), isNull);
    });

    testWidgets('settings switch failure is reported and rolled back', (
      tester,
    ) async {
      _setTestView(tester, const Size(420, 900));
      final provider = _TestMusicProvider();
      provider.settingMutationError = StateError('setting write failed');
      addTearDown(provider.dispose);

      await tester.pumpWidget(
        _providerApp(
          provider,
          _testApp(home: const Scaffold(body: SettingsScreen())),
        ),
      );
      await tester.tap(find.byType(Switch).first);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 350));

      expect(
        find.text('Could not change dark mode: setting write failed'),
        findsOneWidget,
      );
      expect(tester.widget<Switch>(find.byType(Switch).first).value, isFalse);
      expect(tester.takeException(), isNull);
    });
  });

  group('UI coverage smoke tests', () {
    testWidgets('HomeScreen renders and applies a local search query', (
      tester,
    ) async {
      _setTestView(tester, const Size(360, 720));
      final provider = _TestMusicProvider();
      addTearDown(provider.dispose);

      await tester.pumpWidget(
        _providerApp(
          provider,
          _testApp(home: const Scaffold(body: HomeScreen()), textScale: 1.3),
        ),
      );

      expect(find.text('Brutal Beats'), findsOneWidget);
      expect(find.text('No tracks on this shelf'), findsOneWidget);
      await tester.enterText(find.byType(TextField), 'missing');
      await tester.pump();

      expect(provider.searchQuery, 'missing');
      expect(
        find.text('Try a different title, artist, or album.'),
        findsOneWidget,
      );
      expect(tester.takeException(), isNull);
    });

    testWidgets('SearchScreen changes lane and keeps bright-field contrast', (
      tester,
    ) async {
      _setTestView(tester, const Size(360, 680));
      final nightPalette = AppTheme.palettes[2];
      final provider = _TestMusicProvider(palette: nightPalette);
      addTearDown(provider.dispose);

      await tester.pumpWidget(
        _providerApp(
          provider,
          _testApp(
            home: const Scaffold(body: SearchScreen()),
            theme: AppTheme.build(isDark: true, palette: nightPalette),
            textScale: 1.3,
          ),
        ),
      );

      final field = tester.widget<TextField>(find.byType(TextField));
      expect(field.style?.color, Colors.black);
      expect(field.decoration?.hintText, 'Search song title');
      await tester.tap(find.text('Artist'));
      await tester.pump();

      final updatedField = tester.widget<TextField>(find.byType(TextField));
      expect(updatedField.decoration?.hintText, 'Search artist name');
      expect(find.text('Filter your library by artist name.'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets('SettingsScreen opens the app guide at large text', (
      tester,
    ) async {
      _setTestView(tester, const Size(360, 720));
      final nightPalette = AppTheme.palettes[2];
      final provider = _TestMusicProvider(palette: nightPalette);
      addTearDown(provider.dispose);

      await tester.pumpWidget(
        _providerApp(
          provider,
          _testApp(
            home: const Scaffold(body: SettingsScreen()),
            theme: AppTheme.build(isDark: true, palette: nightPalette),
            textScale: 1.4,
          ),
        ),
      );

      expect(find.text('Settings'), findsOneWidget);
      final guideButton = find.widgetWithIcon(
        BrutalButton,
        Icons.school_rounded,
      );
      for (var attempt = 0; attempt < 8; attempt++) {
        if (guideButton.evaluate().isNotEmpty) break;
        await tester.drag(find.byType(ListView), const Offset(0, -350));
        await tester.pump();
      }
      expect(guideButton, findsOneWidget);
      await tester.scrollUntilVisible(
        guideButton,
        250,
        scrollable: find.byType(Scrollable).first,
      );
      await tester.pump();
      expect(tester.takeException(), isNull);
      await tester.tap(guideButton);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));

      expect(find.byType(OnboardingScreen), findsOneWidget);
      expect(find.text('How To Use Brutal Beats'), findsOneWidget);
      final skip = tester.widget<Text>(find.text('Skip'));
      expect(skip.style?.color, Colors.white);
      expect(tester.takeException(), isNull);
    });

    testWidgets('SettingsScreen controls gapless and crossfade duration', (
      tester,
    ) async {
      _setTestView(tester, const Size(420, 900));
      final provider = _TestMusicProvider();
      addTearDown(provider.dispose);

      await tester.pumpWidget(
        _providerApp(
          provider,
          _testApp(home: const Scaffold(body: SettingsScreen())),
        ),
      );

      final toggle = find.byKey(const ValueKey('seamless-crossfade-switch'));
      final slider = find.byKey(const ValueKey('seamless-crossfade-slider'));
      expect(toggle, findsOneWidget);
      expect(slider, findsOneWidget);
      expect(find.text('Gapless · next track is preloaded'), findsOneWidget);

      await tester.tap(toggle);
      await tester.pump();
      expect(provider.crossfadeChanges, <Duration>[const Duration(seconds: 4)]);
      expect(find.text('4 second crossfade'), findsOneWidget);

      await tester.drag(slider, const Offset(1000, 0));
      await tester.pump();
      expect(provider.crossfadeChanges.last, const Duration(seconds: 8));
      expect(find.text('8 second crossfade'), findsOneWidget);

      await tester.tap(toggle);
      await tester.pump();
      expect(provider.crossfadeChanges.last, Duration.zero);
      expect(find.text('Gapless · next track is preloaded'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets('SettingsScreen exposes persisted audio display controls', (
      tester,
    ) async {
      _setTestView(tester, const Size(420, 900));
      final provider = _TestMusicProvider();
      addTearDown(provider.dispose);

      await tester.pumpWidget(
        _providerApp(
          provider,
          _testApp(home: const Scaffold(body: SettingsScreen())),
        ),
      );

      final infoToggle = find.byKey(const ValueKey('audio-display-info-panel'));
      await tester.scrollUntilVisible(
        infoToggle,
        250,
        scrollable: find.byType(Scrollable).first,
      );
      await tester.tap(
        find.descendant(of: infoToggle, matching: find.byType(Switch)),
      );
      await tester.pump();
      expect(provider.audioDisplaySettings.showAudioInfoPanel, isFalse);

      final badgesToggle = find.byKey(
        const ValueKey('audio-display-song-list-badges'),
      );
      await tester.scrollUntilVisible(
        badgesToggle,
        180,
        scrollable: find.byType(Scrollable).first,
      );
      await tester.tap(
        find.descendant(of: badgesToggle, matching: find.byType(Switch)),
      );
      await tester.pump();
      expect(provider.audioDisplaySettings.showSongListBadges, isTrue);
      expect(tester.takeException(), isNull);
    });

    testWidgets(
      'SettingsScreen confirms restore, cancels, and reports errors',
      (tester) async {
        _setTestView(tester, const Size(420, 900));
        final provider = _TestMusicProvider();
        addTearDown(provider.dispose);

        await tester.pumpWidget(
          _providerApp(
            provider,
            _testApp(home: const Scaffold(body: SettingsScreen())),
          ),
        );

        final restoreButton = find.byKey(
          const ValueKey('backup-restore-button'),
        );
        for (var attempt = 0; attempt < 5; attempt++) {
          if (restoreButton.evaluate().isNotEmpty) break;
          await tester.drag(find.byType(ListView), const Offset(0, -400));
          await tester.pump();
        }
        expect(restoreButton, findsOneWidget);
        await tester.scrollUntilVisible(
          restoreButton,
          250,
          scrollable: find.byType(Scrollable).first,
        );
        await tester.pump();
        await tester.tap(restoreButton);
        await tester.pumpAndSettle();

        expect(find.text('Replace saved data?'), findsOneWidget);
        await tester.tap(find.byKey(const ValueKey('backup-restore-cancel')));
        await tester.pumpAndSettle();
        expect(provider.restoreBackupCalls, 0);

        provider.restoreBackupError = const FormatException('broken archive');
        await tester.tap(restoreButton);
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(const ValueKey('backup-restore-confirm')));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 400));

        expect(provider.restoreBackupCalls, 1);
        expect(find.text('Restore failed: broken archive'), findsOneWidget);
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets('FavoritesScreen removes its rendered favorite', (
      tester,
    ) async {
      _setTestView(tester, const Size(420, 720));
      final song = _song('favorite');
      final provider = _TestMusicProvider(favoriteSongs: [song]);
      addTearDown(provider.dispose);

      await tester.pumpWidget(
        _providerApp(
          provider,
          _testApp(home: const Scaffold(body: FavoritesScreen())),
        ),
      );

      expect(find.text('Song favorite'), findsOneWidget);
      await tester.tap(
        find.widgetWithIcon(BrutalButton, Icons.favorite_rounded),
      );
      await tester.pump();

      expect(find.text('Song favorite'), findsNothing);
      expect(find.text('No favorites yet'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets('JioSaavnScreen submits an in-memory search result', (
      tester,
    ) async {
      _setTestView(tester, const Size(380, 720));
      final nightPalette = AppTheme.palettes[2];
      final result = _song('online', title: 'Online result');
      final provider = _TestMusicProvider(
        palette: nightPalette,
        jioSearchResults: [result],
      );
      addTearDown(provider.dispose);

      await tester.pumpWidget(
        _providerApp(
          provider,
          _testApp(
            home: const Scaffold(body: JioSaavnScreen()),
            theme: AppTheme.build(isDark: true, palette: nightPalette),
          ),
        ),
      );

      final field = tester.widget<TextField>(find.byType(TextField));
      expect(field.style?.color, Colors.black);
      expect(find.text('Internet search'), findsOneWidget);
      await tester.enterText(find.byType(TextField), 'online query');
      await tester.tap(find.byTooltip('Search'));
      await tester.pump();

      expect(provider.jioSearchCalls, ['online query']);
      expect(find.text('Online result'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets('MiniPlayer renders and delegates play', (tester) async {
      _setTestView(tester, const Size(340, 620));
      final provider = _TestMusicProvider(song: _song('mini'));
      addTearDown(provider.dispose);

      await tester.pumpWidget(
        _providerApp(
          provider,
          _testApp(
            home: const Scaffold(body: Align(child: MiniPlayer())),
            textScale: 1.5,
          ),
        ),
      );

      expect(find.text('Song mini'), findsOneWidget);
      await tester.tap(
        find.widgetWithIcon(BrutalButton, Icons.play_arrow_rounded),
      );
      await tester.pump();

      expect(provider.togglePlayPauseCalls, 1);
      expect(tester.takeException(), isNull);
    });

    testWidgets('add-to-playlist sheet adds and closes', (tester) async {
      _setTestView(tester, const Size(340, 600));
      final song = _song('sheet');
      final playlist = PlaylistModel(
        id: 'sheet-playlist',
        name: 'Road trip',
        songIds: const [],
        createdAt: DateTime(2026),
      );
      final provider = _TestMusicProvider(playlists: [playlist]);
      addTearDown(provider.dispose);

      await tester.pumpWidget(
        _providerApp(
          provider,
          _testApp(
            textScale: 1.5,
            home: Scaffold(
              body: Builder(
                builder: (context) => Center(
                  child: TextButton(
                    onPressed: () => showAddToPlaylistSheet(context, song),
                    child: const Text('Open sheet'),
                  ),
                ),
              ),
            ),
          ),
        ),
      );

      await tester.tap(find.text('Open sheet'));
      await tester.pumpAndSettle();
      expect(find.text('Add to playlist'), findsOneWidget);
      expect(tester.takeException(), isNull);
      await tester.tap(find.widgetWithText(BrutalButton, 'Add'));
      await tester.pumpAndSettle();

      expect(find.text('Add to playlist'), findsNothing);
      expect(provider.playlists.single.songIds, contains(song.id));
    });

    testWidgets('add-to-playlist sheet stays open when saving fails', (
      tester,
    ) async {
      _setTestView(tester, const Size(340, 600));
      final song = _song('failed-sheet');
      final playlist = PlaylistModel(
        id: 'failed-sheet-playlist',
        name: 'Offline mix',
        songIds: const [],
        createdAt: DateTime(2026),
      );
      final provider = _TestMusicProvider(playlists: [playlist]);
      provider.playlistSongMutationError = StateError('disk full');
      addTearDown(provider.dispose);

      await tester.pumpWidget(
        _providerApp(
          provider,
          _testApp(
            home: Scaffold(
              body: Builder(
                builder: (context) => TextButton(
                  onPressed: () => showAddToPlaylistSheet(context, song),
                  child: const Text('Open failed sheet'),
                ),
              ),
            ),
          ),
        ),
      );

      await tester.tap(find.text('Open failed sheet'));
      await tester.pumpAndSettle();
      await tester.tap(find.widgetWithText(BrutalButton, 'Add'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 350));

      expect(find.text('Add to playlist'), findsOneWidget);
      expect(
        find.text('Could not add song to playlist: disk full'),
        findsOneWidget,
      );
      expect(provider.playlists.single.songIds, isEmpty);
      expect(tester.takeException(), isNull);
    });

    testWidgets('EqualizerBars animates on and settles off', (tester) async {
      Widget app(bool active) => MaterialApp(
        home: Scaffold(
          body: Center(
            child: EqualizerBars(
              key: const ValueKey('equalizer'),
              active: active,
              height: 40,
            ),
          ),
        ),
      );

      List<double> heights() {
        final bars = find.descendant(
          of: find.byType(EqualizerBars),
          matching: find.byType(Container),
        );
        expect(bars, findsNWidgets(5));
        return [
          for (var index = 0; index < 5; index++)
            tester.getSize(bars.at(index)).height,
        ];
      }

      await tester.pumpWidget(app(false));
      final idleHeights = heights();
      expect(idleHeights.toSet(), hasLength(1));

      await tester.pumpWidget(app(true));
      await tester.pump(const Duration(milliseconds: 120));
      expect(heights().toSet().length, greaterThan(1));

      await tester.pumpWidget(app(false));
      await tester.pump(const Duration(milliseconds: 250));
      final settledHeights = heights();
      expect(settledHeights.toSet(), hasLength(1));
      expect(settledHeights.first, closeTo(idleHeights.first, 0.01));
      expect(tester.takeException(), isNull);
    });

    testWidgets('EqualizerBars stays still when Reduce Motion is enabled', (
      tester,
    ) async {
      await tester.pumpWidget(
        const MaterialApp(
          home: MediaQuery(
            data: MediaQueryData(disableAnimations: true),
            child: Scaffold(body: EqualizerBars(active: true, height: 40)),
          ),
        ),
      );

      List<double> heights() {
        final bars = find.descendant(
          of: find.byType(EqualizerBars),
          matching: find.byType(Container),
        );
        return <double>[
          for (var index = 0; index < 5; index++)
            tester.getSize(bars.at(index)).height,
        ];
      }

      final before = heights();
      await tester.pump(const Duration(seconds: 2));
      expect(heights(), before);
      expect(tester.takeException(), isNull);
    });
  });
}

Widget _songCardApp(_TestMusicProvider provider, BrutalSong song) {
  return _providerApp(
    provider,
    MaterialApp(
      home: Scaffold(
        body: SizedBox(
          width: 700,
          child: SongCard(song: song, queue: [song], index: 0),
        ),
      ),
    ),
  );
}

Widget _providerApp(_TestMusicProvider provider, Widget child) {
  return ChangeNotifierProvider<MusicProvider>.value(
    value: provider,
    child: child,
  );
}

Widget _testApp({
  required Widget home,
  double textScale = 1,
  ThemeData? theme,
}) {
  return MaterialApp(
    theme: theme,
    builder: (context, child) => MediaQuery(
      data: MediaQuery.of(
        context,
      ).copyWith(textScaler: TextScaler.linear(textScale)),
      child: child!,
    ),
    home: home,
  );
}

void _setTestView(WidgetTester tester, Size size) {
  tester.view.devicePixelRatio = 1;
  tester.view.physicalSize = size;
  addTearDown(tester.view.reset);
}

Future<void> _dragSeekToEnd(
  WidgetTester tester, {
  required String trackKey,
  required String thumbKey,
  required _TestMusicProvider provider,
}) async {
  final track = find.byKey(ValueKey(trackKey));
  expect(track, findsOneWidget);
  final rect = tester.getRect(track);
  final gesture = await tester.startGesture(
    Offset(rect.left + 1, rect.center.dy),
  );
  await gesture.moveTo(rect.center);
  await tester.pump();
  await gesture.moveTo(Offset(rect.right - 1, rect.center.dy));
  await tester.pump();

  expect(provider.seekCalls, isEmpty);
  final thumb = tester.widget<Align>(find.byKey(ValueKey(thumbKey)));
  expect((thumb.alignment as Alignment).x, greaterThan(0.95));

  await gesture.up();
  await tester.pump();
  expect(provider.seekCalls, hasLength(1));
  expect(provider.seekCalls.single.inMilliseconds, greaterThan(99000));
}

BrutalSong _song(String id, {String? title, String? artist}) {
  return BrutalSong(
    id: id,
    title: title ?? 'Song $id',
    artist: artist ?? 'Artist',
    album: 'Album',
    duration: const Duration(seconds: 100),
    uri: 'file:///music/$id.mp3',
    data: 'file:///music/$id.mp3',
    artworkId: 0,
    fileExtension: 'mp3',
  );
}

class _TestMusicProvider extends MusicProvider {
  factory _TestMusicProvider({
    BrutalSong? song,
    LyricsDocument? lyrics,
    Duration initialPosition = Duration.zero,
    BrutalPalette? palette,
    List<BrutalSong>? songs,
    List<PlaylistModel>? playlists,
    List<String>? musicFolders,
    List<BrutalSong>? favoriteSongs,
    List<BrutalSong>? jioSearchResults,
    Duration crossfadeDuration = Duration.zero,
  }) {
    final deck = _TestMusicDeck(initialPosition: initialPosition);
    final service = MusicService(deck: deck, sessionInitializer: () async {});
    return _TestMusicProvider._(
      service,
      song,
      lyrics,
      palette,
      songs == null ? null : List.of(songs),
      playlists == null ? null : List.of(playlists),
      musicFolders == null ? null : List.of(musicFolders),
      favoriteSongs == null ? null : List.of(favoriteSongs),
      jioSearchResults == null ? null : List.of(jioSearchResults),
      crossfadeDuration,
    );
  }

  _TestMusicProvider._(
    MusicService service,
    this._song,
    this._lyrics,
    this._palette,
    this._songsOverride,
    this._playlistsOverride,
    this._musicFoldersOverride,
    this._favoriteSongsOverride,
    this._jioSearchResults,
    this._crossfadeDurationOverride,
  ) : super(musicService: service);

  BrutalSong? _song;
  final LyricsDocument? _lyrics;
  final BrutalPalette? _palette;
  final List<BrutalSong>? _songsOverride;
  List<PlaylistModel>? _playlistsOverride;
  List<String>? _musicFoldersOverride;
  List<BrutalSong>? _favoriteSongsOverride;
  final List<BrutalSong>? _jioSearchResults;
  Duration _crossfadeDurationOverride;
  List<BrutalSong> _jioSongsOverride = [];
  String _jioQueryOverride = '';
  AudioDisplaySettings _displaySettings = const AudioDisplaySettings();
  final List<String> audioInfoLoads = [];
  final List<Duration> seekCalls = [];
  final List<String> jioSearchCalls = [];
  final List<Duration> crossfadeChanges = [];
  int completeOnboardingCalls = 0;
  int togglePlayPauseCalls = 0;
  int exportBackupCalls = 0;
  int restoreBackupCalls = 0;
  Object? exportBackupError;
  Object? restoreBackupError;
  Object? createPlaylistError;
  Object? playlistSongMutationError;
  Object? musicFolderMutationError;
  Object? favoriteMutationError;
  Object? settingMutationError;
  Object? completeOnboardingError;
  String? exportBackupResult = 'memory://backup';
  bool restoreBackupResult = true;
  Completer<void>? onboardingGate;

  @override
  BrutalSong? get currentSong => _song;

  @override
  bool get isLoading => false;

  @override
  Duration get crossfadeDuration => _crossfadeDurationOverride;

  @override
  bool get isCrossfadeAvailable => true;

  @override
  BrutalPalette get activePalette => _palette ?? super.activePalette;

  @override
  List<BrutalSong> get songs => _songsOverride ?? super.songs;

  @override
  List<PlaylistModel> get playlists => _playlistsOverride ?? super.playlists;

  @override
  List<String> get musicFolders => _musicFoldersOverride ?? super.musicFolders;

  @override
  List<BrutalSong> get favoriteSongs =>
      _favoriteSongsOverride ?? super.favoriteSongs;

  @override
  String get jioSaavnQuery =>
      _jioSearchResults == null ? super.jioSaavnQuery : _jioQueryOverride;

  @override
  List<BrutalSong> get jioSaavnSongs =>
      _jioSearchResults == null ? super.jioSaavnSongs : _jioSongsOverride;

  @override
  bool get isJioSaavnLoading =>
      _jioSearchResults == null ? super.isJioSaavnLoading : false;

  @override
  String? get jioSaavnError =>
      _jioSearchResults == null ? super.jioSaavnError : null;

  @override
  AudioDisplaySettings get audioDisplaySettings => _displaySettings;

  void setSongListBadges(bool value) {
    _displaySettings = _displaySettings.copyWith(showSongListBadges: value);
    notifyListeners();
  }

  @override
  Future<AudioFileInfo?> loadAudioInfoForSong(BrutalSong song) {
    audioInfoLoads.add(song.id);
    return Future<AudioFileInfo?>.value();
  }

  @override
  Future<LyricsDocument?> loadLyrics(BrutalSong song) {
    return Future<LyricsDocument?>.value(_lyrics);
  }

  @override
  bool isFavorite(String songId) {
    final favorites = _favoriteSongsOverride;
    return favorites == null
        ? super.isFavorite(songId)
        : favorites.any((song) => song.id == songId);
  }

  @override
  Future<void> toggleFavorite(BrutalSong song) async {
    final error = favoriteMutationError;
    if (error != null) throw error;
    final favorites = _favoriteSongsOverride;
    if (favorites == null) return super.toggleFavorite(song);
    _favoriteSongsOverride = favorites.any((item) => item.id == song.id)
        ? favorites.where((item) => item.id != song.id).toList()
        : [...favorites, song];
    notifyListeners();
  }

  @override
  Future<void> searchJioSaavn(String value) async {
    final results = _jioSearchResults;
    if (results == null) return super.searchJioSaavn(value);
    _jioQueryOverride = value;
    jioSearchCalls.add(value);
    _jioSongsOverride = List.of(results);
    notifyListeners();
  }

  @override
  Future<void> togglePlayPause() async {
    togglePlayPauseCalls++;
  }

  @override
  Future<void> setCrossfadeDuration(Duration value) async {
    crossfadeChanges.add(value);
    _crossfadeDurationOverride = value;
    notifyListeners();
  }

  Future<void> _setDisplaySettings(AudioDisplaySettings value) async {
    final error = settingMutationError;
    if (error != null) throw error;
    _displaySettings = value;
    notifyListeners();
  }

  @override
  Future<void> setShowAudioInfoPanel(bool value) =>
      _setDisplaySettings(_displaySettings.copyWith(showAudioInfoPanel: value));

  @override
  Future<void> setShowHiResBadge(bool value) =>
      _setDisplaySettings(_displaySettings.copyWith(showHiResBadge: value));

  @override
  Future<void> setShowFileFrequencyInfo(bool value) => _setDisplaySettings(
    _displaySettings.copyWith(showFileFrequencyInfo: value),
  );

  @override
  Future<void> setShowOutputFrequencyInfo(bool value) => _setDisplaySettings(
    _displaySettings.copyWith(showOutputFrequencyInfo: value),
  );

  @override
  Future<void> setShowSongListBadges(bool value) =>
      _setDisplaySettings(_displaySettings.copyWith(showSongListBadges: value));

  @override
  Future<void> setShowBitPerfectWarning(bool value) => _setDisplaySettings(
    _displaySettings.copyWith(showBitPerfectWarning: value),
  );

  @override
  Future<void> setDarkMode(bool value) async {
    final error = settingMutationError;
    if (error != null) throw error;
    return super.setDarkMode(value);
  }

  @override
  Future<void> setShuffleDefault(bool value) async {
    final error = settingMutationError;
    if (error != null) throw error;
    return super.setShuffleDefault(value);
  }

  @override
  Future<void> setAccentIndex(int value) async {
    final error = settingMutationError;
    if (error != null) throw error;
    return super.setAccentIndex(value);
  }

  @override
  Future<String?> exportBackup() async {
    exportBackupCalls++;
    final error = exportBackupError;
    if (error != null) throw error;
    return exportBackupResult;
  }

  @override
  Future<bool> restoreBackup() async {
    restoreBackupCalls++;
    final error = restoreBackupError;
    if (error != null) throw error;
    return restoreBackupResult;
  }

  @override
  Future<void> createPlaylist(String name) async {
    final error = createPlaylistError;
    if (error != null) throw error;
    final playlists = _playlistsOverride;
    if (playlists == null) return super.createPlaylist(name);
    final cleanName = name.trim();
    if (cleanName.isEmpty) return;
    _playlistsOverride = [
      ...playlists,
      PlaylistModel(
        id: 'created-${playlists.length}',
        name: cleanName,
        songIds: const [],
        createdAt: DateTime(2026),
      ),
    ];
    notifyListeners();
  }

  @override
  Future<void> addSongToPlaylist(String playlistId, BrutalSong song) async {
    final error = playlistSongMutationError;
    if (error != null) throw error;
    final playlists = _playlistsOverride;
    if (playlists == null) {
      return super.addSongToPlaylist(playlistId, song);
    }
    _playlistsOverride = [
      for (final playlist in playlists)
        if (playlist.id == playlistId && !playlist.songIds.contains(song.id))
          playlist.copyWith(songIds: [...playlist.songIds, song.id])
        else
          playlist,
    ];
    notifyListeners();
  }

  @override
  Future<void> removeMusicFolder(String path) async {
    final error = musicFolderMutationError;
    if (error != null) throw error;
    final folders = _musicFoldersOverride;
    if (folders == null) return super.removeMusicFolder(path);
    _musicFoldersOverride = folders.where((folder) => folder != path).toList();
    notifyListeners();
  }

  @override
  Future<void> clearMusicFolders() async {
    final error = musicFolderMutationError;
    if (error != null) throw error;
    if (_musicFoldersOverride == null) return super.clearMusicFolders();
    _musicFoldersOverride = [];
    notifyListeners();
  }

  @override
  Future<void> seek(Duration position) {
    seekCalls.add(position);
    return Future<void>.value();
  }

  @override
  Future<void> completeOnboarding() {
    completeOnboardingCalls++;
    final error = completeOnboardingError;
    if (error != null) return Future<void>.error(error);
    return onboardingGate?.future ?? Future<void>.value();
  }
}

class _TestMusicDeck implements MusicDeck {
  _TestMusicDeck({this.initialPosition = Duration.zero});

  final Duration initialPosition;
  final StreamController<Duration> _position = StreamController.broadcast();
  final StreamController<Duration?> _duration = StreamController.broadcast();
  final StreamController<bool> _playing = StreamController.broadcast();
  final StreamController<ProcessingState> _processing =
      StreamController.broadcast();
  final StreamController<Object> _errors = StreamController.broadcast();

  @override
  Stream<Duration> get positionStream => _position.stream;
  @override
  Stream<Duration?> get durationStream => _duration.stream;
  @override
  Stream<bool> get playingStream => _playing.stream;
  @override
  Stream<ProcessingState> get processingStateStream => _processing.stream;
  @override
  Stream<Object> get errorStream => _errors.stream;
  @override
  Duration get position => initialPosition;
  @override
  Duration? get duration => const Duration(seconds: 100);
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
  Future<void> dispose() async {
    await _position.close();
    await _duration.close();
    await _playing.close();
    await _processing.close();
    await _errors.close();
  }
}
