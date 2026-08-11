import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../providers/music_provider.dart';
import '../theme/app_theme.dart';
import '../widgets/brutal_button.dart';
import '../widgets/operation_feedback.dart';
import 'onboarding_screen.dart';

class SettingsScreen extends StatelessWidget {
  const SettingsScreen({super.key});

  @override
  Widget build(BuildContext context) {
    final view = context.select(
      (MusicProvider music) =>
          (music.isDarkMode, music.shuffleDefault, music.activePalette),
    );
    final music = context.read<MusicProvider>();
    final palette = view.$3;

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
            value: view.$1,
            activeThumbColor: Colors.black,
            activeTrackColor: palette.purple,
            onChanged: (value) => _runPersistedSettingAction(
              context,
              action: 'Could not change dark mode',
              operation: () => music.setDarkMode(value),
            ),
          ),
        ),
        _SettingTile(
          color: palette.cyan,
          icon: Icons.shuffle_rounded,
          title: 'Shuffle by default',
          trailing: Switch(
            value: view.$2,
            activeThumbColor: Colors.black,
            activeTrackColor: palette.green,
            onChanged: (value) => _runPersistedSettingAction(
              context,
              action: 'Could not change shuffle setting',
              operation: () => music.setShuffleDefault(value),
            ),
          ),
        ),
        _SeamlessPlaybackPanel(palette: palette),
        _AudioDisplayPanel(palette: palette),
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
            onPressed: () => _runPersistedSettingAction(
              context,
              action: 'Could not clear recently played',
              operation: music.clearRecentlyPlayed,
            ),
          ),
        ),
        _BackupPanel(palette: palette),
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

class _AudioDisplayPanel extends StatelessWidget {
  const _AudioDisplayPanel({required this.palette});

  final BrutalPalette palette;

  @override
  Widget build(BuildContext context) {
    final settings = context.select(
      (MusicProvider music) => music.audioDisplaySettings,
    );
    final music = context.read<MusicProvider>();

    return Container(
      margin: const EdgeInsets.only(bottom: 16),
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: palette.yellow,
        border: Border.all(color: Colors.black, width: 4),
        borderRadius: BorderRadius.circular(24),
        boxShadow: AppTheme.hardShadow,
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Row(
            children: [
              Icon(Icons.graphic_eq_rounded, color: Colors.black, size: 30),
              SizedBox(width: 10),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'Audio display',
                      style: TextStyle(
                        color: Colors.black,
                        fontSize: 18,
                        fontWeight: FontWeight.w900,
                      ),
                    ),
                    SizedBox(height: 3),
                    Text(
                      'Choose which technical details appear in the player and song lists.',
                      style: TextStyle(
                        color: Colors.black,
                        fontWeight: FontWeight.w800,
                        height: 1.25,
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
          const SizedBox(height: 10),
          _AudioDisplayToggle(
            key: const ValueKey('audio-display-info-panel'),
            title: 'Player audio info',
            value: settings.showAudioInfoPanel,
            onChanged: (value) => _runPersistedSettingAction(
              context,
              action: 'Could not change player audio info',
              operation: () => music.setShowAudioInfoPanel(value),
            ),
          ),
          _AudioDisplayToggle(
            key: const ValueKey('audio-display-hi-res-badge'),
            title: 'Hi-Res badge',
            value: settings.showHiResBadge,
            onChanged: (value) => _runPersistedSettingAction(
              context,
              action: 'Could not change Hi-Res badge',
              operation: () => music.setShowHiResBadge(value),
            ),
          ),
          _AudioDisplayToggle(
            key: const ValueKey('audio-display-file-frequency'),
            title: 'File sample rate',
            value: settings.showFileFrequencyInfo,
            onChanged: (value) => _runPersistedSettingAction(
              context,
              action: 'Could not change file sample rate',
              operation: () => music.setShowFileFrequencyInfo(value),
            ),
          ),
          _AudioDisplayToggle(
            key: const ValueKey('audio-display-output-frequency'),
            title: 'Output sample rate',
            value: settings.showOutputFrequencyInfo,
            onChanged: (value) => _runPersistedSettingAction(
              context,
              action: 'Could not change output sample rate',
              operation: () => music.setShowOutputFrequencyInfo(value),
            ),
          ),
          _AudioDisplayToggle(
            key: const ValueKey('audio-display-song-list-badges'),
            title: 'Song-list format badges',
            value: settings.showSongListBadges,
            onChanged: (value) => _runPersistedSettingAction(
              context,
              action: 'Could not change song-list badges',
              operation: () => music.setShowSongListBadges(value),
            ),
          ),
          _AudioDisplayToggle(
            key: const ValueKey('audio-display-rate-match'),
            title: 'System rate-match status',
            value: settings.showBitPerfectWarning,
            onChanged: (value) => _runPersistedSettingAction(
              context,
              action: 'Could not change rate-match status',
              operation: () => music.setShowBitPerfectWarning(value),
            ),
            isLast: true,
          ),
        ],
      ),
    );
  }
}

class _AudioDisplayToggle extends StatelessWidget {
  const _AudioDisplayToggle({
    super.key,
    required this.title,
    required this.value,
    required this.onChanged,
    this.isLast = false,
  });

