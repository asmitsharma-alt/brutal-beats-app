import 'audio_file_info.dart';

class OutputDeviceInfo {
  const OutputDeviceInfo({
    required this.deviceType,
    required this.deviceName,
    required this.supportsHiResOutput,
    this.manufacturer,
    this.maxSampleRate,
    this.maxBitDepth,
    this.currentOutputSampleRate,
    this.currentOutputBitDepth,
    this.channels,
    this.btCodec,
    this.btCodecBitrate,
    this.usbAudioClass,
    this.transportLabel,
    this.availabilityReason,
  });

  factory OutputDeviceInfo.fromMap(Map<dynamic, dynamic> map) {
    return OutputDeviceInfo(
      deviceType: (map['deviceType'] as String? ?? 'unknown').trim(),
      deviceName: (map['deviceName'] as String? ?? 'Unavailable').trim(),
      manufacturer: (map['manufacturer'] as String?)?.trim(),
      maxSampleRate: _readInt(map['maxSampleRate']),
      maxBitDepth: _readInt(map['maxBitDepth']),
      currentOutputSampleRate: _readInt(map['currentOutputSampleRate']),
      currentOutputBitDepth: _readInt(map['currentOutputBitDepth']),
      channels: _readInt(map['channels']),
      btCodec: (map['btCodec'] as String?)?.trim(),
      btCodecBitrate: _readInt(map['btCodecBitrate']),
      usbAudioClass: (map['usbAudioClass'] as String?)?.trim(),
      transportLabel: (map['transportLabel'] as String?)?.trim(),
      availabilityReason: (map['availabilityReason'] as String?)?.trim(),
      supportsHiResOutput: map['supportsHiResOutput'] == true,
    );
  }

  final String deviceType;
  final String deviceName;
  final String? manufacturer;
  final int? maxSampleRate;
  final int? maxBitDepth;
  final int? currentOutputSampleRate;
  final int? currentOutputBitDepth;
  final int? channels;
  final String? btCodec;
  final int? btCodecBitrate;
  final String? usbAudioClass;
  final String? transportLabel;
  final String? availabilityReason;
  final bool supportsHiResOutput;

  bool get isAvailable => availabilityReason == null;

  bool isBitPerfectFor(AudioFileInfo? fileInfo) {
    if (fileInfo == null || fileInfo.sampleRate == null) return false;
    if (currentOutputSampleRate == null) return false;
    if (fileInfo.sampleRate != currentOutputSampleRate) return false;
    final fileBits = fileInfo.bitDepth;
    final outBits = currentOutputBitDepth;
    if (fileBits != null && outBits != null && outBits < fileBits) {
      return false;
    }
    return true;
  }

  String get outputRateLabel {
    final sampleRate = currentOutputSampleRate;
    if (sampleRate == null) return 'Unavailable';
    return _rateLabel(sampleRate);
  }

  String get outputBitDepthLabel {
    final bitDepth = currentOutputBitDepth;
    if (bitDepth == null) return 'Unavailable';
    return '$bitDepth-bit';
  }

  String get maxCapabilityLabel {
    final parts = <String>[];
    if (maxBitDepth != null) parts.add('$maxBitDepth-bit');
    if (maxSampleRate != null) parts.add(_rateLabel(maxSampleRate!));
    return parts.isEmpty ? 'Unavailable' : parts.join(' / ');
  }

  String get codecLabel {
    if (btCodec == null || btCodec!.isEmpty) {
      return isBitPerfectFor(null) ? 'PCM' : 'PCM';
    }
    final bitrate = btCodecBitrate == null ? '' : ' ${btCodecBitrate}kbps';
    return '${btCodec!}$bitrate';
  }

  static int? _readInt(Object? value) {
    return switch (value) {
      int number => number,
      double number => number.round(),
      String text => int.tryParse(text),
      _ => null,
    };
  }

  static String _rateLabel(int rate) {
    if (rate >= 1000000) {
      return '${(rate / 1000000).toStringAsFixed(rate % 1000000 == 0 ? 0 : 1)}MHz';
    }
    return '${(rate / 1000).toStringAsFixed(rate % 1000 == 0 ? 0 : 1)}kHz';
  }
}
