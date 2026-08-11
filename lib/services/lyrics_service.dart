// ignore_for_file: use_null_aware_elements

import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:isolate';
import 'dart:typed_data';

import 'package:audio_metadata_reader/audio_metadata_reader.dart';
import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;

import '../models/song_model.dart';

typedef EmbeddedLyricsReader = Future<String?> Function(String path);

@immutable
class LyricsWord {
  const LyricsWord({
    required this.text,
    required this.start,
    this.end,
  });

  final String text;
  final Duration start;
  final Duration? end;
}

@immutable
class LyricsLine {
  const LyricsLine({
    required this.text,
    this.start,
    this.words = const [],
  });

  final String text;
  final Duration? start;
  final List<LyricsWord> words;

  bool get hasWordSync => words.isNotEmpty;
}

@immutable
class LyricsDocument {
  LyricsDocument({
    required List<LyricsLine> lines,
    required this.source,
    required this.isSynced,
    this.isInstrumental = false,
  }) : lines = List<LyricsLine>.unmodifiable(lines);

  static const int maxInputCharacters = 1024 * 1024;
  static const int maxInputLines = 10000;
  static const int maxParsedLines = 20000;
  static const int _maxLineCharacters = 16 * 1024;
  static const int _maxTimeTagsPerLine = 64;

  final List<LyricsLine> lines;
  final String source;
  final bool isSynced;
  final bool isInstrumental;

  static final RegExp _timeTagPattern = RegExp(
    r'\[(\d{1,2}):(\d{2})(?:[.:](\d{1,3}))?\]',
  );
  static final RegExp _wordTagPattern = RegExp(
    r'<(\d{1,2}):(\d{2})(?:[.:](\d{1,3}))?>',
  );
  static final RegExp _metadataTagPattern = RegExp(
    r'^\[(?:ar|ti|al|by|offset|re|ve|la|length):.*\]$',
    caseSensitive: false,
  );
  static final RegExp _offsetTagPattern = RegExp(
    r'^\[offset:([+-]?\d+)\]$',
    caseSensitive: false,
    multiLine: true,
  );

  static LyricsDocument? fromRawText(String raw, {required String source}) {
    if (raw.length > maxInputCharacters) return null;
    final normalized = raw.replaceAll('\r\n', '\n').replaceAll('\r', '\n');
    final synced = <LyricsLine>[];
    final plain = <LyricsLine>[];
    var offsetMilliseconds = 0;
    for (final match in _offsetTagPattern.allMatches(normalized)) {
      offsetMilliseconds = int.tryParse(match.group(1) ?? '') ?? 0;
    }

    var inputLineCount = 0;
    for (final rawLine in LineSplitter.split(normalized)) {
      inputLineCount++;
      if (inputLineCount > maxInputLines ||
          rawLine.length > _maxLineCharacters) {
        return null;
      }
      final line = rawLine.replaceFirst('\uFEFF', '').trim();
      if (line.isEmpty || _metadataTagPattern.hasMatch(line)) {
        continue;
      }

      final matches = <RegExpMatch>[];
      for (final match in _timeTagPattern.allMatches(line)) {
        if (matches.length == _maxTimeTagsPerLine) return null;
        matches.add(match);
      }
      if (matches.isNotEmpty) {
        final lineWithoutTimeTags = line.replaceAll(_timeTagPattern, '').trim();
        if (lineWithoutTimeTags.isEmpty) continue;

        // Parse word-by-word timing tags (<mm:ss.xx>) if available
        final parsedWords = _parseWordTags(lineWithoutTimeTags, offsetMilliseconds);
        final cleanText = lineWithoutTimeTags.replaceAll(_wordTagPattern, '').replaceAll(RegExp(r'\s+'), ' ').trim();
        if (cleanText.isEmpty) continue;

        for (final match in matches) {
          if (synced.length == maxParsedLines) return null;
          synced.add(
            LyricsLine(
              text: cleanText,
              start: _durationFromMatch(match, offsetMilliseconds),
              words: parsedWords,
            ),
          );
        }
        continue;
      }

      if (plain.length == maxParsedLines) return null;
      plain.add(LyricsLine(text: line));
    }

    if (synced.isNotEmpty) {
      synced.sort((a, b) {
        final left = a.start?.inMilliseconds ?? 0;
        final right = b.start?.inMilliseconds ?? 0;
        return left.compareTo(right);
      });
      final wordSynced = _ensureWordSync(synced);
      return LyricsDocument(lines: wordSynced, source: source, isSynced: true);
    }

    if (plain.isNotEmpty) {
      return LyricsDocument(lines: plain, source: source, isSynced: false);
    }

    return null;
  }