  final String title;
  final bool value;
  final ValueChanged<bool> onChanged;
  final bool isLast;

  @override
  Widget build(BuildContext context) {
    return DecoratedBox(
      decoration: BoxDecoration(
        border: isLast
            ? null
            : const Border(bottom: BorderSide(color: Colors.black26, width: 2)),
      ),
      child: Semantics(
        label: title,
        toggled: value,
        child: Row(
          children: [
            Expanded(
              child: Text(
                title,
                style: const TextStyle(
                  color: Colors.black,
                  fontWeight: FontWeight.w900,
                ),
              ),
            ),
            Switch(
              value: value,
              activeThumbColor: Colors.black,
              activeTrackColor: Colors.white,
              onChanged: onChanged,
            ),
          ],
        ),
      ),
    );
  }
}

class _SeamlessPlaybackPanel extends StatefulWidget {
  const _SeamlessPlaybackPanel({required this.palette});

  final BrutalPalette palette;

  @override
  State<_SeamlessPlaybackPanel> createState() => _SeamlessPlaybackPanelState();
}

class _SeamlessPlaybackPanelState extends State<_SeamlessPlaybackPanel> {
  double? _previewSeconds;

  @override
  Widget build(BuildContext context) {
    final playbackMode = context.select(
      (MusicProvider music) =>
          (music.crossfadeDuration, music.isCrossfadeAvailable),
    );
    final duration = playbackMode.$1;
    final enabled = duration > Duration.zero;
    final available = playbackMode.$2;
    final selectedSeconds =
        _previewSeconds ??
        (enabled ? duration.inSeconds.toDouble().clamp(2.0, 8.0) : 4.0);

    return Container(
      margin: const EdgeInsets.only(bottom: 16),
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: widget.palette.green,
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
                child: const Icon(
                  Icons.join_inner_rounded,
                  color: Colors.black,
                ),
              ),
              const SizedBox(width: 12),
              const Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'Seamless playback',
                      style: TextStyle(
                        color: Colors.black,
                        fontSize: 18,
                        fontWeight: FontWeight.w900,
                      ),
                    ),
                    SizedBox(height: 3),
                    Text(
                      'Off uses native gapless playback. On overlaps the next track.',
                      style: TextStyle(
                        color: Colors.black,
                        fontWeight: FontWeight.w800,
                        height: 1.25,
                      ),
                    ),
                  ],
                ),
              ),
              Switch(
                key: const ValueKey('seamless-crossfade-switch'),
                value: enabled,
                activeThumbColor: Colors.black,
                activeTrackColor: widget.palette.purple,
                onChanged: available
                    ? (value) => _setDuration(
                        context,
                        value
                            ? Duration(seconds: selectedSeconds.round())
                            : Duration.zero,
                      )
                    : null,
              ),
            ],
          ),
          const SizedBox(height: 14),
          Text(
            available
                ? enabled
                      ? '${selectedSeconds.round()} second crossfade'
                      : 'Gapless · next track is preloaded'
                : 'Crossfade is unavailable on this audio engine.',
            style: const TextStyle(
              color: Colors.black,
              fontWeight: FontWeight.w900,
            ),
          ),
          Slider(
            key: const ValueKey('seamless-crossfade-slider'),
            value: selectedSeconds,
            min: 2,
            max: 8,
            divisions: 6,
            label: '${selectedSeconds.round()}s',
            activeColor: Colors.black,
            inactiveColor: Colors.black26,
            onChanged: enabled && available
                ? (value) => setState(() => _previewSeconds = value)
                : null,
            onChangeEnd: enabled && available
                ? (value) async {
                    await _setDuration(
                      context,
                      Duration(seconds: value.round()),
                    );
                    if (mounted) setState(() => _previewSeconds = null);
                  }
                : null,
          ),
          const Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Text(
                '2s',
                style: TextStyle(
                  color: Colors.black,
                  fontWeight: FontWeight.w900,
                ),
              ),
              Text(
                '8s',
                style: TextStyle(
                  color: Colors.black,
                  fontWeight: FontWeight.w900,
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }

  Future<void> _setDuration(BuildContext context, Duration value) async {
    try {
      await context.read<MusicProvider>().setCrossfadeDuration(value);
    } catch (error) {
      if (!context.mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Could not change playback mode: $error')),
      );
    }
  }
}

