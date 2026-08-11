import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../models/song_model.dart';
import '../providers/music_provider.dart';
import '../theme/app_theme.dart';
import '../widgets/adaptive_choice_group.dart';
import '../widgets/add_to_playlist_sheet.dart';
import '../widgets/brutal_button.dart';
import '../widgets/song_card.dart';

class HomeScreen extends StatelessWidget {
  const HomeScreen({super.key});

  @override
  Widget build(BuildContext context) {
    final music = context.read<MusicProvider>();
    final (
      palette,
      songs,
      isLoading,
      errorMessage,
      searchQuery,
      category,
      allSongs,
    ) = context.select(
      (MusicProvider m) => (
        m.activePalette,
        m.visibleSongs,
        m.isLoading,
        m.errorMessage,
        m.searchQuery,
        m.category,
        m.songs,
      ),
    );

    return RefreshIndicator(
      color: Colors.black,
      backgroundColor: palette.yellow,
      onRefresh: music.rescanLibrary,
      child: CustomScrollView(
        physics: const AlwaysScrollableScrollPhysics(),
        slivers: [
          SliverPadding(
            padding: const EdgeInsets.fromLTRB(18, 14, 18, 0),
            sliver: SliverToBoxAdapter(
              child: Column(
                children: [
                  Row(
                    children: [
                      Expanded(
                        child: Text(
                          'Brutal Beats',
                          style: Theme.of(
                            context,
                          ).textTheme.headlineLarge?.copyWith(fontSize: 38),
                        ),
                      ),
                      BrutalButton(
                        icon: Icons.refresh_rounded,
                        semanticLabel: 'Rescan library',
                        backgroundColor: palette.cyan,
                        onPressed: music.rescanLibrary,
                      ),
                    ],
                  ),
                  const SizedBox(height: 16),
                  _SourceTabs(palette: palette),
                  const SizedBox(height: 16),
                  _SearchBox(
                    value: searchQuery,
                    onChanged: music.setSearchQuery,
                  ),
                  const SizedBox(height: 16),
                  _CategoryStrip(
                    selected: category,
                    onChanged: music.setCategory,
                  ),
                  const SizedBox(height: 18),
                  _LibraryStats(songs: allSongs),
                  const SizedBox(height: 18),
                ],
              ),
            ),
          ),
          if (isLoading)
            SliverPadding(
              padding: const EdgeInsets.fromLTRB(18, 0, 18, 130),
              sliver: SliverToBoxAdapter(
                child: _BrutalMessage(
                  color: palette.orange,
                  title: 'Scanning the crate',
                  body: 'Looking for local audio files...',
                ),
              ),
            )
          else if (songs.isEmpty)
            SliverPadding(
              padding: const EdgeInsets.fromLTRB(18, 0, 18, 130),
              sliver: SliverToBoxAdapter(
                child: _BrutalMessage(
                  color: palette.pink,
                  title: 'No tracks on this shelf',
                  body:
                      errorMessage ??
                      (searchQuery.isEmpty
                          ? 'Pull down to rescan, add a folder in Settings, or add audio files to your device.'
                          : 'Try a different title, artist, or album.'),
                ),
              ),
            )
          else
            SliverPadding(
              padding: const EdgeInsets.fromLTRB(18, 0, 18, 130),
              sliver: SliverList.builder(
                itemCount: songs.length,
                itemBuilder: (context, index) {
                  final song = songs[index];
                  return SongCard(
                    key: ValueKey(song.id),
                    song: song,
                    queue: songs,
                    index: index,
                    onAddToPlaylist: () =>
                        showAddToPlaylistSheet(context, song),
                  );
                },
              ),
            ),
        ],
      ),
    );
  }
}

class _SourceTabs extends StatelessWidget {
  const _SourceTabs({required this.palette});

  final BrutalPalette palette;

  @override
  Widget build(BuildContext context) {
    final selectedTab = context.select((MusicProvider m) => m.selectedTab);
    final music = context.read<MusicProvider>();
    final theme = Theme.of(context);

    return Container(
      padding: const EdgeInsets.all(6),
      decoration: BoxDecoration(
        color: theme.colorScheme.surface,
        border: Border.all(color: Colors.black, width: 3),
        borderRadius: BorderRadius.circular(18),
        boxShadow: AppTheme.hardShadow,
      ),
      child: Row(
        children: [
          Expanded(
            child: _SourceTabButton(
              label: 'Library',
              icon: Icons.library_music_rounded,
              color: palette.yellow,
              active: selectedTab == 0,
              onTap: () => music.setSelectedTab(0),
            ),
          ),
          const SizedBox(width: 8),
          Expanded(
            child: _SourceTabButton(
              label: 'JioSaavn',
              icon: Icons.public_rounded,
              color: palette.purple,
              active: music.selectedTab == 1,
              onTap: () => music.setSelectedTab(1),
            ),
          ),
        ],
      ),
    );
  }
}

class _SourceTabButton extends StatelessWidget {
  const _SourceTabButton({
    required this.label,
    required this.icon,
    required this.color,
    required this.active,
    required this.onTap,
  });

