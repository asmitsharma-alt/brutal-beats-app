import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../providers/music_provider.dart';
import '../theme/app_theme.dart';
import '../widgets/brutal_button.dart';
import '../widgets/operation_feedback.dart';
import 'app_shell.dart';

class OnboardingScreen extends StatefulWidget {
  const OnboardingScreen({super.key, this.markSeenOnFinish = true});

  final bool markSeenOnFinish;

  @override
  State<OnboardingScreen> createState() => _OnboardingScreenState();
}

class _OnboardingScreenState extends State<OnboardingScreen> {
  final PageController _pageController = PageController();
  int _pageIndex = 0;
  bool _finishing = false;

  static const _steps = [
    (
      icon: Icons.library_music_rounded,
      title: 'Build Your Library',
      body:
          'Brutal Beats automatically scans all audio on your device when it first starts. '
          'You will see every MP3, FLAC, WAV, AIFF, and AAC file in Home → All Songs.\n\n'
          'Need more control? Go to Settings → Music folders and tap the folder icon to add a specific directory. '
          'Only that folder (and its sub-folders) will be scanned.\n\n'
          'Tap the refresh icon at the top of Home any time to rescan after adding new files. '
          'Pull-to-refresh also works on the song list.',
    ),
    (
      icon: Icons.touch_app_rounded,
      title: 'Player Gestures',
      body:
          'The Now Playing screen is 100 % gesture-driven — there are no visible buttons.\n\n'
          '▶ TAP the album art to play or pause.\n'
          '⏭ SWIPE LEFT on the art to skip to the next track.\n'
          '⏮ SWIPE RIGHT to go back to the previous track.\n'
          '♡ DOUBLE-TAP to add or remove the song from Favourites. '
          'A heart animation confirms the action.\n'
          '📋 LONG-PRESS the art to add the song to any playlist.\n'
          '↓ SWIPE DOWN anywhere on the screen to close the player.',
    ),
    (
      icon: Icons.lyrics_rounded,
      title: 'Lyrics & Landscape',
      body:
          'Lyrics are built in — no sign-up needed.\n\n'
          '↑ SWIPE UP on the album art to slide the lyrics panel up. '
          'They scroll automatically as the track plays.\n'
          '↓ SWIPE DOWN on the lyrics to return to the artwork.\n\n'
          'Rotate your phone to landscape mode for the dual-pane view: '
          'album art fills the left half, live lyrics fill the right, '
          'with a compact control bar underneath.\n\n'
          'The background colour adapts to each song\'s album art automatically.',
    ),
    (
      icon: Icons.tune_rounded,
      title: 'Playlists, Favourites & Settings',
      body:
          'Swipe through the bottom navigation tabs:\n'
          '🏠 Home — your full library, recently played, and albums.\n'
          '♡ Favourites — all songs you have double-tapped.\n'
          '📋 Playlists — create and manage playlists. '
          'You can also create one directly from the long-press playlist sheet.\n'
          '🔍 Search — find songs, artists, albums, or stream from JioSaavn.\n\n'
          'In Settings you can switch dark mode, change the accent colour palette, '
          'toggle the Hi-Res quality badge, and reopen this guide at any time.',
    ),
  ];

