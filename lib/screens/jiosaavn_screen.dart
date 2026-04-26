import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../providers/music_provider.dart';
import '../theme/app_theme.dart';
import '../widgets/add_to_playlist_sheet.dart';
import '../widgets/song_card.dart';

class JioSaavnScreen extends StatefulWidget {
  const JioSaavnScreen({super.key});

  @override
  State<JioSaavnScreen> createState() => _JioSaavnScreenState();
}

class _JioSaavnScreenState extends State<JioSaavnScreen> {
  late final TextEditingController _controller;

  @override
  void initState() {
    super.initState();
    _controller = TextEditingController(
      text: context.read<MusicProvider>().jioSaavnQuery,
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
    final songs = music.jioSaavnSongs;

    return CustomScrollView(
      cacheExtent: 900,
      slivers: [
        SliverPadding(
          padding: const EdgeInsets.fromLTRB(18, 14, 18, 0),
          sliver: SliverToBoxAdapter(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Text(
                      'JS',
                      style: Theme.of(context).textTheme.headlineLarge,
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Container(
                        height: 5,
                        decoration: BoxDecoration(
                          color: Colors.black,
                          borderRadius: BorderRadius.circular(4),
                        ),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 16),
                Container(
                  decoration: BoxDecoration(
                    color: palette.cyan,
                    border: Border.all(color: Colors.black, width: 4),
                    borderRadius: BorderRadius.circular(24),
                    boxShadow: AppTheme.hardShadow,
                  ),
                  child: Row(
                    children: [
                      Expanded(
                        child: TextField(
                          controller: _controller,
                          textInputAction: TextInputAction.search,
                          onSubmitted: music.searchJioSaavn,
                          style: const TextStyle(
                            fontSize: 20,
                            fontWeight: FontWeight.w900,
                          ),
                          decoration: const InputDecoration(
                            prefixIcon: Icon(
                              Icons.public_rounded,
                              color: Colors.black,
                            ),
                            hintText: 'Search internet songs',
                            border: InputBorder.none,
                            contentPadding: EdgeInsets.symmetric(
                              horizontal: 16,
                              vertical: 18,
                            ),
                          ),
                        ),
                      ),
                      IconButton(
                        tooltip: 'Search',
                        icon: music.isJioSaavnLoading
                            ? const SizedBox.square(
                                dimension: 24,
                                child: CircularProgressIndicator(
                                  strokeWidth: 4,
                                  color: Colors.black,
                                ),
                              )
                            : const Icon(
                                Icons.search_rounded,
                                color: Colors.black,
                              ),
                        onPressed: music.isJioSaavnLoading
                            ? null
                            : () => music.searchJioSaavn(_controller.text),
                      ),
                      const SizedBox(width: 8),
                    ],
                  ),
                ),
                const SizedBox(height: 20),
              ],
            ),
          ),
        ),
        if (music.isJioSaavnLoading)
          SliverPadding(
            padding: const EdgeInsets.fromLTRB(18, 0, 18, 130),
            sliver: SliverToBoxAdapter(
              child: _JsMessage(
                color: palette.orange,
                icon: Icons.downloading_rounded,
                title: 'Searching JS',
                body: 'Finding playable JioSaavn results...',
              ),
            ),
          )
        else if (music.jioSaavnError != null)
          SliverPadding(
            padding: const EdgeInsets.fromLTRB(18, 0, 18, 130),
            sliver: SliverToBoxAdapter(
              child: _JsMessage(
                color: palette.pink,
                icon: Icons.cloud_off_rounded,
                title: 'No stream found',
                body: music.jioSaavnError!,
              ),
            ),
          )
        else if (songs.isEmpty)
          SliverPadding(
            padding: const EdgeInsets.fromLTRB(18, 0, 18, 130),
            sliver: SliverToBoxAdapter(
              child: _JsMessage(
                color: palette.yellow,
                icon: Icons.public_rounded,
                title: 'Internet search',
                body: 'Search a song name and tap a result to play it.',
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
                  onAddToPlaylist: () => showAddToPlaylistSheet(context, song),
                );
              },
            ),
          ),
      ],
    );
  }
}

class _JsMessage extends StatelessWidget {
  const _JsMessage({
    required this.color,
    required this.icon,
    required this.title,
    required this.body,
  });

  final Color color;
  final IconData icon;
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
          Icon(icon, size: 54, color: Colors.black),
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
