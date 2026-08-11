import 'dart:io';

import 'package:brutal_beats/models/song_model.dart';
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

  test('LyricsDocument defensively snapshots immutable lines', () {
    final sourceLines = <LyricsLine>[const LyricsLine(text: 'Original line')];
    final document = LyricsDocument(
      lines: sourceLines,
      source: 'test',
      isSynced: false,
    );

    sourceLines.add(const LyricsLine(text: 'Late mutation'));

    expect(document.lines.map((line) => line.text), <String>['Original line']);
    expect(
      () => document.lines.add(const LyricsLine(text: 'External mutation')),
      throwsUnsupportedError,
    );
  });

  test('LyricsDocument rejects oversized text and excessive line counts', () {
    final oversized = ''.padRight(LyricsDocument.maxInputCharacters + 1, 'x');
    final excessiveLines = List<String>.filled(
      LyricsDocument.maxInputLines + 1,
      'line',
    ).join('\n');

    expect(LyricsDocument.fromRawText(oversized, source: 'test'), isNull);
    expect(LyricsDocument.fromRawText(excessiveLines, source: 'test'), isNull);
  });

  test(
    'LyricsService reads embedded lyrics without a platform plugin',
    () async {
      final directory = await Directory.systemTemp.createTemp('brutal-lyrics-');
      addTearDown(() => directory.delete(recursive: true));
      final audioFile = File(
        '${directory.path}${Platform.pathSeparator}embedded.mp3',
      );
      await audioFile.writeAsBytes(const [0]);

      String? requestedPath;
      final service = LyricsService(
        embeddedLyricsReader: (path) async {
          requestedPath = path;
          return '[00:01.25]Embedded line';
        },
      );
      addTearDown(service.close);

      final lyrics = await service.loadLyrics(
        BrutalSong.fromFilePath(audioFile.path),
      );

      expect(requestedPath, audioFile.path);
      expect(lyrics?.source, 'Embedded lyrics');
      expect(lyrics?.isSynced, isTrue);
      expect(lyrics?.lines.single.text, 'Embedded line');
    },
  );

  test(
    'LyricsService falls back to a sidecar when tag reading fails',
    () async {
      final directory = await Directory.systemTemp.createTemp('brutal-lyrics-');
      addTearDown(() => directory.delete(recursive: true));
      final audioFile = File(
        '${directory.path}${Platform.pathSeparator}sidecar.mp3',
      );
      await audioFile.writeAsBytes(const [0]);
      await File(
        '${directory.path}${Platform.pathSeparator}sidecar.lrc',
      ).writeAsString('[00:02.00]Sidecar line');

      final service = LyricsService(
        embeddedLyricsReader: (_) async => throw StateError('bad tags'),
      );
      addTearDown(service.close);

      final lyrics = await service.loadLyrics(
        BrutalSong.fromFilePath(audioFile.path),
      );

      expect(lyrics?.source, 'LRC sidecar');
      expect(lyrics?.lines.single.text, 'Sidecar line');
    },
  );
}