  @override
  void dispose() {
    _pageController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final music = context.watch<MusicProvider>();
    final palette = music.activePalette;
    final theme = Theme.of(context);
    final isLastPage = _pageIndex == _steps.length - 1;

    return Scaffold(
      backgroundColor: theme.scaffoldBackgroundColor,
      body: SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(20, 18, 20, 24),
          child: Column(
            children: [
              Row(
                children: [
                  Expanded(
                    child: Text(
                      'How To Use Brutal Beats',
                      style: theme.textTheme.titleLarge,
                    ),
                  ),
                  const SizedBox(width: 8),
                  TextButton(
                    onPressed: _finishing ? null : _finish,
                    child: Text(
                      'Skip',
                      style: theme.textTheme.labelLarge?.copyWith(
                        fontWeight: FontWeight.w900,
                      ),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 14),
              Expanded(
                child: PageView.builder(
                  controller: _pageController,
                  itemCount: _steps.length,
                  onPageChanged: (value) {
                    setState(() => _pageIndex = value);
                  },
                  itemBuilder: (context, index) {
                    final step = _steps[index];
                    final cardColor = [
                      palette.yellow,
                      palette.cyan,
                      palette.pink,
                      palette.green,
                    ][index % 4];

                    return Container(
                      margin: const EdgeInsets.only(bottom: 18),
                      padding: const EdgeInsets.all(22),
                      decoration: BoxDecoration(
                        color: cardColor,
                        border: Border.all(color: Colors.black, width: 4),
                        borderRadius: BorderRadius.circular(30),
                        boxShadow: AppTheme.hardShadow,
                      ),
                      child: SingleChildScrollView(
                        primary: false,
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Container(
                              width: 74,
                              height: 74,
                              decoration: BoxDecoration(
                                color: Colors.white,
                                border: Border.all(
                                  color: Colors.black,
                                  width: 4,
                                ),
                                borderRadius: BorderRadius.circular(22),
                              ),
                              child: Icon(
                                step.icon,
                                size: 42,
                                color: Colors.black,
                              ),
                            ),
                            const SizedBox(height: 20),
                            Text(
                              step.title,
                              style: const TextStyle(
                                color: Colors.black,
                                fontSize: 30,
                                fontWeight: FontWeight.w900,
                                height: 1.02,
                              ),
                            ),
                            const SizedBox(height: 12),
                            Text(
                              step.body,
                              style: const TextStyle(
                                color: Colors.black,
                                fontSize: 16,
                                fontWeight: FontWeight.w800,
                                height: 1.35,
                              ),
                            ),
                            const SizedBox(height: 24),
                            Container(
                              width: double.infinity,
                              padding: const EdgeInsets.all(14),
                              decoration: BoxDecoration(
                                color: Colors.white,
                                border: Border.all(
                                  color: Colors.black,
                                  width: 3,
                                ),
                                borderRadius: BorderRadius.circular(20),
                              ),
                              child: Text(
                                switch (index) {
                                  0 =>
                                    'Tip: If the library looks empty, tap the ⚙ permission prompt or go to Settings → Music folders and add your music directory.',
                                  1 =>
                                    'Tip: The heart icon in the top-right of the player always shows the current favourite status — watch it change after a double-tap.',
                                  2 =>
                                    'Tip: Landscape lyrics mode works best with the phone rotated. The app detects orientation automatically — no setting needed.',
                                  _ =>
                                    'Tip: You can reopen this guide from Settings → App guide at any time.',
                                },
                                style: const TextStyle(
                                  color: Colors.black,
                                  fontSize: 13,
                                  fontWeight: FontWeight.w900,
                                  height: 1.3,
                                ),
                              ),
                            ),
                          ],
                        ),
                      ),
                    );
                  },
                ),
              ),
              Row(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  for (var index = 0; index < _steps.length; index++)
                    AnimatedContainer(
                      duration: const Duration(milliseconds: 180),
                      width: _pageIndex == index ? 28 : 10,
                      height: 10,
                      margin: const EdgeInsets.symmetric(horizontal: 4),
                      decoration: BoxDecoration(
                        color: _pageIndex == index
                            ? palette.orange
                            : Colors.black.withValues(alpha: 0.22),
                        borderRadius: BorderRadius.circular(999),
                      ),
                    ),
                ],
              ),
              const SizedBox(height: 18),
              Row(
                children: [
                  Expanded(
                    child: BrutalButton(
                      icon: Icons.arrow_back_rounded,
                      label: 'Back',
                      backgroundColor: palette.yellow,
                      onPressed: _pageIndex == 0
                          ? null
                          : () => _pageController.previousPage(
                              duration: const Duration(milliseconds: 240),
                              curve: Curves.easeOutCubic,
                            ),
                    ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: BrutalButton(
                      icon: isLastPage
                          ? Icons.check_rounded
                          : Icons.arrow_forward_rounded,
                      label: isLastPage ? 'Start Listening' : 'Next',
                      backgroundColor: palette.orange,
                      onPressed: isLastPage
                          ? (_finishing ? null : _finish)
                          : () => _pageController.nextPage(
                              duration: const Duration(milliseconds: 240),
                              curve: Curves.easeOutCubic,
                            ),
                    ),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }

  Future<void> _finish() async {
    if (_finishing) return;
    setState(() => _finishing = true);

    if (!widget.markSeenOnFinish) {
      Navigator.of(context).pop();
      return;
    }

    final music = context.read<MusicProvider>();
    try {
      await music.completeOnboarding();
    } catch (error) {
      if (!mounted) return;
      setState(() => _finishing = false);
      showOperationFailure(
        context,
        action: 'Could not save onboarding progress',
        error: error,
      );
      return;
    }
    if (!mounted) return;
    Navigator.of(context).pushReplacement(
      MaterialPageRoute<void>(builder: (_) => const BrutalBeatsShell()),
    );
  }
}
