// ignore_for_file: use_null_aware_elements

import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter_audio_tagger/flutter_audio_tagger.dart';
import 'package:flutter_audio_tagger/tag.dart';

import '../models/song_model.dart';

@immutable
class LyricsLine {
  const LyricsLine({required this.text, this.start});

  final String text;
  final Duration? start;
}

@immutable
class LyricsDocument {
  const LyricsDocument({
    required this.lines,
    required this.source,
    required this.isSynced,
    this.isInstrumental = false,
  });

  final List<LyricsLine> lines;
  final String source;
  final bool isSynced;
  final bool isInstrumental;

  static final RegExp _timeTagPattern = RegExp(
    r'\[(\d{1,2}):(\d{2})(?:[.:](\d{1,3}))?\]',
  );
  static final RegExp _metadataTagPattern = RegExp(
    r'^\[(?:ar|ti|al|by|offset|re|ve|la|length):.*\]$',
    caseSensitive: false,
  );

  static LyricsDocument? fromRawText(String raw, {required String source}) {
    final normalized = raw.replaceAll('\r\n', '\n').replaceAll('\r', '\n');
    final synced = <LyricsLine>[];
    final plain = <LyricsLine>[];

    for (final rawLine in normalized.split('\n')) {
      final line = rawLine.replaceFirst('\uFEFF', '').trim();
      if (line.isEmpty || _metadataTagPattern.hasMatch(line)) {
        continue;
      }

      final matches = _timeTagPattern.allMatches(line).toList();
      if (matches.isNotEmpty) {
        final text = line.replaceAll(_timeTagPattern, '').trim();
        if (text.isEmpty) continue;
        for (final match in matches) {
          synced.add(LyricsLine(text: text, start: _durationFromMatch(match)));
        }
        continue;
      }

      plain.add(LyricsLine(text: line));
    }

    if (synced.isNotEmpty) {
      synced.sort((a, b) {
        final left = a.start?.inMilliseconds ?? 0;
        final right = b.start?.inMilliseconds ?? 0;
        return left.compareTo(right);
      });
      return LyricsDocument(lines: synced, source: source, isSynced: true);
    }

    if (plain.isNotEmpty) {
      return LyricsDocument(lines: plain, source: source, isSynced: false);
    }

    return null;
  }

  static Duration _durationFromMatch(RegExpMatch match) {
    final minutes = int.tryParse(match.group(1) ?? '') ?? 0;
    final seconds = int.tryParse(match.group(2) ?? '') ?? 0;
    final fractionRaw = match.group(3) ?? '';
    final milliseconds = switch (fractionRaw.length) {
      0 => 0,
      1 => (int.tryParse(fractionRaw) ?? 0) * 100,
      2 => (int.tryParse(fractionRaw) ?? 0) * 10,
      _ => int.tryParse(fractionRaw.substring(0, 3)) ?? 0,
    };
    return Duration(
      minutes: minutes,
      seconds: seconds,
      milliseconds: milliseconds,
    );
  }
}

class LyricsService {
  LyricsService({HttpClient? client, FlutterAudioTagger? audioTagger})
    : _client = client ?? HttpClient(),
      _audioTagger = audioTagger ?? FlutterAudioTagger() {
    _client.connectionTimeout = _connectTimeout;
  }

  static const Duration _connectTimeout = Duration(seconds: 12);
  static const Duration _requestTimeout = Duration(seconds: 20);

  final HttpClient _client;
  final FlutterAudioTagger _audioTagger;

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
      return LyricsDocument.fromRawText(embedded, source: 'Embedded lyrics');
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
    final album = _cleanQueryValue(song.album);
    final exactParams = <String, String>{
      'track_name': title,
      if (artist case final artist?) 'artist_name': artist,
      if (album case final album?) 'album_name': album,
      if (song.duration.inSeconds > 0)
        'duration': song.duration.inSeconds.toString(),
    };

    final exact = await _getJson(
      Uri.https('lrclib.net', '/api/get', exactParams),
      allowNotFound: true,
    );
    if (exact is Map<String, dynamic>) {
      final document = _documentFromApi(exact);
      if (document != null) return document;
    }

    final searchParams = <String, String>{
      'track_name': title,
      if (artist case final artist?) 'artist_name': artist,
      if (album case final album?) 'album_name': album,
    };
    final search = await _getJson(
      Uri.https('lrclib.net', '/api/search', searchParams),
      allowNotFound: true,
    );
    if (search is! List) return null;

    for (final item in search.whereType<Map>()) {
      final document = _documentFromApi(Map<String, dynamic>.from(item));
      if (document != null) return document;
    }

    return null;
  }

  Future<String?> _loadEmbeddedLyrics(String path) async {
    try {
      final Tag? tag = await _audioTagger.getAllTags(path);
      return _cleanLyrics(tag?.lyrics);
    } catch (error) {
      debugPrint('[Lyrics] Embedded lyrics failed for $path: $error');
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
        final content = await file.readAsString();
        final lyrics = _cleanLyrics(content);
        if (lyrics != null) return lyrics;
      } catch (_) {
        continue;
      }
    }

    return null;
  }

  LyricsDocument? _documentFromApi(Map<String, dynamic> json) {
    if (json['instrumental'] == true) {
      return const LyricsDocument(
        lines: [LyricsLine(text: 'Instrumental track')],
        source: 'LRCLIB',
        isSynced: false,
        isInstrumental: true,
      );
    }

    final synced = _cleanLyrics(json['syncedLyrics']);
    if (synced != null) {
      final document = LyricsDocument.fromRawText(synced, source: 'LRCLIB');
      if (document != null) return document;
    }

    final plain = _cleanLyrics(json['plainLyrics'] ?? json['lyrics']);
    if (plain == null) return null;
    return LyricsDocument.fromRawText(plain, source: 'LRCLIB');
  }

  Future<dynamic> _getJson(Uri uri, {bool allowNotFound = false}) async {
    try {
      final request = await _client.getUrl(uri).timeout(_connectTimeout);
      request.headers
        ..set(HttpHeaders.acceptHeader, 'application/json')
        ..set(HttpHeaders.userAgentHeader, 'Brutal Beats/1.0 (lyrics lookup)');

      final response = await request.close().timeout(_requestTimeout);
      final body = await response
          .transform(utf8.decoder)
          .join()
          .timeout(_requestTimeout);

      if (allowNotFound && response.statusCode == HttpStatus.notFound) {
        return null;
      }
      if (response.statusCode < 200 || response.statusCode >= 300) {
        throw HttpException('HTTP ${response.statusCode}', uri: uri);
      }

      return jsonDecode(body);
    } catch (error) {
      debugPrint('[Lyrics] Request failed for $uri: $error');
      return null;
    }
  }

  String? _cleanLyrics(Object? value) {
    final text = (value ?? '').toString().trim();
    if (text.isEmpty || text.toLowerCase() == 'null') return null;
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

    final uri = Uri.tryParse(song.uri);
    if (uri == null || uri.scheme != 'file') return null;
    return File(uri.toFilePath());
  }

  void close() {
    _client.close(force: true);
  }
}
