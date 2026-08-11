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
    // Decode at display resolution — a 72px tile shouldn't hold a full-res
    // bitmap in memory.
    final cachePx = (size * MediaQuery.devicePixelRatioOf(context)).round();
    return Container(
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
              cacheWidth: cachePx,
              cacheHeight: cachePx,
              fit: BoxFit.cover,
              filterQuality: FilterQuality.medium,
              gaplessPlayback: true,
              errorBuilder: (_, _, _) =>
                  _FallbackArtwork(color: fallbackColor, iconSize: size * 0.48),
            )
          : song.artworkId <= 0
          ? _FallbackArtwork(color: fallbackColor, iconSize: size * 0.48)
          : query.QueryArtworkWidget(
              id: song.artworkId,
              type: query.ArtworkType.AUDIO,
              size: cachePx.clamp(96, 512),
              quality: 80,
              format: query.ArtworkFormat.JPEG,
              artworkQuality: FilterQuality.medium,
              artworkWidth: size,
              artworkHeight: size,
              artworkFit: BoxFit.cover,
              nullArtworkWidget: _FallbackArtwork(
                color: fallbackColor,
                iconSize: size * 0.48,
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
    final foreground =
        ThemeData.estimateBrightnessForColor(color) == Brightness.dark
        ? Colors.white
        : Colors.black;
    return DecoratedBox(
      decoration: BoxDecoration(color: color),
      child: Center(
        child: Icon(
          Icons.graphic_eq_rounded,
          color: foreground,
          size: iconSize,
        ),
      ),
    );
  }
}
