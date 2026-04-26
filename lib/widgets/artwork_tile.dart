import 'package:flutter/material.dart';
import 'package:on_audio_query/on_audio_query.dart' as query;

import '../models/song_model.dart';

class ArtworkTile extends StatelessWidget {
  const ArtworkTile({
    super.key,
    required this.song,
    this.size = 64,
    this.borderWidth = 3,
    this.fallbackColor = const Color(0xFFFFE14D),
  });

  final BrutalSong song;
  final double size;
  final double borderWidth;
  final Color fallbackColor;

  @override
  Widget build(BuildContext context) {
    return RepaintBoundary(
      child: Container(
        width: size,
        height: size,
        clipBehavior: Clip.antiAlias,
        decoration: BoxDecoration(
          color: fallbackColor,
          border: Border.all(color: Colors.black, width: borderWidth),
          borderRadius: BorderRadius.circular(14),
        ),
        child: song.imageUrl.isNotEmpty
            ? Image.network(
                song.imageUrl,
                width: size,
                height: size,
                fit: BoxFit.cover,
                filterQuality: FilterQuality.high,
                errorBuilder: (_, _, _) => _FallbackArtwork(
                  color: fallbackColor,
                  iconSize: size * 0.48,
                ),
              )
            : song.artworkId <= 0
            ? _FallbackArtwork(color: fallbackColor, iconSize: size * 0.48)
            : query.QueryArtworkWidget(
                id: song.artworkId,
                type: query.ArtworkType.AUDIO,
                size: size.round().clamp(200, 700).toInt(),
                quality: 100,
                format: query.ArtworkFormat.PNG,
                artworkQuality: FilterQuality.high,
                artworkWidth: size,
                artworkHeight: size,
                artworkFit: BoxFit.cover,
                artworkBorder: BorderRadius.circular(10),
                nullArtworkWidget: _FallbackArtwork(
                  color: fallbackColor,
                  iconSize: size * 0.48,
                ),
              ),
      ),
    );
  }
}

class _FallbackArtwork extends StatelessWidget {
  const _FallbackArtwork({required this.color, required this.iconSize});

  final Color color;
  final double iconSize;

  @override
  Widget build(BuildContext context) {
    return DecoratedBox(
      decoration: BoxDecoration(color: color),
      child: Center(
        child: Icon(
          Icons.graphic_eq_rounded,
          color: Colors.black,
          size: iconSize,
        ),
      ),
    );
  }
}