  static List<LyricsWord> _parseWordTags(String rawText, int offsetMs) {
    final matches = _wordTagPattern.allMatches(rawText).toList();
    if (matches.isEmpty) return const [];

    final words = <LyricsWord>[];
    for (var i = 0; i < matches.length; i++) {
      final match = matches[i];
      final wordStart = _durationFromMatch(match, offsetMs);
      final nextStart = i + 1 < matches.length
          ? _durationFromMatch(matches[i + 1], offsetMs)
          : null;

      final textStart = match.end;
      final textEnd = i + 1 < matches.length ? matches[i + 1].start : rawText.length;
      final wordText = rawText.substring(textStart, textEnd).trim();

      if (wordText.isNotEmpty) {
        words.add(
          LyricsWord(
            text: wordText,
            start: wordStart,
            end: nextStart ?? (wordStart + const Duration(milliseconds: 600)),
          ),
        );
      }
    }
    return words;
  }

  static List<LyricsLine> _ensureWordSync(List<LyricsLine> syncedLines) {
    final result = <LyricsLine>[];
    for (var i = 0; i < syncedLines.length; i++) {
      final current = syncedLines[i];
      if (current.start == null) {
        result.add(current);
        continue;
      }

      if (current.hasWordSync) {
        result.add(current);
        continue;
      }

      final lineStart = current.start!;
      final nextStart = i + 1 < syncedLines.length ? syncedLines[i + 1].start : null;
      final lineEnd = (nextStart != null && nextStart > lineStart)
          ? nextStart
          : lineStart + const Duration(milliseconds: 4000);

      final totalDurationMs = (lineEnd.inMilliseconds - lineStart.inMilliseconds).clamp(500, 10000);
      final rawWords = current.text.split(RegExp(r'\s+')).where((w) => w.isNotEmpty).toList();
      if (rawWords.isEmpty) {
        result.add(current);
        continue;
      }

      final totalChars = rawWords.fold<int>(0, (sum, w) => sum + w.length);
      final charDenominator = totalChars > 0 ? totalChars : 1;
      var accumChars = 0;
      final synthesizedWords = <LyricsWord>[];

      for (final wordStr in rawWords) {
        final startRatio = accumChars / charDenominator;
        accumChars += wordStr.length;
        final endRatio = accumChars / charDenominator;

        final wStartMs = lineStart.inMilliseconds + (totalDurationMs * startRatio).round();
        final wEndMs = lineStart.inMilliseconds + (totalDurationMs * endRatio).round();

        synthesizedWords.add(
          LyricsWord(
            text: wordStr,
            start: Duration(milliseconds: wStartMs),
            end: Duration(milliseconds: wEndMs),
          ),
        );
      }

      result.add(
        LyricsLine(
          text: current.text,
          start: current.start,
          words: synthesizedWords,
        ),
      );
    }
    return result;
  }

  static Duration _durationFromMatch(
    RegExpMatch match,
    int offsetMilliseconds,
  ) {
    final minutes = int.tryParse(match.group(1) ?? '') ?? 0;
    final seconds = int.tryParse(match.group(2) ?? '') ?? 0;
    final fractionRaw = match.group(3) ?? '';
    final milliseconds = switch (fractionRaw.length) {
      0 => 0,
      1 => (int.tryParse(fractionRaw) ?? 0) * 100,
      2 => (int.tryParse(fractionRaw) ?? 0) * 10,
      _ => int.tryParse(fractionRaw.substring(0, 3)) ?? 0,
    };
    final base = Duration(
      minutes: minutes,
      seconds: seconds,
      milliseconds: milliseconds,
    );
    final adjustedMilliseconds = base.inMilliseconds + offsetMilliseconds;
    return Duration(
      milliseconds: adjustedMilliseconds < 0 ? 0 : adjustedMilliseconds,
    );
  }
}

class LyricsService {
  LyricsService({
    http.Client? client,
    EmbeddedLyricsReader? embeddedLyricsReader,
    Uri? apiBaseUri,
    Duration requestTimeout = const Duration(seconds: 20),
  }) : _client = client ?? http.Client(),
       _embeddedLyricsReader =
           embeddedLyricsReader ?? _readEmbeddedLyricsOffMainIsolate,
       _apiBaseUri = apiBaseUri ?? Uri.https('lrclib.net', ''),
       _requestTimeout = requestTimeout;

  static const Duration _connectTimeout = Duration(seconds: 12);
  static const int maxHttpResponseBytes = 1024 * 1024;
  static const int maxSidecarBytes = 512 * 1024;

  final http.Client _client;
  final EmbeddedLyricsReader _embeddedLyricsReader;
  final Uri _apiBaseUri;
  final Duration _requestTimeout;

