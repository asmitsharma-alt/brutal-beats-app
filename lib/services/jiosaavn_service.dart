import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;

import '../models/song_model.dart';

/// Service that talks to public JioSaavn-compatible REST API instances.
///
/// Multiple public instances are tried in order as fallbacks for search/detail
/// calls. For API-driven recommendations, this service also talks directly to
/// JioSaavn's internal `api.php` endpoints.
class JioSaavnService {
  JioSaavnService({
    http.Client? client,
    List<({String base, String prefix})>? instances,
    Duration searchDeadline = const Duration(seconds: 20),
  }) : _client = client ?? http.Client(),
       _searchDeadline = searchDeadline,
       _instances = instances == null
           ? _defaultInstances
           : [
               for (final instance in instances)
                 _Instance(instance.base, instance.prefix),
             ];

  /// Each instance entry is a base URL + the path prefix used by that
  /// particular API shape.
  static const _defaultInstances = [
    _Instance('https://jiosaavn-api-ten-beryl.vercel.app', '/api'),
    _Instance('https://saavn.dev', '/api'),
  ];

  static const _connectTimeout = Duration(seconds: 8);
  static const _requestDeadline = Duration(seconds: 15);
  static const _maxResponseBytes = 2 * 1024 * 1024;
  static const _internalApiBase = 'https://www.jiosaavn.com/api.php';

  final http.Client _client;
  final List<_Instance> _instances;
  final Duration _searchDeadline;
  _SearchCancellation? _activeSearch;

  // ─────────────────────── Public API ───────────────────────

  /// Search songs. Returns a list with stream URLs already resolved.
  Future<List<BrutalSong>> searchSongs(String query) async {
    final cleanQuery = query.trim();
    if (cleanQuery.isEmpty) return const [];
    cancelActiveSearch();
    final cancellation = _SearchCancellation();
    _activeSearch = cancellation;
    final deadline = _OperationDeadline(_searchDeadline);

    try {
      Object? lastError;
      var reachedSearchEndpoint = false;

      for (final instance in _instances) {
        cancellation.throwIfCancelled();
        deadline.throwIfExpired();
        try {
          final url =
              '${instance.base}${instance.prefix}'
              '/search/songs?query=${Uri.encodeQueryComponent(cleanQuery)}'
              '&limit=20&page=1';
          _debugLog('[JioSaavn] Trying search: $url');

          final decoded = await _getJson(
            url,
            deadline: deadline,
            cancellation: cancellation,
          );
          final results = _parseSearchResults(decoded);
          reachedSearchEndpoint = true;

          _debugLog(
            '[JioSaavn] Got ${results.length} results from ${instance.base}',
          );
          if (results.isNotEmpty) return results;
        } catch (error) {
          cancellation.throwIfCancelled();
          if (error is _SearchCancelledException) rethrow;
          _debugLog('[JioSaavn] Failed ${instance.base}: $error');
          lastError = error;
          if (deadline.isExpired) rethrow;
        }
      }

      // Upstream song search frequently returns empty even for valid queries.
      // Album search still works, and album details include full song objects
      // with stream URLs — expand the top matching albums into their songs.
      cancellation.throwIfCancelled();
      deadline.throwIfExpired();
      final albumSongs = await _searchViaAlbums(
        cleanQuery,
        deadline,
        cancellation,
      );
      if (albumSongs.isNotEmpty) return albumSongs;

      if (lastError != null && !reachedSearchEndpoint) throw lastError;
      return const [];
    } finally {
      if (identical(_activeSearch, cancellation)) _activeSearch = null;
    }
  }

  Future<List<BrutalSong>> _searchViaAlbums(
    String query,
    _OperationDeadline deadline,
    _SearchCancellation cancellation,
  ) async {
    for (final instance in _instances) {
      cancellation.throwIfCancelled();
      deadline.throwIfExpired();
      try {
        final url =
            '${instance.base}${instance.prefix}'
            '/search/albums?query=${Uri.encodeQueryComponent(query)}'
            '&limit=5&page=1';
        _debugLog('[JioSaavn] Album fallback search: $url');

        final decoded = await _getJson(
          url,
          deadline: deadline,
          cancellation: cancellation,
        );
        final data = _extractData(decoded);
        final albums = data is Map && data['results'] is List
            ? (data['results'] as List)
                  .whereType<Map<Object?, Object?>>()
                  .toList()
            : const <Map<Object?, Object?>>[];
        if (albums.isEmpty) continue;

        final albumIds = albums
            .map((album) => _text(album['id']))
            .where((id) => id.isNotEmpty)
            .take(3)
            .toList();

        final songLists = await Future.wait(
          albumIds.map(
            (id) => _fetchAlbumSongs(instance, id, deadline, cancellation),
          ),
        );

        final songs = <BrutalSong>[];
        final seenIds = <String>{};
        for (final list in songLists) {
          for (final song in list) {
            if (seenIds.add(song.id)) songs.add(song);
          }
        }

        _debugLog(
          '[JioSaavn] Album fallback produced ${songs.length} songs '
          'from ${instance.base}',
        );
        if (songs.isNotEmpty) return songs.take(20).toList();
      } catch (error) {
        cancellation.throwIfCancelled();
        if (error is _SearchCancelledException) rethrow;
        _debugLog('[JioSaavn] Album fallback failed ${instance.base}: $error');
        if (deadline.isExpired) rethrow;
      }
    }
    return const [];
  }

