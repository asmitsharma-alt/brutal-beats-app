import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';

import '../models/song_model.dart';

/// Service that talks to the open-source JioSaavn REST API
/// (https://github.com/sumitkolhe/jiosaavn-api).
///
/// Multiple public instances are tried in order as fallbacks for search/detail
/// calls. For API-driven recommendations, this service also talks directly to
/// JioSaavn's internal `api.php` endpoints.
class JioSaavnService {
  JioSaavnService({HttpClient? client}) : _client = client ?? HttpClient() {
    _client.connectionTimeout = _connectTimeout;
  }

  /// Each instance entry is a base URL + the path prefix used by that
  /// particular deployment (some use `/api/`, some use `/`).
  static const _instances = [
    // Confirmed working on device (no /api/ prefix).
    _Instance('https://jiosaavn-api-privatecvc2.vercel.app', ''),
    // saavn.dev uses /api/ prefix but may be DNS-blocked.
    _Instance('https://saavn.dev', '/api'),
  ];

  static const _connectTimeout = Duration(seconds: 12);
  static const _requestTimeout = Duration(seconds: 20);
  static const _internalApiBase = 'https://www.jiosaavn.com/api.php';

  final HttpClient _client;

  // ─────────────────────── Public API ───────────────────────

  /// Search songs. Returns a list with stream URLs already resolved.
  Future<List<BrutalSong>> searchSongs(String query) async {
    final cleanQuery = query.trim();
    if (cleanQuery.isEmpty) return const [];

    Object? lastError;

    for (final instance in _instances) {
      try {
        final url =
            '${instance.base}${instance.prefix}'
            '/search/songs?query=${Uri.encodeQueryComponent(cleanQuery)}'
            '&limit=20&page=1';
        debugPrint('[JioSaavn] Trying search: $url');

        final decoded = await _getJson(url);
        final results = _parseSearchResults(decoded);

        debugPrint(
          '[JioSaavn] Got ${results.length} results from ${instance.base}',
        );
        if (results.isNotEmpty) return results;
      } catch (error) {
        debugPrint('[JioSaavn] Failed ${instance.base}: $error');
        lastError = error;
      }
    }

    if (lastError != null) throw lastError;
    return const [];
  }

  /// Fetch full song details by JioSaavn song ID.
  Future<BrutalSong?> fetchSongById(String songId) async {
    final cleanId = songId.replaceFirst('js:', '');
    if (cleanId.isEmpty) return null;

    for (final instance in _instances) {
      try {
        final url = '${instance.base}${instance.prefix}/songs?id=$cleanId';
        debugPrint('[JioSaavn] Fetching song: $url');

        final decoded = await _getJson(url);
        final data = _extractData(decoded);

        if (data is List && data.isNotEmpty && data.first is Map) {
          return _songFromApi(Map<String, dynamic>.from(data.first as Map));
        }
        if (data is Map<String, dynamic>) {
          return _songFromApi(data);
        }
      } catch (error) {
        debugPrint('[JioSaavn] Song fetch failed ${instance.base}: $error');
      }
    }
    return null;
  }

  /// Fetch API-driven song suggestions for a given track. This mirrors the
  /// "radio"/"up next" behavior used by JioSaavn's own station APIs.
  Future<List<BrutalSong>> fetchSongSuggestions(
    String songId, {
    int limit = 10,
  }) async {
    final cleanId = songId.replaceFirst('js:', '').trim();
    if (cleanId.isEmpty) return const [];

    try {
      final stationDecoded = await _getInternalApiJson(
        endpoint: 'webradio.createEntityStation',
        context: 'android',
        params: {
          'entity_id': jsonEncode([cleanId]),
          'entity_type': 'queue',
        },
      );
      final stationId = _text(stationDecoded['stationid']);
      if (stationId.isEmpty) return const [];

      final suggestionsDecoded = await _getInternalApiJson(
        endpoint: 'webradio.getSong',
        context: 'android',
        params: {'stationid': stationId, 'k': limit.toString()},
      );

      if (suggestionsDecoded is! Map) return const [];
      final ids = <String>[];

      for (final entry in suggestionsDecoded.entries) {
        if (entry.key == 'stationid') continue;
        final value = entry.value;
        if (value is! Map) continue;
        final song = value['song'];
        if (song is! Map) continue;
        final id = _text(song['id']);
        if (id.isEmpty || ids.contains(id)) continue;
        ids.add(id);
      }

      return _fetchSongsByIds(ids.take(limit).toList());
    } catch (error) {
      debugPrint('[JioSaavn] Suggestions failed for $cleanId: $error');
      return const [];
    }
  }

  // ──────────────────── HTTP Transport ────────────────────

  Future<dynamic> _getJson(String url) async {
    final uri = Uri.parse(url);
    final request = await _client.getUrl(uri).timeout(_connectTimeout);
    request.headers
      ..set(HttpHeaders.acceptHeader, 'application/json')
      ..set(
        HttpHeaders.userAgentHeader,
        'Mozilla/5.0 (Linux; Android 13) AppleWebKit/537.36 '
        '(KHTML, like Gecko) Chrome/131.0.0.0 Mobile Safari/537.36',
      );

    final response = await request.close().timeout(_requestTimeout);
    final body = await response
        .transform(utf8.decoder)
        .join()
        .timeout(_requestTimeout);

    if (response.statusCode < 200 || response.statusCode >= 300) {
      throw HttpException('HTTP ${response.statusCode}', uri: uri);
    }

    return jsonDecode(body);
  }

  Future<dynamic> _getInternalApiJson({
    required String endpoint,
    required Map<String, String> params,
    String context = 'web6dot0',
  }) {
    final uri = Uri.parse(_internalApiBase).replace(
      queryParameters: {
        '__call': endpoint,
        '_format': 'json',
        '_marker': '0',
        'api_version': '4',
        'ctx': context,
        ...params,
      },
    );
    return _getJson(uri.toString());
  }

