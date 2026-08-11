import 'package:flutter/material.dart';

import '../models/audio_file_info.dart';
import '../models/audio_display_settings.dart';
import '../models/output_device_info.dart';

class AudioBadgeWrap extends StatefulWidget {
  const AudioBadgeWrap({
    super.key,
    required this.songId,
    required this.settings,
    this.audioInfo,
    this.outputInfo,
    this.animateOnTrackChange = false,
  });

  final String songId;
  final AudioDisplaySettings settings;
  final AudioFileInfo? audioInfo;
  final OutputDeviceInfo? outputInfo;
  final bool animateOnTrackChange;

  @override
  State<AudioBadgeWrap> createState() => _AudioBadgeWrapState();
}

class _AudioBadgeWrapState extends State<AudioBadgeWrap>
    with SingleTickerProviderStateMixin {
  late final AnimationController _shimmerController;
  late final Animation<double> _shimmerAnimation;
  bool _reduceMotion = false;
  bool _motionPreferenceLoaded = false;

  @override
  void initState() {
    super.initState();
    _shimmerController = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 900),
    );
    _shimmerAnimation = CurvedAnimation(
      parent: _shimmerController,
      curve: Curves.easeOutCubic,
    );
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final reduceMotion = MediaQuery.disableAnimationsOf(context);
    final changed = !_motionPreferenceLoaded || reduceMotion != _reduceMotion;
    _motionPreferenceLoaded = true;
    _reduceMotion = reduceMotion;
    if (_reduceMotion) {
      _shimmerController.stop();
    } else if (changed) {
      _maybeAnimate();
    }
  }

  @override
  void didUpdateWidget(covariant AudioBadgeWrap oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.songId != widget.songId ||
        oldWidget.audioInfo?.badges.join('|') !=
            widget.audioInfo?.badges.join('|')) {
      _maybeAnimate();
    }
  }

  void _maybeAnimate() {
    if (_reduceMotion) return;
    if (!widget.animateOnTrackChange) return;
    if (!(widget.audioInfo?.isHiRes ?? false)) return;
    _shimmerController
      ..stop()
      ..value = 0
      ..forward();
  }

  @override
  void dispose() {
    _shimmerController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (!widget.settings.showHiResBadge) return const SizedBox.shrink();

    final badges = <_BadgeSpec>[];
    final info = widget.audioInfo;
    if (info != null) {
      if (info.isHiRes) {
        badges.add(const _BadgeSpec('HI-RES', Color(0xFFD2A32E)));
      }
      if (info.isLossless) {
        badges.add(const _BadgeSpec('LOSSLESS', Color(0xFF276BDE)));
      }
      if (info.isDsd) {
        badges.add(const _BadgeSpec('DSD', Color(0xFF8759D2)));
      }
      if (info.isMqa) {
        badges.add(const _BadgeSpec('MQA', Color(0xFF139A8A)));
      }
      if (!info.isHiRes && !info.isLossless && !info.isDsd && !info.isMqa) {
        badges.add(
          _BadgeSpec(info.codec.toUpperCase(), const Color(0xFF727B88)),
        );
      }
    }

    if (widget.settings.showBitPerfectWarning &&
        (widget.outputInfo?.systemRateMatches(info) ?? false)) {
      badges.add(const _BadgeSpec('SYSTEM RATE MATCH', Color(0xFF2F9E58)));
    }

    if (badges.isEmpty) return const SizedBox.shrink();

    final wrap = Wrap(
      spacing: 6,
      runSpacing: 6,
      children: [
        for (final badge in badges)
          _AudioBadgeChip(label: badge.label, color: badge.color),
      ],
    );

    if (!widget.animateOnTrackChange || _reduceMotion) return wrap;

    return AnimatedBuilder(
      animation: _shimmerAnimation,
      builder: (context, child) {
        final shimmer = _shimmerAnimation.value;
        return ShaderMask(
          shaderCallback: (rect) {
            final sweep = shimmer * 1.8 - 0.4;
            return LinearGradient(
              begin: Alignment(-1.2 + sweep, 0),
              end: Alignment(-0.2 + sweep, 0),
              colors: [
                Colors.white.withValues(alpha: 0),
                Colors.white.withValues(alpha: 0.14),
                Colors.white.withValues(alpha: 0.5),
                Colors.white.withValues(alpha: 0.14),
                Colors.white.withValues(alpha: 0),
              ],
              stops: const [0, 0.3, 0.5, 0.7, 1],
            ).createShader(rect);
          },
          blendMode: BlendMode.srcATop,
          child: child,
        );
      },
      child: wrap,
    );
  }
}

class _AudioBadgeChip extends StatelessWidget {
  const _AudioBadgeChip({required this.label, required this.color});

  final String label;
  final Color color;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
      decoration: BoxDecoration(
        color: color,
        borderRadius: BorderRadius.circular(999),
        border: Border.all(color: Colors.black, width: 2),
      ),
      child: Text(
        label,
        style: const TextStyle(
          color: Colors.white,
          fontSize: 10,
          fontWeight: FontWeight.w900,
          letterSpacing: 0.3,
        ),
      ),
    );
  }
}

class _BadgeSpec {
  const _BadgeSpec(this.label, this.color);

  final String label;
  final Color color;
}
