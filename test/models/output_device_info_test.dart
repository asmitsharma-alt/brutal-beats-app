import 'package:brutal_beats/models/audio_file_info.dart';
import 'package:brutal_beats/models/output_device_info.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('OutputDeviceInfo', () {
    test('keeps maximum bit depth separate from unknown current format', () {
      final output = OutputDeviceInfo.fromMap({
        'deviceType': 'usb',
        'deviceName': 'USB DAC',
        'supportsHiResOutput': true,
        'maxSampleRate': 192000,
        'maxBitDepth': 32,
        'currentOutputSampleRate': 96000,
        'currentOutputBitDepth': null,
      });

      expect(output.maxBitDepth, 32);
      expect(output.currentOutputBitDepth, isNull);
      expect(output.outputBitDepthLabel, 'Unavailable');
      expect(output.maxCapabilityLabel, '32-bit / 192kHz');
    });

    test('rate match only compares the reported Android system rate', () {
      const file = AudioFileInfo(
        codec: 'FLAC',
        container: 'FLAC',
        bitDepth: 24,
        sampleRate: 96000,
        fileSizeBytes: 1,
        isHiRes: true,
        isLossless: true,
        isDsd: false,
        isMqa: false,
      );
      const output = OutputDeviceInfo(
        deviceType: 'usb',
        deviceName: 'USB DAC',
        maxBitDepth: 32,
        currentOutputSampleRate: 96000,
        currentOutputBitDepth: null,
        supportsHiResOutput: true,
      );

      expect(output.systemRateMatches(file), isTrue);
      expect(output.currentOutputBitDepth, isNull);
    });
  });
}