class _BackupPanel extends StatelessWidget {
  const _BackupPanel({required this.palette});

  final BrutalPalette palette;

  @override
  Widget build(BuildContext context) {
    final busy = context.select((MusicProvider music) => music.isBackupBusy);
    return Container(
      margin: const EdgeInsets.only(bottom: 16),
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: palette.cyan,
        border: Border.all(color: Colors.black, width: 4),
        borderRadius: BorderRadius.circular(24),
        boxShadow: AppTheme.hardShadow,
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Icon(Icons.inventory_2_rounded, color: Colors.black, size: 30),
              SizedBox(width: 10),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'Backup & restore',
                      style: TextStyle(
                        color: Colors.black,
                        fontSize: 18,
                        fontWeight: FontWeight.w900,
                      ),
                    ),
                    SizedBox(height: 4),
                    Text(
                      'Versioned JSON for playlists, favorites, history, listening stats, and settings. Audio files are not copied.',
                      style: TextStyle(
                        color: Colors.black,
                        fontWeight: FontWeight.w800,
                        height: 1.25,
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
          const SizedBox(height: 14),
          LayoutBuilder(
            builder: (context, constraints) {
              final stacked = constraints.maxWidth < 390;
              final width = stacked
                  ? constraints.maxWidth
                  : (constraints.maxWidth - 10) / 2;
              return Wrap(
                spacing: 10,
                runSpacing: 10,
                children: [
                  SizedBox(
                    width: width,
                    child: BrutalButton(
                      key: const ValueKey('backup-export-button'),
                      icon: Icons.file_upload_rounded,
                      label: busy ? 'Working…' : 'Back up',
                      backgroundColor: palette.yellow,
                      compact: true,
                      onPressed: busy ? null : () => _export(context),
                    ),
                  ),
                  SizedBox(
                    width: width,
                    child: BrutalButton(
                      key: const ValueKey('backup-restore-button'),
                      icon: Icons.settings_backup_restore_rounded,
                      label: 'Restore',
                      backgroundColor: palette.pink,
                      compact: true,
                      onPressed: busy ? null : () => _restore(context),
                    ),
                  ),
                ],
              );
            },
          ),
        ],
      ),
    );
  }

  Future<void> _export(BuildContext context) async {
    try {
      final result = await context.read<MusicProvider>().exportBackup();
      if (!context.mounted || result == null) return;
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(const SnackBar(content: Text('Backup saved.')));
    } catch (error) {
      _showError(context, 'Backup failed', error);
    }
  }

  Future<void> _restore(BuildContext context) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        backgroundColor: palette.yellow,
        shape: RoundedRectangleBorder(
          side: const BorderSide(color: Colors.black, width: 4),
          borderRadius: BorderRadius.circular(24),
        ),
        title: const Text(
          'Replace saved data?',
          style: TextStyle(color: Colors.black, fontWeight: FontWeight.w900),
        ),
        content: const Text(
          'Restore replaces playlists, favorites, recent history, statistics, '
          'and settings, then rescans safe saved music folders. Your audio '
          'files are never deleted.',
          style: TextStyle(color: Colors.black, fontWeight: FontWeight.w800),
        ),
        actions: [
          BrutalButton(
            key: const ValueKey('backup-restore-cancel'),
            icon: Icons.close_rounded,
            label: 'Cancel',
            backgroundColor: Colors.white,
            compact: true,
            onPressed: () => Navigator.pop(dialogContext, false),
          ),
          BrutalButton(
            key: const ValueKey('backup-restore-confirm'),
            icon: Icons.settings_backup_restore_rounded,
            label: 'Restore',
            backgroundColor: palette.pink,
            compact: true,
            onPressed: () => Navigator.pop(dialogContext, true),
          ),
        ],
      ),
    );
    if (confirmed != true || !context.mounted) return;

    try {
      final restored = await context.read<MusicProvider>().restoreBackup();
      if (!context.mounted || !restored) return;
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(const SnackBar(content: Text('Backup restored.')));
    } catch (error) {
      _showError(context, 'Restore failed', error);
    }
  }

  void _showError(BuildContext context, String title, Object error) {
    if (!context.mounted) return;
    final detail = error.toString().replaceFirst(
      RegExp(r'^\w+Exception: '),
      '',
    );
    ScaffoldMessenger.of(
      context,
    ).showSnackBar(SnackBar(content: Text('$title: $detail')));
  }
}

