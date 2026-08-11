import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:brutal_beats/models/song_model.dart';
import 'package:brutal_beats/services/lyrics_service.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('LyricsService regressions', () {
    test('applies positive and negative LRC offsets', () {
      final delayed = LyricsDocument.fromRawText(
        '[offset:+500]\n[00:01.00]Delayed',
        source: 'test',
      );
      final clamped = LyricsDocument.fromRawText(
        '[offset:-2000]\n[00:01.00]Clamped',
        source: 'test',
      );

      expect(delayed?.lines.single.start, const Duration(milliseconds: 1500));
      expect(clamped?.lines.single.start, Duration.zero);
    });

    test('falls through invalid embedded lyrics to a sidecar', () async {
      final tempDirectory = await Directory.systemTemp.createTemp(
        'brutal_beats_lyrics_test_',
      );
      addTearDown(() => tempDirectory.delete(recursive: true));
      final audioFile = File(
        '${tempDirectory.path}${Platform.pathSeparator}song.mp3',
      );
      await audioFile.writeAsBytes(const <int>[0]);
      final sidecar = File(
        '${tempDirectory.path}${Platform.pathSeparator}song.lrc',
      );
      await sidecar.writeAsString('[00:02.00]Sidecar wins');
      final service = LyricsService(
        embeddedLyricsReader: (_) async => '[ar:metadata only]',
      );
      addTearDown(service.close);

      final document = await service.loadLyrics(_localSong(audioFile.path));

      expect(document, isNotNull);
      expect(document!.source, 'LRC sidecar');
      expect(document.lines.single.text, 'Sidecar wins');
    });

    test('skips an oversized sidecar and reads the bounded fallback', () async {
      final tempDirectory = await Directory.systemTemp.createTemp(
        'brutal_beats_lyrics_limit_test_',
      );
      addTearDown(() => tempDirectory.delete(recursive: true));
      final audioFile = File(
        '${tempDirectory.path}${Platform.pathSeparator}song.mp3',
      );
      await audioFile.writeAsBytes(const <int>[0]);
      await File(
        '${tempDirectory.path}${Platform.pathSeparator}song.lrc',
      ).writeAsBytes(List<int>.filled(LyricsService.maxSidecarBytes + 1, 0x61));
      await File(
        '${tempDirectory.path}${Platform.pathSeparator}song.txt',
      ).writeAsString('[00:03.00]Bounded fallback');
      final service = LyricsService(embeddedLyricsReader: (_) async => null);
      addTearDown(service.close);

      final document = await service.loadLyrics(_localSong(audioFile.path));

      expect(document?.lines.single.text, 'Bounded fallback');
    });

    test('rejects an oversized declared HTTP response', () async {
      final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      addTearDown(() => server.close(force: true));
      var requests = 0;
      final payload = utf8.encode(
        ''.padRight(LyricsService.maxHttpResponseBytes + 1, 'x'),
      );
      _listenSafely(server, (request) async {
        requests++;
        request.response.contentLength = payload.length;
        request.response.add(payload);
        await request.response.close();
      });
      final service = LyricsService(apiBaseUri: _serverUri(server));
      addTearDown(service.close);

      final document = await service.loadLyrics(_remoteSong('Declared cap'));

      expect(document, isNull);
      expect(requests, 2);
    });

    test(
      'rejects a chunked HTTP response when actual bytes exceed the cap',
      () async {
        final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
        addTearDown(() => server.close(force: true));
        var requests = 0;
        final chunk = List<int>.filled(64 * 1024, 0x78);
        _listenSafely(server, (request) async {
          requests++;
          request.response.headers.chunkedTransferEncoding = true;
          final chunkCount = LyricsService.maxHttpResponseBytes ~/ chunk.length;
          for (var index = 0; index <= chunkCount; index++) {
            request.response.add(chunk);
            await request.response.flush();
          }
          await request.response.close();
        });
        final service = LyricsService(apiBaseUri: _serverUri(server));
        addTearDown(service.close);

        final document = await service.loadLyrics(_remoteSong('Chunked cap'));

        expect(document, isNull);
        expect(requests, 2);
      },
    );

    test('keeps normal bounded HTTP response semantics', () async {
      final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      addTearDown(() => server.close(force: true));
      var requests = 0;
      final payload = utf8.encode(
        jsonEncode(<String, Object?>{'plainLyrics': 'Remote line'}),
      );
      _listenSafely(server, (request) async {
        requests++;
        request.response
          ..contentLength = payload.length
          ..add(payload);
        await request.response.close();
      });
      final service = LyricsService(apiBaseUri: _serverUri(server));
      addTearDown(service.close);

      final document = await service.loadLyrics(_remoteSong('Normal reply'));

      expect(document?.lines.single.text, 'Remote line');
      expect(requests, 1);
    });

    test('HTTP timeouts abort work and bound the two-step lookup', () async {
      final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      addTearDown(() => server.close(force: true));
      var requests = 0;
      server.listen((request) {
        requests++;
        // Keep the response pending; LyricsService must abort it on timeout.
      });
      final service = LyricsService(
        apiBaseUri: _serverUri(server),
        requestTimeout: const Duration(milliseconds: 60),
      );
      addTearDown(service.close);
      final stopwatch = Stopwatch()..start();

      final document = await service.loadLyrics(_remoteSong('Timed out'));
      stopwatch.stop();

      expect(document, isNull);
      expect(requests, 2);
      expect(stopwatch.elapsed, lessThan(const Duration(seconds: 1)));
    });

    test('unsafe file URIs fall back without invoking local readers', () async {
      final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      addTearDown(() => server.close(force: true));
      final payload = utf8.encode(
        jsonEncode(<String, Object?>{'plainLyrics': 'Safe fallback'}),
      );
      _listenSafely(server, (request) async {
        request.response
          ..contentLength = payload.length
          ..add(payload);
        await request.response.close();
      });
      var localReaderCalls = 0;
      final service = LyricsService(
        apiBaseUri: _serverUri(server),
        embeddedLyricsReader: (_) async {
          localReaderCalls++;
          return 'must not be read';
        },
      );
      addTearDown(service.close);
      final song = BrutalSong(
        id: 'unsafe-file-uri',
        title: 'Unsafe local source',
        artist: 'Artist',
        album: 'Album',
        duration: const Duration(minutes: 3),
        uri: 'file://private-host/music/song.mp3?token=secret#fragment',
        data: '',
        artworkId: 0,
        fileExtension: 'mp3',
      );

      final document = await service.loadLyrics(song);

      expect(document?.lines.single.text, 'Safe fallback');
      expect(localReaderCalls, 0);
    });

    test(
      'debug failures do not expose local paths or remote queries',
      () async {
        final messages = <String>[];
        final previousDebugPrint = debugPrint;
        debugPrint = (message, {wrapWidth}) {
          if (message != null) messages.add(message);
        };
        addTearDown(() => debugPrint = previousDebugPrint);

        final tempDirectory = await Directory.systemTemp.createTemp(
          'private_lyrics_path_',
        );
        addTearDown(() => tempDirectory.delete(recursive: true));
        final audioFile = File(
          '${tempDirectory.path}${Platform.pathSeparator}secret-song.mp3',
        );
        await audioFile.writeAsBytes(const <int>[0]);
        final localService = LyricsService(
          embeddedLyricsReader: (path) async =>
              throw StateError('private failure at $path'),
        );
        addTearDown(localService.close);
        await localService.loadLyrics(_localSong(audioFile.path, title: ''));

        final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
        addTearDown(() => server.close(force: true));
        _listenSafely(server, (request) async {
          request.response.write('{');
          await request.response.close();
        });
        final remoteService = LyricsService(apiBaseUri: _serverUri(server));
        addTearDown(remoteService.close);
        const privateQuery = 'private-query-value';
        await remoteService.loadLyrics(_remoteSong(privateQuery));

        final output = messages.join('\n');
        expect(output, contains('[Lyrics]'));
        expect(output, isNot(contains(audioFile.path)));
        expect(output, isNot(contains('private failure')));
        expect(output, isNot(contains(privateQuery)));
        expect(output, isNot(contains(server.address.address)));
      },
    );
  });
}

BrutalSong _localSong(String path, {String title = 'Song'}) => BrutalSong(
  id: 'file:$path',
  title: title,
  artist: 'Artist',
  album: 'Album',
  duration: const Duration(minutes: 3),
  uri: Uri.file(path).toString(),
  data: path,
  artworkId: 0,
  fileExtension: 'mp3',
);

BrutalSong _remoteSong(String title) => BrutalSong(
  id: 'remote:$title',
  title: title,
  artist: 'Artist',
  album: 'Album',
  duration: const Duration(minutes: 3),
  uri: 'https://example.com/$title.mp3',
  data: 'https://example.com/$title.mp3',
  artworkId: 0,
  fileExtension: 'mp3',
);

Uri _serverUri(HttpServer server) =>
    Uri(scheme: 'http', host: server.address.address, port: server.port);

void _listenSafely(
  HttpServer server,
  Future<void> Function(HttpRequest request) handler,
) {
  server.listen((request) {
    unawaited(
      handler(request).then<void>((_) {}, onError: (Object _, StackTrace _) {}),
    );
  });
}
