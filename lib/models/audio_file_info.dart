class AudioFileInfo {
  const AudioFileInfo({
    required this.codec,
    required this.container,
    required this.fileSizeBytes,
    required this.isHiRes,
    required this.isLossless,
    required this.isDsd,
    required this.isMqa,
    this.bitDepth,
    this.sampleRate,
    this.bitrate,
    this.channels,
    this.durationMs,
    this.channelLayout,
    this.dsdRateLabel,
    this.availabilityReason,
  });

  factory AudioFileInfo.fromMap(Map<dynamic, dynamic> map) {
    return AudioFileInfo(
      codec: (map['codec'] as String? ?? 'Unknown').trim(),
      container: (map['container'] as String? ?? '').trim(),
      bitDepth: _readInt(map['bitDepth']),
      sampleRate: _readInt(map['sampleRate']),
      bitrate: _readInt(map['bitrate']),
      channels: _readInt(map['channels']),
      durationMs: _readInt(map['durationMs']),
      fileSizeBytes: _readInt(map['fileSizeBytes']) ?? 0,
      isHiRes: map['isHiRes'] == true,
      isLossless: map['isLossless'] == true,
      isDsd: map['isDsd'] == true,
      isMqa: map['isMqa'] == true,
      channelLayout: (map['channelLayout'] as String?)?.trim(),
      dsdRateLabel: (map['dsdRateLabel'] as String?)?.trim(),
      availabilityReason: (map['availabilityReason'] as String?)?.trim(),
    );
  }

  final String codec;
  final String container;
  final int? bitDepth;
  final int? sampleRate;
  final int? bitrate;
  final int? channels;
  final int? durationMs;
  final int fileSizeBytes;
  final bool isHiRes;
  final bool isLossless;
  final bool isDsd;
  final bool isMqa;
  final String? channelLayout;
  final String? dsdRateLabel;
  final String? availabilityReason;

  bool get isAvailable => availabilityReason == null;

  String get formatLabel {
    if (isDsd && dsdRateLabel != null && dsdRateLabel!.isNotEmpty) {
      return dsdRateLabel!;
    }
    return codec;
  }

  String get bitDepthLabel =>
      bitDepth == null ? 'Unknown bits' : '$bitDepth-bit';

  String get sampleRateLabel {
    if (sampleRate == null) return 'Unknown rate';
    final rate = sampleRate!;
    if (rate >= 1000000) {
      return '${(rate / 1000000).toStringAsFixed(rate % 1000000 == 0 ? 0 : 1)}MHz';
    }
    return '${(rate / 1000).toStringAsFixed(rate % 1000 == 0 ? 0 : 1)}kHz';
  }

  String get bitrateLabel {
    if (bitrate == null || bitrate == 0) {
      return isLossless ? 'Lossless' : 'Unknown bitrate';
    }
    return '${(bitrate! / 1000).round()} kbps';
  }

  String get channelLabel {
    final count = channels;
    if (count == null || count <= 0) return 'Unknown channels';
    if (channelLayout != null && channelLayout!.isNotEmpty) {
      return channelLayout!;
    }
    return switch (count) {
      1 => 'Mono',
      2 => 'Stereo',
      _ => '$count channels',
    };
  }

  String get fileSizeLabel {
    if (fileSizeBytes <= 0) return 'Unknown size';
    const units = ['B', 'KB', 'MB', 'GB', 'TB'];
    var size = fileSizeBytes.toDouble();
    var unitIndex = 0;
    while (size >= 1024 && unitIndex < units.length - 1) {
      size /= 1024;
      unitIndex++;
    }
    final decimals = size >= 10 || unitIndex == 0 ? 0 : 1;
    return '${size.toStringAsFixed(decimals)} ${units[unitIndex]}';
  }

  String get headlineSummary {
    final parts = <String>[formatLabel];
    if (bitDepth != null) parts.add(bitDepthLabel);
    if (sampleRate != null) parts.add(sampleRateLabel);
    return parts.join('  •  ');
  }

  List<String> get badges {
    final badges = <String>[];
    if (isHiRes) badges.add('HI-RES');
    if (isLossless) badges.add('LOSSLESS');
    if (isDsd) badges.add('DSD');
    if (isMqa) badges.add('MQA');
    if (!isLossless && !isHiRes && !isDsd && !isMqa) {
      badges.add(codec.toUpperCase());
    }
    return badges;
  }

  static int? _readInt(Object? value) {
    return switch (value) {
      int number => number,
      double number => number.round(),
      String text => int.tryParse(text),
      _ => null,
    };
  }
}
