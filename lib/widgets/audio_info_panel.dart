import 'package:flutter/material.dart';

import '../models/audio_display_settings.dart';
import '../models/audio_file_info.dart';
import '../models/output_device_info.dart';
import '../theme/app_theme.dart';
import 'audio_badges.dart';

class AudioInfoPanel extends StatelessWidget {
  const AudioInfoPanel({
    super.key,
    required this.songId,
    required this.settings,
    this.audioInfo,
    this.outputInfo,
  });

  final String songId;
  final AudioDisplaySettings settings;
  final AudioFileInfo? audioInfo;
  final OutputDeviceInfo? outputInfo;

  @override
  Widget build(BuildContext context) {
    final visible = settings.showAudioInfoPanel;
    final textColor =
        Theme.of(context).textTheme.bodyLarge?.color ?? Colors.black;

    return AnimatedSlide(
      offset: visible ? Offset.zero : const Offset(0, 0.08),
      duration: const Duration(milliseconds: 420),
      curve: Curves.easeOutBack,
      child: AnimatedOpacity(
        duration: const Duration(milliseconds: 240),
        opacity: visible ? 1 : 0,
        child: IgnorePointer(
          ignoring: !visible,
          child: Container(
            width: double.infinity,
            padding: const EdgeInsets.all(12),
            decoration: BoxDecoration(
              color: Theme.of(context).colorScheme.surface,
              border: Border.all(color: Colors.black, width: 3),
              borderRadius: BorderRadius.circular(20),
              boxShadow: AppTheme.hardShadow,
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  audioInfo?.headlineSummary ?? 'Audio information unavailable',
                  style: const TextStyle(
                    color: Colors.black,
                    fontSize: 14,
                    fontWeight: FontWeight.w900,
                  ),
                ),
                const SizedBox(height: 6),
                Text(
                  'Bitrate: ${audioInfo?.bitrateLabel ?? 'Unavailable'}  •  ${audioInfo?.channelLabel ?? 'Unavailable'}',
                  style: const TextStyle(
                    color: Colors.black,
                    fontSize: 11,
                    fontWeight: FontWeight.w800,
                  ),
                ),
                const SizedBox(height: 8),
                AudioBadgeWrap(
                  songId: songId,
                  settings: settings,
                  audioInfo: audioInfo,
                  outputInfo: outputInfo,
                  animateOnTrackChange: false,
                ),
                if (settings.showFileFrequencyInfo) ...[
                  const SizedBox(height: 10),
                  _Divider(textColor: textColor),
                  const SizedBox(height: 8),
                  const _SectionTitle('FILE FREQUENCY'),
                  _InfoLine('Sample Rate', _value(audioInfo?.sampleRate, 'Hz')),
                  _InfoLine(
                    'Bit Depth',
                    audioInfo?.bitDepthLabel ?? 'Unavailable',
                  ),
                  _InfoLine(
                    'Channels',
                    audioInfo?.channelLabel ?? 'Unavailable',
                  ),
                  _InfoLine(
                    'File Size',
                    audioInfo?.fileSizeLabel ?? 'Unavailable',
                  ),
                ],
                if (settings.showOutputFrequencyInfo) ...[
                  const SizedBox(height: 10),
                  _Divider(textColor: textColor),
                  const SizedBox(height: 8),
                  const _SectionTitle('OUTPUT FREQUENCY'),
                  _InfoLine(
                    'Device',
                    outputInfo == null
                        ? 'Unavailable'
                        : [
                            outputInfo!.transportLabel ??
                                outputInfo!.deviceType,
                            outputInfo!.deviceName,
                          ].where((item) => item.trim().isNotEmpty).join(' • '),
                  ),
                  _InfoLine(
                    'System Rate',
                    outputInfo?.outputRateLabel ?? 'Unavailable',
                  ),
                  _InfoLine(
                    'Out Bits',
                    outputInfo?.outputBitDepthLabel ?? 'Unavailable',
                  ),
                  _InfoLine(
                    'Codec',
                    outputInfo == null
                        ? 'Unavailable'
                        : outputInfo!.systemRateMatches(audioInfo)
                        ? '${outputInfo!.codecLabel} (System Rate Match)'
                        : audioInfo?.sampleRate == null ||
                              outputInfo!.currentOutputSampleRate == null
                        ? outputInfo!.codecLabel
                        : '${outputInfo!.codecLabel} (File ${audioInfo!.sampleRate} / system ${outputInfo!.currentOutputSampleRate} Hz)',
                  ),
                  if ((outputInfo?.btCodec?.isNotEmpty ?? false) ||
                      (outputInfo?.usbAudioClass?.isNotEmpty ?? false))
                    _InfoLine(
                      outputInfo?.btCodec != null ? 'BT CODEC' : 'USB',
                      outputInfo?.btCodec != null
                          ? outputInfo!.codecLabel
                          : outputInfo!.usbAudioClass!,
                    ),
                ],
                if ((audioInfo?.availabilityReason?.isNotEmpty ?? false) ||
                    (outputInfo?.availabilityReason?.isNotEmpty ?? false)) ...[
                  const SizedBox(height: 10),
                  _Divider(textColor: textColor),
                  const SizedBox(height: 8),
                  Text(
                    audioInfo?.availabilityReason ??
                        outputInfo?.availabilityReason ??
                        '',
                    style: const TextStyle(
                      color: Colors.black,
                      fontSize: 11,
                      fontWeight: FontWeight.w800,
                    ),
                  ),
                ],
              ],
            ),
          ),
        ),
      ),
    );
  }

  static String _value(int? value, String suffix) {
    if (value == null) return 'Unavailable';
    return '$value $suffix';
  }
}

class _SectionTitle extends StatelessWidget {
  const _SectionTitle(this.text);

  final String text;

  @override
  Widget build(BuildContext context) {
    return Text(
      text,
      style: const TextStyle(
        color: Colors.black,
        fontSize: 10,
        fontWeight: FontWeight.w900,
        letterSpacing: 0.4,
      ),
    );
  }
}

class _InfoLine extends StatelessWidget {
  const _InfoLine(this.label, this.value);

  final String label;
  final String value;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(top: 4),
      child: Row(
        children: [
          Expanded(
            child: Text(
              label,
              style: const TextStyle(
                color: Colors.black,
                fontSize: 11,
                fontWeight: FontWeight.w800,
              ),
            ),
          ),
          const SizedBox(width: 10),
          Flexible(
            child: Text(
              value,
              textAlign: TextAlign.right,
              style: const TextStyle(
                color: Colors.black,
                fontSize: 11,
                fontWeight: FontWeight.w900,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _Divider extends StatelessWidget {
  const _Divider({required this.textColor});

  final Color textColor;

  @override
  Widget build(BuildContext context) {
    return Container(height: 1, color: textColor.withValues(alpha: 0.18));
  }
}
