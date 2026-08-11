class AudioDisplaySettings {
  const AudioDisplaySettings({
    this.showAudioInfoPanel = true,
    this.showHiResBadge = true,
    this.showFileFrequencyInfo = true,
    this.showOutputFrequencyInfo = true,
    this.showSongListBadges = false,
    this.showBitPerfectWarning = true,
  });

  factory AudioDisplaySettings.fromJson(Map<String, dynamic> json) {
    return AudioDisplaySettings(
      showAudioInfoPanel: _readBool(json['showAudioInfoPanel'], fallback: true),
      showHiResBadge: _readBool(json['showHiResBadge'], fallback: true),
      showFileFrequencyInfo: _readBool(
        json['showFileFrequencyInfo'],
        fallback: true,
      ),
      showOutputFrequencyInfo: _readBool(
        json['showOutputFrequencyInfo'],
        fallback: true,
      ),
      showSongListBadges: _readBool(
        json['showSongListBadges'],
        fallback: false,
      ),
      showBitPerfectWarning: _readBool(
        json['showBitPerfectWarning'],
        fallback: true,
      ),
    );
  }

  final bool showAudioInfoPanel;
  final bool showHiResBadge;
  final bool showFileFrequencyInfo;
  final bool showOutputFrequencyInfo;
  final bool showSongListBadges;

  /// Legacy persisted key; now controls the conservative system-rate-match
  /// badge because Android does not expose the routed AudioTrack format here.
  final bool showBitPerfectWarning;

  static bool _readBool(Object? value, {required bool fallback}) =>
      value is bool ? value : fallback;

  Map<String, dynamic> toJson() {
    return {
      'showAudioInfoPanel': showAudioInfoPanel,
      'showHiResBadge': showHiResBadge,
      'showFileFrequencyInfo': showFileFrequencyInfo,
      'showOutputFrequencyInfo': showOutputFrequencyInfo,
      'showSongListBadges': showSongListBadges,
      'showBitPerfectWarning': showBitPerfectWarning,
    };
  }

  AudioDisplaySettings copyWith({
    bool? showAudioInfoPanel,
    bool? showHiResBadge,
    bool? showFileFrequencyInfo,
    bool? showOutputFrequencyInfo,
    bool? showSongListBadges,
    bool? showBitPerfectWarning,
  }) {
    return AudioDisplaySettings(
      showAudioInfoPanel: showAudioInfoPanel ?? this.showAudioInfoPanel,
      showHiResBadge: showHiResBadge ?? this.showHiResBadge,
      showFileFrequencyInfo:
          showFileFrequencyInfo ?? this.showFileFrequencyInfo,
      showOutputFrequencyInfo:
          showOutputFrequencyInfo ?? this.showOutputFrequencyInfo,
      showSongListBadges: showSongListBadges ?? this.showSongListBadges,
      showBitPerfectWarning:
          showBitPerfectWarning ?? this.showBitPerfectWarning,
    );
  }
}