  static Future<String?> _readEmbeddedLyricsOffMainIsolate(String path) {
    if (kIsWeb) return Future.value(null);
    return Isolate.run(() => readMetadata(File(path), getImage: false).lyrics);
  }

  Future<LyricsDocument?> loadLyrics(BrutalSong song) async {
    final local = await _loadLocalLyrics(song);
    if (local != null) return local;
    return _loadRemoteLyrics(song);
  }

  Future<LyricsDocument?> _loadLocalLyrics(BrutalSong song) async {
    if (_isRemoteSong(song)) return null;

    final file = _resolveLocalFile(song);
    if (file == null || !await file.exists()) return null;

    final embedded = await _loadEmbeddedLyrics(file.path);
    if (embedded != null) {
      final document = LyricsDocument.fromRawText(
        embedded,
        source: 'Embedded lyrics',
      );
      if (document != null) return document;
    }

    final sidecar = await _loadSidecarLyrics(file);
    if (sidecar != null) {
      return LyricsDocument.fromRawText(sidecar, source: 'LRC sidecar');
    }

    return null;
  }

  Future<LyricsDocument?> _loadRemoteLyrics(BrutalSong song) async {
    final title = _cleanQueryValue(song.title);
    if (title == null) return null;

    final artist = _cleanQueryValue(song.artist);

    debugPrint('[Lyrics] Searching for: title="$title", artist="$artist"');

    // Query lyrics using Better Lyrics provider engine
    if (artist != null) {
      final directUri = Uri.https('lrclib.net', '/api/get', {
        'track_name': title,
        'artist_name': artist,
      });
      debugPrint('[Better Lyrics] Fetching direct lyrics from $directUri');
      final directData = await _getJson(directUri, allowNotFound: true);
      if (directData is Map<String, dynamic>) {
        final doc = _documentFromApi(directData, defaultSource: 'Better Lyrics');
        if (doc != null) {
          debugPrint('[Better Lyrics] Synced lyrics retrieved successfully');
          return doc;
        }
      }
    }

    final query = artist != null ? '$title $artist' : title;
    final searchUri = Uri.https('lrclib.net', '/api/search', {
      'q': query,
    });
    debugPrint('[Better Lyrics] Searching lyrics via $searchUri');
    final searchData = await _getJson(searchUri, allowNotFound: true);
    if (searchData is List && searchData.isNotEmpty) {
      for (final item in searchData) {
        if (item is Map<String, dynamic> &&
            item['syncedLyrics'] != null &&
            item['syncedLyrics'].toString().trim().isNotEmpty) {
          final doc = _documentFromApi(item, defaultSource: 'Better Lyrics');
          if (doc != null) {
            debugPrint('[Better Lyrics] Synced lyrics found in search');
            return doc;
          }
        }
      }
      for (final item in searchData) {
        if (item is Map<String, dynamic>) {
          final doc = _documentFromApi(item, defaultSource: 'Better Lyrics');
          if (doc != null) {
            debugPrint('[Better Lyrics] Plain lyrics found in search');
            return doc;
          }
        }
      }
    }

    debugPrint('[Lyrics] No lyrics found for "$title"');
    return null;
  }

  Future<String?> _loadEmbeddedLyrics(String path) async {
    try {
      return _cleanLyrics(await _embeddedLyricsReader(path));
    } catch (error) {
      _debugLogFailure('Embedded lyrics read', error);
      return null;
    }
  }

  Future<String?> _loadSidecarLyrics(File audioFile) async {
    final dotIndex = audioFile.path.lastIndexOf('.');
    final basePath = dotIndex <= 0
        ? audioFile.path
        : audioFile.path.substring(0, dotIndex);
    final candidates = [File('$basePath.lrc'), File('$basePath.txt')];

    for (final file in candidates) {
      try {
        if (!await file.exists()) continue;
        final content = await _readBoundedSidecar(file);
        final lyrics = _cleanLyrics(content);
        if (lyrics != null) return lyrics;
      } catch (error) {
        _debugLogFailure('Sidecar lyrics read', error);
        continue;
      }
    }

    return null;
  }

  LyricsDocument? _documentFromApi(
    Map<String, dynamic> json, {
    String defaultSource = 'Better Lyrics',
  }) {
    if (json['instrumental'] == true) {
      return LyricsDocument(
        lines: const [LyricsLine(text: 'Instrumental track')],
        source: defaultSource,
        isSynced: false,
        isInstrumental: true,
      );
    }

    final synced = _cleanLyrics(
      json['syncedLyrics'] ?? json['lyrics'] ?? json['content'] ?? json['lrc'],
    );
    if (synced != null) {
      final document = LyricsDocument.fromRawText(
        synced,
        source: defaultSource,
      );
      if (document != null) return document;
    }

    final plain = _cleanLyrics(
      json['plainLyrics'] ?? json['text'] ?? json['subtitle'],
    );
    if (plain == null) return null;
    return LyricsDocument.fromRawText(plain, source: defaultSource);
  }

