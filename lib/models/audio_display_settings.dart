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
      showAudioInfoPanel: json['showAudioInfoPanel'] as bool? ?? true,
      showHiResBadge: json['showHiResBadge'] as bool? ?? true,
      showFileFrequencyInfo: json['showFileFrequencyInfo'] as bool? ?? true,
      showOutputFrequencyInfo: json['showOutputFrequencyInfo'] as bool? ?? true,
      showSongListBadges: json['showSongListBadges'] as bool? ?? false,
      showBitPerfectWarning: json['showBitPerfectWarning'] as bool? ?? true,
    );
  }

  final bool showAudioInfoPanel;
  final bool showHiResBadge;
  final bool showFileFrequencyInfo;
  final bool showOutputFrequencyInfo;
  final bool showSongListBadges;
  final bool showBitPerfectWarning;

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
