import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../providers/music_provider.dart';
import '../theme/app_theme.dart';
import '../widgets/brutal_button.dart';
import 'onboarding_screen.dart';

class SettingsScreen extends StatelessWidget {
  const SettingsScreen({super.key});

  @override
  Widget build(BuildContext context) {
    final music = context.watch<MusicProvider>();
    final palette = music.activePalette;

    return ListView(
      padding: const EdgeInsets.fromLTRB(18, 14, 18, 130),
      children: [
        Text('Settings', style: Theme.of(context).textTheme.headlineLarge),
        const SizedBox(height: 16),
        _SettingTile(
          color: palette.yellow,
          icon: Icons.dark_mode_rounded,
          title: 'Dark mode',
          trailing: Switch(
            value: music.isDarkMode,
            activeThumbColor: Colors.black,
            activeTrackColor: palette.purple,
            onChanged: music.setDarkMode,
          ),
        ),
        _SettingTile(
          color: palette.cyan,
          icon: Icons.shuffle_rounded,
          title: 'Shuffle by default',
          trailing: Switch(
            value: music.shuffleDefault,
            activeThumbColor: Colors.black,
            activeTrackColor: palette.green,
            onChanged: music.setShuffleDefault,
          ),
        ),
        _FolderPickerPanel(palette: palette),
        _PalettePicker(palette: palette),
        _SettingTile(
          color: palette.pink,
          icon: Icons.history_rounded,
          title: 'Clear recently played',
          trailing: BrutalButton(
            icon: Icons.delete_sweep_rounded,
            backgroundColor: palette.orange,
            compact: true,
            onPressed: music.clearRecentlyPlayed,
          ),
        ),
        _SettingTile(
          color: palette.green,
          icon: Icons.info_rounded,
          title: 'App guide',
          subtitle:
              'Re-open the first-time walkthrough. Covers library scanning, '
              'all player gestures (tap, double-tap, swipe, long-press), '
              'and playlist & favourites management.',
          trailing: BrutalButton(
            icon: Icons.school_rounded,
            backgroundColor: palette.yellow,
            compact: true,
            onPressed: () => Navigator.of(context).push(
              MaterialPageRoute<void>(
                builder: (_) => const OnboardingScreen(markSeenOnFinish: false),
              ),
            ),
          ),
        ),
        _SettingTile(
          color: palette.green,
          icon: Icons.info_rounded,
          title: 'About Brutal Beats',
          subtitle:
              'A local Android music player with loud shapes, hard shadows, and no soft corners pretending to be mist.',
          trailing: const SizedBox.shrink(),
        ),
      ],
    );
  }
}

class _FolderPickerPanel extends StatelessWidget {
  const _FolderPickerPanel({required this.palette});

  final BrutalPalette palette;

  @override
  Widget build(BuildContext context) {
    final music = context.watch<MusicProvider>();
    final folders = music.musicFolders;

    return Container(
      margin: const EdgeInsets.only(bottom: 16),
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: palette.purple,
        border: Border.all(color: Colors.black, width: 4),
        borderRadius: BorderRadius.circular(24),
        boxShadow: AppTheme.hardShadow,
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Container(
                width: 48,
                height: 48,
                decoration: BoxDecoration(
                  color: Colors.white,
                  border: Border.all(color: Colors.black, width: 3),
                  borderRadius: BorderRadius.circular(14),
                ),
                child: const Icon(Icons.folder_rounded, color: Colors.black),
              ),
              const SizedBox(width: 12),
              const Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'Music folders',
                      style: TextStyle(
                        color: Colors.black,
                        fontSize: 18,
                        fontWeight: FontWeight.w900,
                      ),
                    ),
                    SizedBox(height: 4),
                    Text(
                      'Add folders to scan only those directories.',
                      style: TextStyle(
                        color: Colors.black,
                        fontWeight: FontWeight.w800,
                        height: 1.25,
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 10),
              BrutalButton(
                icon: Icons.create_new_folder_rounded,
                backgroundColor: palette.yellow,
                compact: true,
                onPressed: music.pickAndAddMusicFolder,
              ),
            ],
          ),
          const SizedBox(height: 14),
          if (folders.isEmpty)
            Container(
              width: double.infinity,
              padding: const EdgeInsets.all(12),
              decoration: BoxDecoration(
                color: Colors.white,
                border: Border.all(color: Colors.black, width: 3),
                borderRadius: BorderRadius.circular(16),
              ),
              child: const Text(
                'No folder selected. Brutal Beats scans all available audio.',
                style: TextStyle(
                  color: Colors.black,
                  fontWeight: FontWeight.w900,
                ),
              ),
            )
          else ...[
            for (final folder in folders)
              Container(
                margin: const EdgeInsets.only(bottom: 10),
                padding: const EdgeInsets.all(10),
                decoration: BoxDecoration(
                  color: Colors.white,
                  border: Border.all(color: Colors.black, width: 3),
                  borderRadius: BorderRadius.circular(16),
                ),
                child: Row(
                  children: [
                    const Icon(Icons.folder_open_rounded, color: Colors.black),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        folder,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                          color: Colors.black,
                          fontSize: 12,
                          fontWeight: FontWeight.w900,
                        ),
                      ),
                    ),
                    const SizedBox(width: 8),
                    BrutalButton(
                      icon: Icons.close_rounded,
                      backgroundColor: palette.pink,
                      compact: true,
                      onPressed: () => music.removeMusicFolder(folder),
                    ),
                  ],
                ),
              ),
            BrutalButton(
              icon: Icons.public_rounded,
              label: 'Scan all',
              backgroundColor: palette.green,
              compact: true,
              onPressed: music.clearMusicFolders,
            ),
          ],
        ],
      ),
    );
  }
}

