import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../models/playlist_model.dart';
import '../models/song_model.dart';
import '../providers/music_provider.dart';
import '../theme/app_theme.dart';
import '../widgets/add_to_playlist_sheet.dart';
import '../widgets/adaptive_choice_group.dart';
import '../widgets/brutal_button.dart';
import '../widgets/operation_feedback.dart';
import '../widgets/song_card.dart';

class SearchScreen extends StatefulWidget {
  const SearchScreen({super.key});

  @override
  State<SearchScreen> createState() => _SearchScreenState();
}

class _SearchScreenState extends State<SearchScreen> {
  late final TextEditingController _controller;

  @override
  void initState() {
    super.initState();
    _controller = TextEditingController(
      text: context.read<MusicProvider>().searchQuery,
    );
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final music = context.watch<MusicProvider>();
    final palette = music.activePalette;
    final showPlaylistResults = music.searchFilter == SearchFilter.playlist;
    final songResults = music.searchSongResults;
    final playlistResults = music.playlistSearchResults;
    final hasQuery = music.searchQuery.trim().isNotEmpty;
    final hasResults = showPlaylistResults
        ? playlistResults.isNotEmpty
        : songResults.isNotEmpty;
    if (_controller.text != music.searchQuery) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted) return;
        final nextQuery = context.read<MusicProvider>().searchQuery;
        if (_controller.text == nextQuery) return;
        _controller.value = TextEditingValue(
          text: nextQuery,
          selection: TextSelection.collapsed(offset: nextQuery.length),
        );
      });
    }

    return CustomScrollView(
      slivers: [
        SliverPadding(
          padding: const EdgeInsets.fromLTRB(18, 14, 18, 0),
          sliver: SliverToBoxAdapter(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  'Search',
                  style: Theme.of(context).textTheme.headlineLarge,
                ),
                const SizedBox(height: 16),
                Container(
                  decoration: BoxDecoration(
                    color: palette.cyan,
                    border: Border.all(color: Colors.black, width: 4),
                    borderRadius: BorderRadius.circular(24),
                    boxShadow: AppTheme.hardShadow,
                  ),
                  child: TextField(
                    controller: _controller,
                    autofocus: false,
                    onChanged: music.setSearchQuery,
                    style: const TextStyle(
                      color: Colors.black,
                      fontSize: 20,
                      fontWeight: FontWeight.w900,
                    ),
                    decoration: InputDecoration(
                      prefixIcon: const Icon(
                        Icons.search_rounded,
                        color: Colors.black,
                      ),
                      hintText: _hintForFilter(music.searchFilter),
                      hintStyle: const TextStyle(color: Colors.black54),
                      border: InputBorder.none,
                      contentPadding: const EdgeInsets.symmetric(
                        horizontal: 16,
                        vertical: 18,
                      ),
                    ),
                  ),
                ),
                const SizedBox(height: 14),
                _SearchFilterStrip(
                  selected: music.searchFilter,
                  onChanged: music.setSearchFilter,
                ),
                const SizedBox(height: 20),
              ],
            ),
          ),
        ),
        if (!hasQuery)
          SliverPadding(
            padding: const EdgeInsets.fromLTRB(18, 0, 18, 130),
            sliver: SliverToBoxAdapter(
              child: _SearchHint(
                color: palette.yellow,
                title: 'Pick a search lane',
                body: _emptyBodyForFilter(music.searchFilter),
              ),
            ),
          )
        else if (!hasResults)
          SliverPadding(
            padding: const EdgeInsets.fromLTRB(18, 0, 18, 130),
            sliver: SliverToBoxAdapter(
              child: _SearchHint(
                color: palette.pink,
                title: 'No loud matches',
                body: showPlaylistResults
                    ? 'Try a different playlist name.'
                    : 'Try a different ${_labelForFilter(music.searchFilter).toLowerCase()}.',
              ),
            ),
          )
        else if (showPlaylistResults)
          SliverPadding(
            padding: const EdgeInsets.fromLTRB(18, 0, 18, 130),
            sliver: SliverList.builder(
              itemCount: playlistResults.length,
              itemBuilder: (context, index) {
                final playlist = playlistResults[index];
                return _PlaylistSearchCard(playlist: playlist);
              },
            ),
          )
        else
          SliverPadding(
            padding: const EdgeInsets.fromLTRB(18, 0, 18, 130),
            sliver: SliverList.builder(
              itemCount: songResults.length,
              itemBuilder: (context, index) {
                final song = songResults[index];
                return SongCard(
                  key: ValueKey(song.id),
                  song: song,
                  queue: songResults,
                  index: index,
                  onAddToPlaylist: () => showAddToPlaylistSheet(context, song),
                );
              },
            ),
          ),
      ],
    );
  }

  static String _hintForFilter(SearchFilter filter) {
    return switch (filter) {
      SearchFilter.song => 'Search song title',
      SearchFilter.artist => 'Search artist name',
      SearchFilter.album => 'Search album name',
      SearchFilter.playlist => 'Search playlist name',
    };
  }

  static String _labelForFilter(SearchFilter filter) {
    return switch (filter) {
      SearchFilter.song => 'Song',
      SearchFilter.artist => 'Artist',
      SearchFilter.album => 'Album',
      SearchFilter.playlist => 'Playlist',
    };
  }

  static String _emptyBodyForFilter(SearchFilter filter) {
    return switch (filter) {
      SearchFilter.song => 'Find tracks by song title.',
      SearchFilter.artist => 'Filter your library by artist name.',
      SearchFilter.album => 'Filter your library by album name.',
      SearchFilter.playlist => 'Find one of your saved playlists fast.',
    };
  }
}