class _FolderPickerPanel extends StatelessWidget {
  const _FolderPickerPanel({required this.palette});

  final BrutalPalette palette;

  @override
  Widget build(BuildContext context) {
    final folders = context.select((MusicProvider music) => music.musicFolders);
    final music = context.read<MusicProvider>();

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
                key: const ValueKey('add-music-folder-button'),
                icon: Icons.create_new_folder_rounded,
                backgroundColor: palette.yellow,
                compact: true,
                onPressed: () => _pickAndAddFolder(context, music),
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
                      key: ValueKey('remove-music-folder-$folder'),
                      icon: Icons.close_rounded,
                      backgroundColor: palette.pink,
                      compact: true,
                      onPressed: () => _runFolderAction(
                        context,
                        music: music,
                        action: 'Could not remove music folder',
                        operation: () => music.removeMusicFolder(folder),
                      ),
                    ),
                  ],
                ),
              ),
            BrutalButton(
              key: const ValueKey('clear-music-folders-button'),
              icon: Icons.public_rounded,
              label: 'Scan all',
              backgroundColor: palette.green,
              compact: true,
              onPressed: () => _runFolderAction(
                context,
                music: music,
                action: 'Could not clear music folders',
                operation: music.clearMusicFolders,
              ),
            ),
          ],
        ],
      ),
    );
  }

  Future<void> _pickAndAddFolder(
    BuildContext context,
    MusicProvider music,
  ) async {
    final previousError = music.errorMessage;
    try {
      await music.pickAndAddMusicFolder();
    } catch (error) {
      if (!context.mounted) return;
      showOperationFailure(
        context,
        action: 'Could not add music folder',
        error: error,
      );
      return;
    }
    if (!context.mounted) return;

    // The provider converts platform-picker failures into library error state.
    // Surface a newly reported error here because Settings does not otherwise
    // render that state. A cancelled picker leaves the prior state untouched.
    final currentError = music.errorMessage;
    if (currentError != null && currentError != previousError) {
      showOperationMessage(context, currentError);
    }
  }

  Future<void> _runFolderAction(
    BuildContext context, {
    required MusicProvider music,
    required String action,
    required Future<void> Function() operation,
  }) async {
    try {
      await operation();
    } catch (error) {
      if (!context.mounted) return;
      showOperationFailure(context, action: action, error: error);
      return;
    }
    if (!context.mounted) return;

    // Folder persistence can succeed while its follow-up media scan reports a
    // recoverable error through provider state instead of throwing.
    final scanError = music.errorMessage;
    if (scanError != null) showOperationMessage(context, scanError);
  }
}

class _PalettePicker extends StatelessWidget {
  const _PalettePicker({required this.palette});

  final BrutalPalette palette;

  @override
  Widget build(BuildContext context) {
    final accentIndex = context.select(
      (MusicProvider music) => music.accentIndex,
    );
    final music = context.read<MusicProvider>();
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
              Expanded(
                child: Text(
                  'Accent palette',
                  style: TextStyle(
                    color: Colors.black,
                    fontSize: 18,
                    fontWeight: FontWeight.w900,
                  ),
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
                  onTap: () => _runPersistedSettingAction(
                    context,
                    action: 'Could not change accent palette',
                    operation: () => music.setAccentIndex(index),
                  ),
                  child: Container(
                    width: 104,
                    padding: const EdgeInsets.all(8),
                    decoration: BoxDecoration(
                      color: AppTheme.palettes[index].surface,
                      border: Border.all(
                        color: Colors.black,
                        width: accentIndex == index ? 5 : 3,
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

Future<void> _runPersistedSettingAction(
  BuildContext context, {
  required String action,
  required Future<void> Function() operation,
}) async {
  try {
    await operation();
  } catch (error) {
    if (!context.mounted) return;
    showOperationFailure(context, action: action, error: error);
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