  final String label;
  final IconData icon;
  final Color color;
  final bool active;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return Material(
      color: active ? color : Theme.of(context).colorScheme.surface,
      borderRadius: BorderRadius.circular(13),
      child: InkWell(
        borderRadius: BorderRadius.circular(13),
        onTap: onTap,
        child: Container(
          height: 44,
          alignment: Alignment.center,
          decoration: BoxDecoration(
            border: Border.all(color: Colors.black, width: 2),
            borderRadius: BorderRadius.circular(13),
          ),
          child: Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Icon(icon, color: Colors.black, size: 20),
              const SizedBox(width: 8),
              Flexible(
                child: Text(
                  label,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    color: Colors.black,
                    fontWeight: FontWeight.w900,
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _SearchBox extends StatefulWidget {
  const _SearchBox({required this.value, required this.onChanged});

  final String value;
  final ValueChanged<String> onChanged;

  @override
  State<_SearchBox> createState() => _SearchBoxState();
}

class _SearchBoxState extends State<_SearchBox> {
  late final TextEditingController _controller;

  @override
  void initState() {
    super.initState();
    _controller = TextEditingController(text: widget.value);
  }

  @override
  void didUpdateWidget(covariant _SearchBox oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.value != _controller.text) {
      _controller.value = TextEditingValue(
        text: widget.value,
        selection: TextSelection.collapsed(offset: widget.value.length),
      );
    }
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Container(
      decoration: BoxDecoration(
        color: Theme.of(context).colorScheme.surface,
        border: Border.all(color: Colors.black, width: 3),
        borderRadius: BorderRadius.circular(20),
        boxShadow: AppTheme.hardShadow,
      ),
      child: TextField(
        controller: _controller,
        onChanged: widget.onChanged,
        style: TextStyle(
          color: Theme.of(context).colorScheme.onSurface,
          fontSize: 18,
          fontWeight: FontWeight.w900,
        ),
        decoration: InputDecoration(
          prefixIcon: Icon(
            Icons.search_rounded,
            color: Theme.of(context).colorScheme.onSurface,
          ),
          hintText: 'Search songs',
          border: InputBorder.none,
          contentPadding: EdgeInsets.symmetric(horizontal: 16, vertical: 16),
        ),
      ),
    );
  }
}

class _CategoryStrip extends StatelessWidget {
  const _CategoryStrip({required this.selected, required this.onChanged});

  final LibraryCategory selected;
  final ValueChanged<LibraryCategory> onChanged;

  @override
  Widget build(BuildContext context) {
    final palette = context.watch<MusicProvider>().activePalette;
    final choices = [
      AdaptiveChoice(
        value: LibraryCategory.all,
        label: 'All',
        color: palette.yellow,
      ),
      AdaptiveChoice(
        value: LibraryCategory.favorites,
        label: 'Favorites',
        color: palette.pink,
      ),
      AdaptiveChoice(
        value: LibraryCategory.recentlyPlayed,
        label: 'Recent',
        color: palette.cyan,
      ),
      AdaptiveChoice(
        value: LibraryCategory.albums,
        label: 'Albums',
        color: palette.green,
      ),
    ];

    return AdaptiveChoiceGroup<LibraryCategory>(
      choices: choices,
      selected: selected,
      onChanged: onChanged,
    );
  }
}

class _LibraryStats extends StatelessWidget {
  const _LibraryStats({required this.songs});

  final List<BrutalSong> songs;

  @override
  Widget build(BuildContext context) {
    final music = context.watch<MusicProvider>();
    final palette = music.activePalette;
    return Row(
      children: [
        Expanded(
          child: _StatCard(
            color: palette.purple,
            value: songs.length.toString(),
            label: 'tracks',
          ),
        ),
        const SizedBox(width: 12),
        Expanded(
          child: _StatCard(
            color: palette.orange,
            value: music.albumCount.toString(),
            label: 'albums',
          ),
        ),
      ],
    );
  }
}

class _StatCard extends StatelessWidget {
  const _StatCard({
    required this.color,
    required this.value,
    required this.label,
  });

  final Color color;
  final String value;
  final String label;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: color,
        border: Border.all(color: Colors.black, width: 3),
        borderRadius: BorderRadius.circular(20),
        boxShadow: AppTheme.hardShadow,
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            value,
            style: const TextStyle(
              color: Colors.black,
              fontSize: 26,
              fontWeight: FontWeight.w900,
            ),
          ),
          Text(
            label,
            style: const TextStyle(
              color: Colors.black,
              fontWeight: FontWeight.w900,
            ),
          ),
        ],
      ),
    );
  }
}

class _BrutalMessage extends StatelessWidget {
  const _BrutalMessage({
    required this.color,
    required this.title,
    required this.body,
  });

  final Color color;
  final String title;
  final String body;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(22),
      decoration: BoxDecoration(
        color: color,
        border: Border.all(color: Colors.black, width: 4),
        borderRadius: BorderRadius.circular(26),
        boxShadow: AppTheme.hardShadow,
      ),
      child: Column(
        children: [
          const Icon(Icons.album_rounded, size: 58, color: Colors.black),
          const SizedBox(height: 10),
          Text(
            title,
            textAlign: TextAlign.center,
            style: const TextStyle(
              color: Colors.black,
              fontSize: 24,
              fontWeight: FontWeight.w900,
            ),
          ),
          const SizedBox(height: 8),
          Text(
            body,
            textAlign: TextAlign.center,
            style: const TextStyle(
              color: Colors.black,
              fontWeight: FontWeight.w800,
            ),
          ),
        ],
      ),
    );
  }
}