  Future<List<BrutalSong>> _fetchAlbumSongs(
    _Instance instance,
    String albumId,
    _OperationDeadline deadline,
    _SearchCancellation cancellation,
  ) async {
    try {
      cancellation.throwIfCancelled();
      deadline.throwIfExpired();
      final url =
          '${instance.base}${instance.prefix}/albums'
          '?id=${Uri.encodeQueryComponent(albumId)}';
      final decoded = await _getJson(
        url,
        deadline: deadline,
        cancellation: cancellation,
      );
      final data = _extractData(decoded);
      final songs = data is Map && data['songs'] is List
          ? data['songs'] as List<dynamic>
          : const <dynamic>[];

      return songs
          .whereType<Map<Object?, Object?>>()
          .map((item) => _songFromApi(Map<String, dynamic>.from(item)))
          .where((song) => song.data.isNotEmpty)
          .toList();
    } catch (error) {
      cancellation.throwIfCancelled();
      if (error is _SearchCancelledException) rethrow;
      _debugLog('[JioSaavn] Album $albumId fetch failed: $error');
      if (deadline.isExpired) rethrow;
      return const [];
    }
  }

  /// Fetch full song details by JioSaavn song ID.
  Future<BrutalSong?> fetchSongById(String songId) async {
    final cleanId = songId.replaceFirst('js:', '');
    if (cleanId.isEmpty) return null;

    for (final instance in _instances) {
      try {
        final url =
            '${instance.base}${instance.prefix}/songs'
            '?ids=${Uri.encodeQueryComponent(cleanId)}';
        _debugLog('[JioSaavn] Fetching song: $url');

        final decoded = await _getJson(url);
        final data = _extractData(decoded);

        if (data is List) {
          for (final item in data.whereType<Map<Object?, Object?>>()) {
            final song = _songFromApi(Map<String, dynamic>.from(item));
            if (_isUsableDetail(song, cleanId)) return song;
          }
        }
        if (data is Map<String, dynamic>) {
          final song = _songFromApi(data);
          if (_isUsableDetail(song, cleanId)) return song;
        }
      } catch (error) {
        _debugLog('[JioSaavn] Song fetch failed ${instance.base}: $error');
      }
    }
    return null;
  }

  bool _isUsableDetail(BrutalSong song, String requestedId) =>
      song.id == 'js:$requestedId' && song.data.trim().isNotEmpty;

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
      _debugLog('[JioSaavn] Suggestions failed for $cleanId: $error');
      return const [];
    }
  }

  // ──────────────────── HTTP Transport ────────────────────

  Future<dynamic> _getJson(
    String url, {
    _OperationDeadline? deadline,
    _SearchCancellation? cancellation,
  }) async {
    final uri = Uri.parse(url);
    cancellation?.throwIfCancelled();
    deadline?.throwIfExpired();
    final operationTimeout = deadline == null
        ? _requestDeadline
        : deadline.remaining < _requestDeadline
        ? deadline.remaining
        : _requestDeadline;

    try {
      final response = await _client.get(
        uri,
        headers: {
          'Accept': 'application/json',
          'User-Agent':
              'Mozilla/5.0 (Linux; Android 13) AppleWebKit/537.36 '
              '(KHTML, like Gecko) Chrome/131.0.0.0 Mobile Safari/537.36',
        },
      ).timeout(operationTimeout);

      cancellation?.throwIfCancelled();

      if (response.statusCode < 200 || response.statusCode >= 300) {
        throw Exception('HTTP ${response.statusCode}');
      }
      if (response.bodyBytes.length > _maxResponseBytes) {
        throw Exception('Response body is too large');
      }

      return jsonDecode(utf8.decode(response.bodyBytes));
    } on TimeoutException {
      rethrow;
    }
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
            '?ids=${Uri.encodeQueryComponent(joinedIds)}';
        final decoded = await _getJson(url);
        final data = _extractData(decoded);
        final results = data is List
            ? data
                  .whereType<Map<Object?, Object?>>()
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
        _debugLog(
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
        .whereType<Map<Object?, Object?>>()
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
          .whereType<Map<Object?, Object?>>()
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
          .whereType<Map<Object?, Object?>>()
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
          .whereType<Map<Object?, Object?>>()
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
    var candidate = url.trim();
    if (candidate.startsWith('//')) candidate = 'https:$candidate';
    if (candidate.startsWith('http://')) {
      candidate = candidate.replaceFirst('http://', 'https://');
    }
    final uri = Uri.tryParse(candidate);
    return uri != null && uri.scheme == 'https' && uri.host.isNotEmpty
        ? candidate
        : '';
  }

  void _debugLog(String message) {
    if (kDebugMode) debugPrint(message);
  }

  void close() {
    cancelActiveSearch();
    _client.close();
  }

  /// Aborts the currently active user search without affecting song-detail or
  /// recommendation requests that share this service.
  void cancelActiveSearch() {
    _activeSearch?.cancel();
    _activeSearch = null;
  }
}

/// A JioSaavn API instance with its base URL and path prefix.
class _Instance {
  const _Instance(this.base, this.prefix);
  final String base;
  final String prefix;
}

class _OperationDeadline {
  _OperationDeadline(this.budget) : _stopwatch = Stopwatch()..start();

  final Duration budget;
  final Stopwatch _stopwatch;

  Duration get remaining {
    final value = budget - _stopwatch.elapsed;
    return value > Duration.zero ? value : Duration.zero;
  }

  bool get isExpired => remaining == Duration.zero;

  void throwIfExpired() {
    if (isExpired) {
      throw TimeoutException('JioSaavn search timed out', budget);
    }
  }
}

final class _SearchCancellation {
  bool _cancelled = false;

  void throwIfCancelled() {
    if (_cancelled) throw const _SearchCancelledException();
  }

  void cancel() {
    _cancelled = true;
  }
}

final class _SearchCancelledException implements Exception {
  const _SearchCancelledException();

  @override
  String toString() => 'JioSaavn search cancelled';
}
