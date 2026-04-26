import 'package:flutter/material.dart';
import 'package:flutter_native_splash/flutter_native_splash.dart';
import 'package:just_audio_background/just_audio_background.dart';
import 'package:provider/provider.dart';

import 'providers/music_provider.dart';
import 'screens/app_shell.dart';
import 'screens/splash_screen.dart';
import 'theme/app_theme.dart';

Future<void> main() async {
  final widgetsBinding = WidgetsFlutterBinding.ensureInitialized();
  FlutterNativeSplash.preserve(widgetsBinding: widgetsBinding);
  try {
    await JustAudioBackground.init(
      androidNotificationChannelId: 'com.brutalbeats.playback',
      androidNotificationChannelName: 'Brutal Beats Playback',
      androidNotificationIcon: 'drawable/notification_icon',
      androidNotificationOngoing: true,
    );
  } catch (_) {
    // The player still works in foreground mode if background setup is blocked
    // by a device-specific Android service issue.
  }

  runApp(
    ChangeNotifierProvider(
      create: (_) => MusicProvider(),
      child: const BrutalBeatsApp(),
    ),
  );
}

class BrutalBeatsApp extends StatelessWidget {
  const BrutalBeatsApp({super.key});

  @override
  Widget build(BuildContext context) {
    return Consumer<MusicProvider>(
      builder: (context, music, _) {
        return MaterialApp(
          title: 'Brutal Beats',
          debugShowCheckedModeBanner: false,
          theme: AppTheme.build(
            isDark: music.isDarkMode,
            palette: music.activePalette,
          ),
          home: SplashScreen.hasShownSplash
              ? const BrutalBeatsShell()
              : const SplashScreen(),
        );
      },
    );
  }
}
