import 'package:flutter/material.dart';

class WaveformProgress extends StatelessWidget {
  const WaveformProgress({
    super.key,
    required this.position,
    required this.duration,
    required this.onSeek,
    required this.activeColor,
  });

  final Duration position;
  final Duration duration;
  final ValueChanged<Duration> onSeek;
  final Color activeColor;

  @override
  Widget build(BuildContext context) {
    final progress = duration.inMilliseconds == 0
        ? 0.0
        : (position.inMilliseconds / duration.inMilliseconds).clamp(0.0, 1.0);

    return SliderTheme(
      data: SliderTheme.of(context).copyWith(
        trackHeight: 6,
        activeTrackColor: activeColor,
        inactiveTrackColor: Colors.black.withValues(alpha: 0.18),
        thumbColor: activeColor,
        overlayShape: SliderComponentShape.noOverlay,
        thumbShape: const RoundSliderThumbShape(enabledThumbRadius: 8),
        trackShape: const RoundedRectSliderTrackShape(),
      ),
      child: Slider(
        value: progress,
        min: 0,
        max: 1,
        onChanged: duration == Duration.zero
            ? null
            : (value) {
                onSeek(
                  Duration(
                    milliseconds: (duration.inMilliseconds * value).round(),
                  ),
                );
              },
      ),
    );
  }
}
