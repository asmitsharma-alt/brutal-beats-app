import 'package:brutal_beats/models/audio_display_settings.dart';
import 'package:brutal_beats/models/audio_file_info.dart';
import 'package:brutal_beats/models/output_device_info.dart';
import 'package:brutal_beats/widgets/audio_badges.dart';
import 'package:brutal_beats/widgets/audio_info_panel.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  testWidgets('equal reported rates are labeled as a system rate match', (
    tester,
  ) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(500, 1000);
    addTearDown(tester.view.reset);

    await tester.pumpWidget(
      const MaterialApp(
        home: Scaffold(
          body: SingleChildScrollView(
            child: AudioInfoPanel(
              songId: 'song',
              settings: AudioDisplaySettings(),
              audioInfo: AudioFileInfo(
                codec: 'FLAC',
                container: 'FLAC',
                bitDepth: 24,
                sampleRate: 96000,
                bitrate: 4608000,
                channels: 2,
                fileSizeBytes: 1024,
                isHiRes: true,
                isLossless: true,
                isDsd: false,
                isMqa: false,
              ),
              outputInfo: OutputDeviceInfo(
                deviceType: 'usb',
                deviceName: 'USB DAC',
                maxSampleRate: 192000,
                maxBitDepth: 32,
                currentOutputSampleRate: 96000,
                currentOutputBitDepth: null,
                supportsHiResOutput: true,
              ),
            ),
          ),
        ),
      ),
    );

    expect(find.text('System Rate'), findsOneWidget);
    expect(find.text('PCM (System Rate Match)'), findsOneWidget);
    expect(find.text('SYSTEM RATE MATCH'), findsOneWidget);
    expect(find.textContaining('Bit-Perfect'), findsNothing);
    expect(find.text('BIT-PERF'), findsNothing);
  });

  testWidgets('legacy warning flag hides the system rate match badge', (
    tester,
  ) async {
    await tester.pumpWidget(
      const MaterialApp(
        home: AudioBadgeWrap(
          songId: 'song',
          settings: AudioDisplaySettings(showBitPerfectWarning: false),
          audioInfo: AudioFileInfo(
            codec: 'FLAC',
            container: 'FLAC',
            sampleRate: 96000,
            fileSizeBytes: 1,
            isHiRes: false,
            isLossless: true,
            isDsd: false,
            isMqa: false,
          ),
          outputInfo: OutputDeviceInfo(
            deviceType: 'usb',
            deviceName: 'USB DAC',
            currentOutputSampleRate: 96000,
            supportsHiResOutput: true,
          ),
        ),
      ),
    );

    expect(find.text('LOSSLESS'), findsOneWidget);
    expect(find.text('SYSTEM RATE MATCH'), findsNothing);
  });
}