  Future<dynamic> _getJson(Uri uri, {bool allowNotFound = false}) async {
    try {
      final response = await _client.get(
        uri,
        headers: {
          'Accept': 'application/json',
          'User-Agent': 'Brutal Beats/1.0 (https://github.com/brutal-beats)',
          'Lrclib-Client': 'Brutal Beats/1.0',
        },
      ).timeout(_requestTimeout);

      debugPrint('[Lyrics] HTTP ${response.statusCode} for $uri');

      if (allowNotFound && response.statusCode == 404) {
        return null;
      }
      if (response.statusCode < 200 || response.statusCode >= 300) {
        throw FormatException('HTTP ${response.statusCode} for $uri');
      }
      if (response.bodyBytes.length > maxHttpResponseBytes) {
        throw const FormatException('Lyrics response exceeds the size limit.');
      }

      return jsonDecode(utf8.decode(response.bodyBytes));
    } on TimeoutException catch (error) {
      _debugLogFailure('Lyrics request', error);
      return null;
    } catch (error) {
      _debugLogFailure('Lyrics request', error);
      return null;
    }
  }

  Uri _apiUri(String path, Map<String, String> queryParameters) {
    return _apiBaseUri.replace(path: path, queryParameters: queryParameters);
  }

  Future<String> _readBoundedSidecar(File file) async {
    if (await file.length() > maxSidecarBytes) {
      throw const FormatException('Sidecar lyrics exceed the size limit.');
    }
    final bytes = await _readBoundedBytes(
      file.openRead(),
      maxBytes: maxSidecarBytes,
    );
    return utf8.decode(bytes);
  }

  Future<List<int>> _readBoundedBytes(
    Stream<List<int>> stream, {
    required int maxBytes,
  }) {
    final completer = Completer<List<int>>();
    final bytes = BytesBuilder(copy: false);
    StreamSubscription<List<int>>? subscription;

    void fail(Object error, StackTrace stackTrace) {
      if (completer.isCompleted) return;
      unawaited(subscription?.cancel());
      completer.completeError(error, stackTrace);
    }

    final timer = Timer(_requestTimeout, () {
      fail(
        TimeoutException('Lyrics read timed out.', _requestTimeout),
        StackTrace.current,
      );
    });
    subscription = stream.listen(
      (chunk) {
        if (completer.isCompleted) return;
        if (bytes.length + chunk.length > maxBytes) {
          fail(
            const FormatException('Lyrics payload exceeds the size limit.'),
            StackTrace.current,
          );
          return;
        }
        bytes.add(chunk);
      },
      onError: (Object error, StackTrace stackTrace) {
        fail(error, stackTrace);
      },
      onDone: () {
        if (!completer.isCompleted) completer.complete(bytes.takeBytes());
      },
      cancelOnError: true,
    );
    return completer.future.whenComplete(timer.cancel);
  }

  void _debugLogFailure(String operation, Object error) {
    if (!kDebugMode) return;
    debugPrint('[Lyrics] $operation failed (${error.runtimeType}).');
  }

  String? _cleanLyrics(Object? value) {
    final rawText = (value ?? '').toString();
    if (rawText.length > LyricsDocument.maxInputCharacters) return null;
    final text = rawText.trim();
    if (text.isEmpty || text.toLowerCase() == 'null') {
      return null;
    }
    return text;
  }

  String? _cleanQueryValue(String value) {
    final text = value.trim();
    if (text.isEmpty) return null;
    if (text.toLowerCase() == 'unknown artist') return null;
    if (text.toLowerCase() == 'loose singles') return null;
    return text;
  }

  bool _isRemoteSong(BrutalSong song) {
    return song.data.startsWith('http://') ||
        song.data.startsWith('https://') ||
        song.uri.startsWith('http://') ||
        song.uri.startsWith('https://');
  }

  File? _resolveLocalFile(BrutalSong song) {
    final directPath = song.data.trim();
    if (directPath.isNotEmpty &&
        !directPath.contains('://') &&
        !directPath.startsWith('content:')) {
      return File(directPath);
    }

    final uri = Uri.tryParse(song.uri.trim());
    if (uri == null ||
        uri.scheme.toLowerCase() != 'file' ||
        uri.host.isNotEmpty ||
        uri.userInfo.isNotEmpty ||
        uri.hasPort ||
        uri.hasQuery ||
        uri.hasFragment) {
      return null;
    }
    try {
      return File(uri.toFilePath());
    } on FormatException {
      return null;
    } on UnsupportedError {
      return null;
    }
  }

  void close() {
    _client.close();
  }
}
