import 'package:brutal_beats/services/lyrics_service.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('LyricsDocument parses synced lyrics with timestamps', () {
    final lyrics = LyricsDocument.fromRawText(
      '[ar:Poster Club]\n'
      '[00:12.34]First line\n'
      '[00:48.9]Second line',
      source: 'Embedded lyrics',
    );

    expect(lyrics, isNotNull);
    expect(lyrics!.isSynced, isTrue);
    expect(lyrics.lines, hasLength(2));
    expect(lyrics.lines.first.text, 'First line');
    expect(
      lyrics.lines.first.start,
      const Duration(seconds: 12, milliseconds: 340),
    );
    expect(
      lyrics.lines.last.start,
      const Duration(seconds: 48, milliseconds: 900),
    );
  });

  test('LyricsDocument parses plain lyrics without timestamps', () {
    final lyrics = LyricsDocument.fromRawText(
      'Hard shadows on the floor\n'
      '\n'
      'Keep the speakers warm',
      source: 'LRCLIB',
    );

    expect(lyrics, isNotNull);
    expect(lyrics!.isSynced, isFalse);
    expect(lyrics.lines.map((line) => line.text).toList(), [
      'Hard shadows on the floor',
      'Keep the speakers warm',
    ]);
  });
}
