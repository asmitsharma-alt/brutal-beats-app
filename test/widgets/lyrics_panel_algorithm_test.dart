import 'dart:collection';

import 'package:brutal_beats/services/lyrics_service.dart';
import 'package:brutal_beats/widgets/lyrics_panel.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('activeLyricsLineIndex', () {
    test('preserves boundary and duplicate timestamp behavior', () {
      final lines = <LyricsLine>[
        const LyricsLine(text: 'first', start: Duration(seconds: 1)),
        const LyricsLine(text: 'second', start: Duration(seconds: 3)),
        const LyricsLine(text: 'also second', start: Duration(seconds: 3)),
        const LyricsLine(text: 'last', start: Duration(seconds: 8)),
      ];

      expect(activeLyricsLineIndex(lines, Duration.zero), -1);
      expect(activeLyricsLineIndex(lines, const Duration(seconds: 1)), 0);
      expect(activeLyricsLineIndex(lines, const Duration(seconds: 3)), 2);
      expect(activeLyricsLineIndex(lines, const Duration(seconds: 7)), 2);
      expect(activeLyricsLineIndex(lines, const Duration(seconds: 8)), 3);
    });

    test('uses logarithmic reads for the maximum accepted timeline', () {
      final lines = _CountingLyricsLines(LyricsDocument.maxParsedLines);

      for (final (position, expected) in <(Duration, int)>[
        (Duration.zero, 0),
        (const Duration(seconds: 10000), 10000),
        (const Duration(seconds: 19999), 19999),
        (const Duration(days: 1), 19999),
      ]) {
        lines.readCount = 0;
        expect(activeLyricsLineIndex(lines, position), expected);
        expect(lines.readCount, lessThanOrEqualTo(16));
      }
    });
  });
}

class _CountingLyricsLines extends ListBase<LyricsLine> {
  _CountingLyricsLines(this._length);

  final int _length;
  int readCount = 0;

  @override
  int get length => _length;

  @override
  set length(int value) => throw UnsupportedError('fixed length');

  @override
  LyricsLine operator [](int index) {
    RangeError.checkValidIndex(index, this);
    readCount++;
    return LyricsLine(
      text: 'Line $index',
      start: Duration(seconds: index),
    );
  }

  @override
  void operator []=(int index, LyricsLine value) {
    throw UnsupportedError('read only');
  }
}
