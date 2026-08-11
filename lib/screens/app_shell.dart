import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';

import '../providers/music_provider.dart';
import '../theme/app_theme.dart';
import '../widgets/brutal_button.dart';
import '../widgets/mini_player.dart';
import 'favorites_screen.dart';
import 'home_screen.dart';
import 'jiosaavn_screen.dart';
import 'playlist_screen.dart';
import 'search_screen.dart';
import 'settings_screen.dart';

class BrutalBeatsShell extends StatefulWidget {
  const BrutalBeatsShell({super.key});

  static const _screens = [
    HomeScreen(),
    JioSaavnScreen(),
    SearchScreen(),
    PlaylistScreen(),
    FavoritesScreen(),
    SettingsScreen(),
  ];

  @override
  State<BrutalBeatsShell> createState() => _BrutalBeatsShellState();
}

class _BrutalBeatsShellState extends State<BrutalBeatsShell> {
  final Set<int> _visitedTabs = <int>{0};

  @override
  Widget build(BuildContext context) {
    final (
      isLoading,
      hasLoadedOnce,
      permissionGranted,
      selectedTab,
      currentSong,
    ) = context.select(
      (MusicProvider m) => (
        m.isLoading,
        m.hasLoadedOnce,
        m.permissionGranted,
        m.selectedTab,
        m.currentSong,
      ),
    );
    _visitedTabs.add(selectedTab);
    final music = context.read<MusicProvider>();
    final theme = Theme.of(context);
    return LayoutBuilder(
      builder: (context, constraints) {
        final useSideRail = constraints.maxWidth >= 700;
        final content = isLoading && !hasLoadedOnce
            ? const _BootLoader()
            : !permissionGranted
            ? const _PermissionGate()
            : IndexedStack(
                index: selectedTab,
                children: [
                  for (
                    var index = 0;
                    index < BrutalBeatsShell._screens.length;
                    index++
                  )
                    TickerMode(
                      enabled: index == selectedTab,
                      child: _visitedTabs.contains(index)
                          ? BrutalBeatsShell._screens[index]
                          : const SizedBox.shrink(),
                    ),
                ],
              );

        if (useSideRail) {
          return Scaffold(
            backgroundColor: theme.scaffoldBackgroundColor,
            body: SafeArea(
              child: Row(
                children: [
                  _BrutalSideRail(
                    selectedIndex: selectedTab,
                    onTap: music.setSelectedTab,
                  ),
                  Expanded(
                    child: Column(
                      children: [
                        if (currentSong != null && permissionGranted)
                          const MiniPlayer(),
                        Expanded(child: content),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          );
        }

        return Scaffold(
          backgroundColor: theme.scaffoldBackgroundColor,
          body: SafeArea(child: content),
          bottomNavigationBar: SafeArea(
            top: false,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                if (currentSong != null && permissionGranted)
                  const MiniPlayer(),
                _BrutalBottomNav(
                  selectedIndex: selectedTab,
                  onTap: music.setSelectedTab,
                ),
              ],
            ),
          ),
        );
      },
    );
  }
}

class _BrutalBottomNav extends StatelessWidget {
  const _BrutalBottomNav({required this.selectedIndex, required this.onTap});

  final int selectedIndex;
  final ValueChanged<int> onTap;

  @override
  Widget build(BuildContext context) {
    final palette = context.select((MusicProvider m) => m.activePalette);
    final items = [
      (Icons.home_rounded, 'Home', palette.yellow),
      (Icons.public_rounded, 'JS', palette.purple),
      (Icons.search_rounded, 'Search', palette.cyan),
      (Icons.queue_music_rounded, 'Lists', palette.green),
      (Icons.favorite_rounded, 'Faves', palette.pink),
      (Icons.tune_rounded, 'Setup', palette.orange),
    ];

    return Container(
      margin: const EdgeInsets.fromLTRB(12, 8, 12, 12),
      padding: const EdgeInsets.all(8),
      decoration: BoxDecoration(
        color: Theme.of(context).colorScheme.surface,
        border: Border.all(color: Colors.black, width: 3),
        borderRadius: BorderRadius.circular(22),
        boxShadow: AppTheme.hardShadow,
      ),
      child: Row(
        children: [
          for (var index = 0; index < items.length; index++)
            Expanded(
              child: Padding(
                padding: EdgeInsets.only(left: index == 0 ? 0 : 6),
                child: Tooltip(
                  message: items[index].$2,
                  child: BrutalButton(
                    icon: items[index].$1,
                    semanticLabel: items[index].$2,
                    compact: true,
                    backgroundColor: selectedIndex == index
                        ? items[index].$3
                        : Theme.of(context).colorScheme.surface,
                    onPressed: () {
                      HapticFeedback.selectionClick();
                      onTap(index);
                    },
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }
}

// Landscape side rail — same items, vertical layout
class _BrutalSideRail extends StatelessWidget {
  const _BrutalSideRail({required this.selectedIndex, required this.onTap});

  final int selectedIndex;
  final ValueChanged<int> onTap;

  @override
  Widget build(BuildContext context) {
    final palette = context.select((MusicProvider m) => m.activePalette);
    final items = [
      (Icons.home_rounded, 'Home', palette.yellow),
      (Icons.public_rounded, 'JS', palette.purple),
      (Icons.search_rounded, 'Search', palette.cyan),
      (Icons.queue_music_rounded, 'Lists', palette.green),
      (Icons.favorite_rounded, 'Faves', palette.pink),
      (Icons.tune_rounded, 'Setup', palette.orange),
    ];

    return Container(
      width: 62,
      margin: const EdgeInsets.fromLTRB(8, 8, 0, 8),
      padding: const EdgeInsets.symmetric(vertical: 8, horizontal: 6),
      decoration: BoxDecoration(
        color: Theme.of(context).colorScheme.surface,
        border: Border.all(color: Colors.black, width: 3),
        borderRadius: BorderRadius.circular(22),
        boxShadow: AppTheme.hardShadow,
      ),
      child: Column(
        mainAxisAlignment: MainAxisAlignment.spaceEvenly,
        children: [
          for (var index = 0; index < items.length; index++)
            Tooltip(
              message: items[index].$2,
              child: BrutalButton(
                icon: items[index].$1,
                semanticLabel: items[index].$2,
                compact: true,
                size: 40,
                backgroundColor: selectedIndex == index
                    ? items[index].$3
                    : Theme.of(context).colorScheme.surface,
                onPressed: () {
                  HapticFeedback.selectionClick();
                  onTap(index);
                },
              ),
            ),
        ],
      ),
    );
  }
}

class _BootLoader extends StatelessWidget {
  const _BootLoader();

  @override
  Widget build(BuildContext context) {
    final palette = context.select((MusicProvider m) => m.activePalette);
    return Center(
      child: Container(
        width: 220,
        padding: const EdgeInsets.all(22),
        decoration: BoxDecoration(
          color: palette.yellow,
          border: Border.all(color: Colors.black, width: 4),
          borderRadius: BorderRadius.circular(24),
          boxShadow: AppTheme.hardShadow,
        ),
        child: const Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            SizedBox.square(
              dimension: 58,
              child: CircularProgressIndicator(
                strokeWidth: 8,
                color: Colors.black,
              ),
            ),
            SizedBox(height: 18),
            Text(
              'Loading your beats',
              textAlign: TextAlign.center,
              style: TextStyle(
                fontSize: 22,
                fontWeight: FontWeight.w900,
                color: Colors.black,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _PermissionGate extends StatelessWidget {
  const _PermissionGate();

  @override
  Widget build(BuildContext context) {
    final palette = context.select((MusicProvider m) => m.activePalette);
    final music = context.read<MusicProvider>();

    return LayoutBuilder(
      builder: (context, constraints) {
        return SingleChildScrollView(
          padding: const EdgeInsets.all(22),
          child: ConstrainedBox(
            constraints: BoxConstraints(
              minHeight: constraints.maxHeight > 44
                  ? constraints.maxHeight - 44
                  : 0,
            ),
            child: Center(
              child: Container(
                padding: const EdgeInsets.all(24),
                decoration: BoxDecoration(
                  color: palette.pink,
                  border: Border.all(color: Colors.black, width: 4),
                  borderRadius: BorderRadius.circular(28),
                  boxShadow: AppTheme.hardShadow,
                ),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Container(
                      width: 98,
                      height: 98,
                      decoration: BoxDecoration(
                        color: palette.yellow,
                        border: Border.all(color: Colors.black, width: 4),
                        borderRadius: BorderRadius.circular(24),
                      ),
                      child: const Icon(
                        Icons.library_music_rounded,
                        size: 56,
                        color: Colors.black,
                      ),
                    ),
                    const SizedBox(height: 18),
                    const Text(
                      'Your music needs a backstage pass',
                      textAlign: TextAlign.center,
                      style: TextStyle(
                        fontSize: 26,
                        fontWeight: FontWeight.w900,
                        color: Colors.black,
                      ),
                    ),
                    const SizedBox(height: 10),
                    const Text(
                      'Grant audio access so Brutal Beats can scan local MP3, WAV, AAC, and M4A files.',
                      textAlign: TextAlign.center,
                      style: TextStyle(
                        height: 1.35,
                        fontSize: 15,
                        fontWeight: FontWeight.w700,
                        color: Colors.black,
                      ),
                    ),
                    const SizedBox(height: 22),
                    BrutalButton(
                      icon: Icons.lock_open_rounded,
                      label: 'Allow audio',
                      backgroundColor: palette.cyan,
                      onPressed: music.rescanLibrary,
                    ),
                    if (music.errorMessage != null) ...[
                      const SizedBox(height: 14),
                      Text(
                        music.errorMessage!,
                        textAlign: TextAlign.center,
                        style: const TextStyle(
                          fontWeight: FontWeight.w800,
                          color: Colors.black,
                        ),
                      ),
                    ],
                  ],
                ),
              ),
            ),
          ),
        );
      },
    );
  }
}