  Future<List<BrutalSong>> _fetchSongsByIds(List<String> ids) async {
    if (ids.isEmpty) return const [];
    final joinedIds = ids.join(',');

    for (final instance in _instances) {
      try {
        final url =
            '${instance.base}${instance.prefix}/songs'
            '?id=${Uri.encodeQueryComponent(joinedIds)}';
        final decoded = await _getJson(url);
        final data = _extractData(decoded);
        final results = data is List
            ? data
                  .whereType<Map>()
                  .map((item) => _songFromApi(Map<String, dynamic>.from(item)))
                  .where((song) => song.data.isNotEmpty)
                  .toList()
            : const <BrutalSong>[];

        if (results.isEmpty) continue;

        final byId = {for (final song in results) song.id: song};
        return [
          for (final id in ids)
            if (byId['js:$id'] != null) byId['js:$id']!,
        ];
      } catch (error) {
        debugPrint(
          '[JioSaavn] Multi-song fetch failed ${instance.base}: $error',
        );
      }
    }

    return const [];
  }

  // ──────────────────── Data Parsing ─────────────────────

  List<BrutalSong> _parseSearchResults(dynamic decoded) {
    final data = _extractData(decoded);
    final results = data is Map && data['results'] is List
        ? data['results'] as List<dynamic>
        : data is List
        ? data
        : const <dynamic>[];

    return results
        .whereType<Map>()
        .map((item) => _songFromApi(Map<String, dynamic>.from(item)))
        .where((song) => song.data.isNotEmpty)
        .toList();
  }

  dynamic _extractData(dynamic decoded) {
    if (decoded is Map<String, dynamic>) {
      return decoded['data'] ?? decoded;
    }
    return decoded;
  }

  BrutalSong _songFromApi(Map<String, dynamic> item) {
    final title = _text(item['name'] ?? item['title'] ?? item['song']);
    final songId = _text(item['id']);
    final artist = _bestArtist(item);
    final album = _bestAlbum(item);
    final durationStr = _text(item['duration']);
    final imageUrl = _bestImage(item);
    final streamUrl = _bestDownloadUrl(item);

    return BrutalSong.fromJioSaavn({
      'id': songId,
      'title': title,
      'primary_artists': artist,
      'album': album,
      'duration': durationStr,
      'media_url': streamUrl,
      'image': imageUrl,
    });
  }

  /// Pick the highest quality download URL.
  ///
  /// API response format:
  /// ```json
  /// "downloadUrl": [
  ///   { "quality": "12kbps", "link": "https://..." },
  ///   { "quality": "320kbps", "link": "https://..." }
  /// ]
  /// ```
  String _bestDownloadUrl(Map<String, dynamic> item) {
    final downloadUrl = item['downloadUrl'] ?? item['download_url'];

    if (downloadUrl is List) {
      final urls = downloadUrl
          .whereType<Map>()
          .map((entry) => _text(entry['link'] ?? entry['url']))
          .where((url) => url.isNotEmpty)
          .toList();
      if (urls.isNotEmpty) return _preferHttps(urls.last);
    }

    if (downloadUrl is String && downloadUrl.isNotEmpty) {
      return _preferHttps(downloadUrl);
    }

    // Fallback fields.
    final fallback = _text(
      item['media_url'] ?? item['media_preview_url'] ?? item['url'],
    );
    return _preferHttps(fallback);
  }

  String _bestArtist(Map<String, dynamic> item) {
    final primaryArtists = item['primaryArtists'];
    if (primaryArtists is String && primaryArtists.trim().isNotEmpty) {
      return _cleanHtml(primaryArtists);
    }
    if (primaryArtists is List) {
      final names = primaryArtists
          .whereType<Map>()
          .map((a) => _text(a['name']))
          .where((n) => n.isNotEmpty)
          .join(', ');
      if (names.isNotEmpty) return names;
    }

    final direct = _text(
      item['primary_artists'] ?? item['singers'] ?? item['subtitle'],
    );
    return direct.isEmpty ? 'Unknown Artist' : _cleanHtml(direct);
  }

  String _bestAlbum(Map<String, dynamic> item) {
    final album = item['album'];
    if (album is Map) {
      final name = _text(album['name']);
      if (name.isNotEmpty) return _cleanHtml(name);
    }
    final plain = _text(album ?? item['album_name']);
    return plain.isEmpty ? 'JioSaavn' : _cleanHtml(plain);
  }

  String _bestImage(Map<String, dynamic> item) {
    final image = item['image'];
    if (image is List) {
      final urls = image
          .whereType<Map>()
          .map((entry) => _text(entry['link'] ?? entry['url']))
          .where((url) => url.isNotEmpty)
          .toList();
      if (urls.isNotEmpty) return _preferHttps(urls.last);
    }
    if (image is String) {
      return _preferHttps(
        image.replaceAll('150x150', '500x500').replaceAll('50x50', '500x500'),
      );
    }
    return '';
  }

  // ──────────────────── Helpers ──────────────────────────

  String _text(Object? value) => (value ?? '').toString().trim();

  String _cleanHtml(String value) {
    return value.replaceAll('&amp;', '&').replaceAll('&quot;', '"').trim();
  }

  String _preferHttps(String url) {
    if (url.isEmpty) return url;
    return url.startsWith('http://')
        ? url.replaceFirst('http://', 'https://')
        : url;
  }

  void close() {
    _client.close(force: true);
  }
}

/// A JioSaavn API instance with its base URL and path prefix.
class _Instance {
  const _Instance(this.base, this.prefix);
  final String base;
  final String prefix;
}
