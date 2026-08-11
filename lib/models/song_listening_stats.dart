/// Immutable listening history for one song.
class SongListeningStats {
  const SongListeningStats({
    required this.firstSeenAt,
    this.playCount = 0,
    this.completedCount = 0,
    this.totalListenedDuration = Duration.zero,
    this.lastPlayedAt,
  });

  factory SongListeningStats.initial(DateTime firstSeenAt) {
    return SongListeningStats(firstSeenAt: firstSeenAt.toUtc());
  }

  /// Decodes both the current schema and earlier unversioned field names.
  /// Invalid fields fall back independently so one bad value does not discard
  /// the rest of a song's history.
  factory SongListeningStats.fromJson(
    Map<String, dynamic> json, {
    DateTime? fallbackFirstSeenAt,
  }) {
    final playCount = _nonNegativeInt(json['playCount'] ?? json['plays']);
    final completedCount = _nonNegativeInt(
      json['completedCount'] ?? json['completions'],
    ).clamp(0, playCount);
    final firstSeenAt =
        _dateTime(
          json['firstSeenAt'] ?? json['recentlyAddedAt'] ?? json['addedAt'],
        ) ??
        fallbackFirstSeenAt?.toUtc() ??
        DateTime.fromMillisecondsSinceEpoch(0, isUtc: true);
    final decodedLastPlayedAt = _dateTime(
      json['lastPlayedAt'] ?? json['lastPlayed'],
    );
    return SongListeningStats(
      playCount: playCount,
      completedCount: completedCount,
      totalListenedDuration: Duration(
        milliseconds: _nonNegativeInt(
          json['totalListenedMs'] ??
              json['totalListenedDurationMs'] ??
              json['listenedMs'],
        ),
      ),
      firstSeenAt: firstSeenAt,
      lastPlayedAt:
          decodedLastPlayedAt != null &&
              !decodedLastPlayedAt.isBefore(firstSeenAt)
          ? decodedLastPlayedAt
          : null,
    );
  }

  final int playCount;
  final int completedCount;
  final Duration totalListenedDuration;
  final DateTime firstSeenAt;
  final DateTime? lastPlayedAt;

  SongListeningStats record({
    Duration listenedDuration = Duration.zero,
    bool qualifiedPlay = false,
    bool completed = false,
    required DateTime occurredAt,
  }) {
    final listenedMilliseconds = listenedDuration.isNegative
        ? 0
        : listenedDuration.inMilliseconds;
    if (listenedMilliseconds == 0 && !qualifiedPlay && !completed) {
      return this;
    }
    final nextPlayCount = playCount + (qualifiedPlay ? 1 : 0);
    final recordsCompletion = completed && completedCount < nextPlayCount;
    if (listenedMilliseconds == 0 && !qualifiedPlay && !recordsCompletion) {
      return this;
    }

    final eventTime = occurredAt.toUtc();
    final previousLastPlayedAt = lastPlayedAt;
    final nextLastPlayedAt =
        previousLastPlayedAt == null || eventTime.isAfter(previousLastPlayedAt)
        ? eventTime
        : previousLastPlayedAt;

    return SongListeningStats(
      playCount: nextPlayCount,
      completedCount: completedCount + (recordsCompletion ? 1 : 0),
      totalListenedDuration: Duration(
        milliseconds:
            totalListenedDuration.inMilliseconds + listenedMilliseconds,
      ),
      firstSeenAt: firstSeenAt,
      lastPlayedAt: nextLastPlayedAt,
    );
  }

  Map<String, dynamic> toJson() {
    return <String, dynamic>{
      'version': 1,
      'playCount': playCount,
      'completedCount': completedCount,
      'totalListenedMs': totalListenedDuration.inMilliseconds,
      'firstSeenAt': firstSeenAt.toUtc().toIso8601String(),
      'lastPlayedAt': lastPlayedAt?.toUtc().toIso8601String(),
    };
  }

  @override
  bool operator ==(Object other) {
    return other is SongListeningStats &&
        other.playCount == playCount &&
        other.completedCount == completedCount &&
        other.totalListenedDuration == totalListenedDuration &&
        other.firstSeenAt == firstSeenAt &&
        other.lastPlayedAt == lastPlayedAt;
  }

  @override
  int get hashCode => Object.hash(
    playCount,
    completedCount,
    totalListenedDuration,
    firstSeenAt,
    lastPlayedAt,
  );

  static int _nonNegativeInt(Object? value) {
    final parsed = switch (value) {
      int number => number,
      num number when number.isFinite => number.toInt(),
      String text => int.tryParse(text.trim()) ?? 0,
      _ => 0,
    };
    return parsed < 0 ? 0 : parsed;
  }

  static DateTime? _dateTime(Object? value) {
    try {
      return switch (value) {
        DateTime dateTime => dateTime.toUtc(),
        int milliseconds => DateTime.fromMillisecondsSinceEpoch(
          milliseconds,
          isUtc: true,
        ),
        String text => DateTime.tryParse(text)?.toUtc(),
        _ => null,
      };
    } on ArgumentError {
      return null;
    }
  }
}