class _SearchFilterStrip extends StatelessWidget {
  const _SearchFilterStrip({required this.selected, required this.onChanged});

  final SearchFilter selected;
  final ValueChanged<SearchFilter> onChanged;

  @override
  Widget build(BuildContext context) {
    final palette = context.watch<MusicProvider>().activePalette;
    final choices = [
      AdaptiveChoice(
        value: SearchFilter.song,
        label: 'Song',
        color: palette.yellow,
      ),
      AdaptiveChoice(
        value: SearchFilter.artist,
        label: 'Artist',
        color: palette.green,
      ),
      AdaptiveChoice(
        value: SearchFilter.album,
        label: 'Album',
        color: palette.orange,
      ),
      AdaptiveChoice(
        value: SearchFilter.playlist,
        label: 'Playlist',
        color: palette.purple,
      ),
    ];

    return AdaptiveChoiceGroup<SearchFilter>(
      choices: choices,
      selected: selected,
      onChanged: onChanged,
    );
  }
}

class _PlaylistSearchCard extends StatelessWidget {
  const _PlaylistSearchCard({required this.playlist});

  final PlaylistModel playlist;

  @override
  Widget build(BuildContext context) {
    final music = context.watch<MusicProvider>();
    final palette = music.activePalette;
    final songs = music.songsForPlaylist(playlist);
    final preview = songs.take(2).map((song) => song.title).join(' • ');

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
          Text(
            playlist.name,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: const TextStyle(
              color: Colors.black,
              fontSize: 22,
              fontWeight: FontWeight.w900,
            ),
          ),
          const SizedBox(height: 6),
          Text(
            '${songs.length} songs',
            style: const TextStyle(
              color: Colors.black,
              fontWeight: FontWeight.w900,
            ),
          ),
          if (preview.isNotEmpty) ...[
            const SizedBox(height: 10),
            Text(
              preview,
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(
                color: Colors.black,
                fontWeight: FontWeight.w800,
              ),
            ),
          ],
          const SizedBox(height: 14),
          Row(
            children: [
              Expanded(
                child: BrutalButton(
                  icon: Icons.play_arrow_rounded,
                  label: 'Play',
                  backgroundColor: palette.green,
                  compact: true,
                  onPressed: songs.isEmpty
                      ? null
                      : () => runOperationWithFeedback(
                          context,
                          action: 'Could not play the search results',
                          operation: () => context
                              .read<MusicProvider>()
                              .playSong(songs.first, queue: songs),
                        ),
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: BrutalButton(
                  icon: Icons.queue_music_rounded,
                  label: 'View',
                  backgroundColor: palette.yellow,
                  compact: true,
                  onPressed: songs.isEmpty
                      ? null
                      : () => _showPlaylistSongs(context, playlist, songs),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }

  Future<void> _showPlaylistSongs(
    BuildContext context,
    PlaylistModel playlist,
    List<BrutalSong> songs,
  ) {
    return showModalBottomSheet<void>(
      context: context,
      useSafeArea: true,
      backgroundColor: Colors.transparent,
      builder: (sheetContext) {
        return ChangeNotifierProvider.value(
          value: context.read<MusicProvider>(),
          child: _PlaylistSearchSheet(playlist: playlist, songs: songs),
        );
      },
    );
  }
}

class _PlaylistSearchSheet extends StatelessWidget {
  const _PlaylistSearchSheet({required this.playlist, required this.songs});

  final PlaylistModel playlist;
  final List<BrutalSong> songs;

  @override
  Widget build(BuildContext context) {
    final music = context.watch<MusicProvider>();
    final palette = music.activePalette;

    return Container(
      margin: const EdgeInsets.all(12),
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: palette.yellow,
        border: Border.all(color: Colors.black, width: 4),
        borderRadius: BorderRadius.circular(28),
        boxShadow: AppTheme.hardShadow,
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            playlist.name,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: const TextStyle(
              color: Colors.black,
              fontSize: 24,
              fontWeight: FontWeight.w900,
            ),
          ),
          const SizedBox(height: 12),
          Expanded(
            child: ListView.separated(
              itemCount: songs.length,
              separatorBuilder: (context, index) => const SizedBox(height: 12),
              itemBuilder: (context, index) {
                final song = songs[index];
                return SongCard(
                  key: ValueKey('${playlist.id}-${song.id}'),
                  song: song,
                  queue: songs,
                  index: index,
                  onAddToPlaylist: () => showAddToPlaylistSheet(context, song),
                );
              },
            ),
          ),
        ],
      ),
    );
  }
}

class _SearchHint extends StatelessWidget {
  const _SearchHint({
    required this.color,
    this.title = 'Punch in a search',
    this.body = 'Find tracks by song title, artist, or album.',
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
          const Icon(
            Icons.travel_explore_rounded,
            size: 54,
            color: Colors.black,
          ),
          const SizedBox(height: 12),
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
