import 'package:audio_service/audio_service.dart';
import 'package:flutter/material.dart';
import 'package:flutter_native_splash/flutter_native_splash.dart';
import 'package:provider/provider.dart';

import 'providers/music_provider.dart';
import 'screens/app_shell.dart';
import 'screens/splash_screen.dart';
import 'services/background_music_handler.dart';
import 'services/media_catalog.dart';
import 'services/music_service.dart';
import 'theme/app_theme.dart';

Future<void> main() async {
  final widgetsBinding = WidgetsFlutterBinding.ensureInitialized();
  FlutterNativeSplash.preserve(widgetsBinding: widgetsBinding);
  final musicService = MusicService();
  final mediaCatalog = MutableMediaCatalog();
  final musicProvider = MusicProvider(musicService: musicService);
  final mediaCatalogSynchronizer = _MediaCatalogSynchronizer(
    provider: musicProvider,
    catalog: mediaCatalog,
  );

  // Hydrate saved collections without requesting media permission, then wait
  // for their first catalog index. This keeps Android Auto useful when it is
  // the process entry point and no Flutter screen has run yet.
  await _preparePersistedStateForBackgroundAudio(musicProvider);
  await mediaCatalogSynchronizer.start();

  // Initialize the MediaBrowser service before rendering so Android Auto can
  // connect during a cold start instead of waiting for a Flutter frame.
  await _initializeBackgroundAudio(musicService, mediaCatalog);

  runApp(
    ChangeNotifierProvider.value(
      value: musicProvider,
      child: const BrutalBeatsApp(),
    ),
  );
}

Future<void> _preparePersistedStateForBackgroundAudio(
  MusicProvider provider,
) async {
  try {
    await provider.preparePersistedState();
  } catch (error, stackTrace) {
    // Do not strand the Flutter UI on a corrupt preference. MusicProvider.init
    // will retry and surface its normal recoverable initialization error.
    FlutterError.reportError(
      FlutterErrorDetails(
        exception: error,
        stack: stackTrace,
        library: 'cold-start persisted state preparation',
      ),
    );
  }
}

Future<void> _initializeBackgroundAudio(
  MusicService musicService,
  MutableMediaCatalog catalog,
) async {
  try {
    await AudioService.init<BackgroundMusicHandler>(
      builder: () =>
          BackgroundMusicHandler(musicService: musicService, catalog: catalog),
      config: const AudioServiceConfig(
        androidNotificationChannelId: 'com.brutalbeats.playback',
        androidNotificationChannelName: 'Brutal Beats Playback',
        androidNotificationIcon: 'drawable/notification_icon',
        androidNotificationOngoing: true,
        androidStopForegroundOnPause: true,
        androidBrowsableRootExtras: <String, dynamic>{
          AndroidContentStyle.supportedKey: true,
          AndroidContentStyle.browsableHintKey:
              AndroidContentStyle.categoryGridItemHintValue,
          AndroidContentStyle.playableHintKey:
              AndroidContentStyle.listItemHintValue,
        },
      ),
    );
  } catch (error, stackTrace) {
    FlutterError.reportError(
      FlutterErrorDetails(
        exception: error,
        stack: stackTrace,
        library: 'background audio initialization',
      ),
    );
  }
}

class _MediaCatalogSynchronizer {
  _MediaCatalogSynchronizer({required this.provider, required this.catalog}) {
    _coordinator = MediaCatalogUpdateCoordinator(
      readRevision: () => provider.mediaCatalogRevision,
      captureSnapshot: _captureSnapshot,
      replaceAsync: (snapshot, shouldPublish) => catalog.replaceAsync(
        snapshot: snapshot,
        shouldPublish: shouldPublish,
      ),
      onError: (error, stackTrace) {
        FlutterError.reportError(
          FlutterErrorDetails(
            exception: error,
            stack: stackTrace,
            library: 'media catalog synchronization',
          ),
        );
      },
    );
  }

  final MusicProvider provider;
  final MutableMediaCatalog catalog;
  late final MediaCatalogUpdateCoordinator _coordinator;
  bool _started = false;

  Future<void> start() async {
    if (!_started) {
      _started = true;
      provider.addListener(_coordinator.requestUpdate);
    }
    _coordinator.requestUpdate();
    await _coordinator.idle;
  }

  MediaCatalogSnapshot _captureSnapshot() {
    return MediaCatalogSnapshot.fromImmutableInputs(
      librarySongs: provider.songs,
      referencedSongs: provider.catalogReferencedSongs,
      collectionReferences: <MediaCatalogCollectionReference>[
        MediaCatalogCollectionReference(
          id: 'favorites',
          title: 'Favorites',
          songIds: provider.favoriteIds,
        ),
        MediaCatalogCollectionReference(
          id: 'recently-played',
          title: 'Recently Played',
          songIds: provider.recentlyPlayedIds,
        ),
        for (final playlist in provider.playlists)
          MediaCatalogCollectionReference(
            id: 'playlist:${playlist.id}',
            title: playlist.name,
            songIds: playlist.songIds,
          ),
      ],
      smartPlaylistStatsBySongId: provider.listeningStatsBySongId,
    );
  }
}

class BrutalBeatsApp extends StatelessWidget {
  const BrutalBeatsApp({super.key});

  @override
  Widget build(BuildContext context) {
    // Only rebuild the MaterialApp (and re-derive ThemeData) when the theme
    // inputs actually change — not on every provider notification.
    final (isDark, accentIndex) = context.select<MusicProvider, (bool, int)>(
      (music) => (music.isDarkMode, music.accentIndex),
    );
    final palette =
        AppTheme.palettes[accentIndex.clamp(0, AppTheme.palettes.length - 1)];

    return MaterialApp(
      title: 'Brutal Beats',
      debugShowCheckedModeBanner: false,
      theme: AppTheme.build(isDark: isDark, palette: palette),
      home: SplashScreen.hasShownSplash
          ? const BrutalBeatsShell()
          : const SplashScreen(),
    );
  }
}