class _PalettePicker extends StatelessWidget {
  const _PalettePicker({required this.palette});

  final BrutalPalette palette;

  @override
  Widget build(BuildContext context) {
    final music = context.watch<MusicProvider>();
    return Container(
      margin: const EdgeInsets.only(bottom: 16),
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: palette.orange,
        border: Border.all(color: Colors.black, width: 4),
        borderRadius: BorderRadius.circular(24),
        boxShadow: AppTheme.hardShadow,
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Row(
            children: [
              Icon(Icons.palette_rounded, color: Colors.black),
              SizedBox(width: 10),
              Text(
                'Accent palette',
                style: TextStyle(
                  color: Colors.black,
                  fontSize: 18,
                  fontWeight: FontWeight.w900,
                ),
              ),
            ],
          ),
          const SizedBox(height: 14),
          Wrap(
            spacing: 10,
            runSpacing: 10,
            children: [
              for (var index = 0; index < AppTheme.palettes.length; index++)
                GestureDetector(
                  onTap: () => music.setAccentIndex(index),
                  child: Container(
                    width: 104,
                    padding: const EdgeInsets.all(8),
                    decoration: BoxDecoration(
                      color: AppTheme.palettes[index].surface,
                      border: Border.all(
                        color: Colors.black,
                        width: music.accentIndex == index ? 5 : 3,
                      ),
                      borderRadius: BorderRadius.circular(18),
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          children: [
                            _Swatch(color: AppTheme.palettes[index].pink),
                            _Swatch(color: AppTheme.palettes[index].cyan),
                            _Swatch(color: AppTheme.palettes[index].green),
                          ],
                        ),
                        const SizedBox(height: 8),
                        Text(
                          AppTheme.palettes[index].name,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(
                            color: Colors.black,
                            fontSize: 12,
                            fontWeight: FontWeight.w900,
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
            ],
          ),
        ],
      ),
    );
  }
}

class _Swatch extends StatelessWidget {
  const _Swatch({required this.color});

  final Color color;

  @override
  Widget build(BuildContext context) {
    return Container(
      width: 22,
      height: 22,
      margin: const EdgeInsets.only(right: 4),
      decoration: BoxDecoration(
        color: color,
        border: Border.all(color: Colors.black, width: 2),
        borderRadius: BorderRadius.circular(6),
      ),
    );
  }
}

class _SettingTile extends StatelessWidget {
  const _SettingTile({
    required this.color,
    required this.icon,
    required this.title,
    required this.trailing,
    this.subtitle,
  });

  final Color color;
  final IconData icon;
  final String title;
  final String? subtitle;
  final Widget trailing;

  @override
  Widget build(BuildContext context) {
    return Container(
      margin: const EdgeInsets.only(bottom: 16),
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: color,
        border: Border.all(color: Colors.black, width: 4),
        borderRadius: BorderRadius.circular(24),
        boxShadow: AppTheme.hardShadow,
      ),
      child: Row(
        children: [
          Container(
            width: 48,
            height: 48,
            decoration: BoxDecoration(
              color: Colors.white,
              border: Border.all(color: Colors.black, width: 3),
              borderRadius: BorderRadius.circular(14),
            ),
            child: Icon(icon, color: Colors.black),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  title,
                  style: const TextStyle(
                    color: Colors.black,
                    fontSize: 18,
                    fontWeight: FontWeight.w900,
                  ),
                ),
                if (subtitle != null) ...[
                  const SizedBox(height: 4),
                  Text(
                    subtitle!,
                    style: const TextStyle(
                      color: Colors.black,
                      fontWeight: FontWeight.w800,
                      height: 1.25,
                    ),
                  ),
                ],
              ],
            ),
          ),
          const SizedBox(width: 10),
          trailing,
        ],
      ),
    );
  }
}
