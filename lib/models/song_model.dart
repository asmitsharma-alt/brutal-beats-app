import 'package:on_audio_query/on_audio_query.dart' as query;

class BrutalSong {
  const BrutalSong({
    required this.id,
    required this.title,
    required this.artist,
    required this.album,
    required this.duration,
    required this.uri,
    required this.data,
    required this.artworkId,
    required this.fileExtension,
    this.imageUrl = '',
    this.dateAdded,
  });

  factory BrutalSong.fromAudio(query.SongModel song) {
    final title = song.title.trim().isEmpty
        ? song.displayNameWOExt
        : song.title;
    return BrutalSong(
      id: song.id.toString(),
      title: title,
      artist: (song.artist == null || song.artist!.trim().isEmpty)
          ? 'Unknown Artist'
          : song.artist!.trim(),
      album: (song.album == null || song.album!.trim().isEmpty)
          ? 'Loose Singles'
          : song.album!.trim(),
      duration: Duration(milliseconds: song.duration ?? 0),
      uri: song.uri ?? '',
      data: song.data,
      artworkId: song.id,
      fileExtension: song.fileExtension.toLowerCase(),
      dateAdded: _dateAddedFromMediaStore(song.dateAdded),
    );
  }

  factory BrutalSong.fromFilePath(String path) {
    final normalized = path.replaceAll('\\', '/');
    final segments = normalized
        .split('/')
        .where((part) => part.isNotEmpty)
        .toList();
    final fileName = segments.isEmpty ? normalized : segments.last;
    final dotIndex = fileName.lastIndexOf('.');
    final title = dotIndex > 0 ? fileName.substring(0, dotIndex) : fileName;
    final album = segments.length > 1
        ? segments[segments.length - 2]
        : 'Loose Singles';
    final extension = dotIndex > 0
        ? fileName.substring(dotIndex + 1).toLowerCase()
        : '';

    return BrutalSong(
      id: 'file:${normalized.toLowerCase()}',
      title: title.isEmpty ? fileName : title,
      artist: 'Unknown Artist',
      album: album.isEmpty ? 'Loose Singles' : album,
      duration: Duration.zero,
      uri: Uri.file(path).toString(),
      data: path,
      artworkId: 0,
      fileExtension: extension,
    );
  }

  factory BrutalSong.fromJioSaavn(Map<String, dynamic> json) {
    final title = _cleanText(
      json['title'] ?? json['song'] ?? json['name'] ?? json['song_name'],
    );
    final url = _bestStreamUrl(json);
    final imageUrl = _bestImageUrl(json);
    final durationSeconds = int.tryParse(_cleanText(json['duration'])) ?? 0;
    final songId = _cleanText(
      json['songid'] ?? json['id'] ?? json['e_songid'] ?? json['song_id'],
    );
    final artist = _bestArtist(json);
    final album = _bestAlbum(json);

    return BrutalSong(
      id: 'js:${songId.isEmpty ? url : songId}',
      title: title.isEmpty ? 'Unknown Song' : title,
      artist: artist.isEmpty ? 'Unknown Artist' : artist,
      album: album.isEmpty ? 'JioSaavn' : album,
      duration: Duration(seconds: durationSeconds),
      uri: _preferHttps(url),
      data: _preferHttps(url),
      artworkId: 0,
      fileExtension: 'mp3',
      imageUrl: _preferHttps(imageUrl),
    );
  }

  factory BrutalSong.fromJson(Map<String, dynamic> json) {
    return BrutalSong(
      id: json['id'] as String,
      title: json['title'] as String,
      artist: json['artist'] as String,
      album: json['album'] as String,
      duration: Duration(milliseconds: json['durationMs'] as int),
      uri: json['uri'] as String,
      data: json['data'] as String,
      artworkId: json['artworkId'] as int,
      fileExtension: json['fileExtension'] as String,
      imageUrl: json['imageUrl'] as String? ?? '',
      dateAdded: switch (json['dateAddedMs']) {
        int value when value >= 0 => DateTime.fromMillisecondsSinceEpoch(
          value,
          isUtc: true,
        ),
        _ => null,
      },
    );
  }

  final String id;
  final String title;
  final String artist;
  final String album;
  final Duration duration;
  final String uri;
  final String data;
  final int artworkId;
  final String fileExtension;
  final String imageUrl;
  final DateTime? dateAdded;

  BrutalSong copyWith({String? imageUrl}) {
    return BrutalSong(
      id: id,
      title: title,
      artist: artist,
      album: album,
      duration: duration,
      uri: uri,
      data: data,
      artworkId: artworkId,
      fileExtension: fileExtension,
      imageUrl: imageUrl ?? this.imageUrl,
      dateAdded: dateAdded,
    );
  }

  Map<String, dynamic> toJson() {
    return {
      'id': id,
      'title': title,
      'artist': artist,
      'album': album,
      'durationMs': duration.inMilliseconds,
      'uri': uri,
      'data': data,
      'artworkId': artworkId,
      'fileExtension': fileExtension,
      'imageUrl': imageUrl,
      'dateAddedMs': dateAdded?.toUtc().millisecondsSinceEpoch,
    };
  }

  bool matches(String value) {
    final needle = value.trim().toLowerCase();
    if (needle.isEmpty) return true;
    return title.toLowerCase().contains(needle) ||
        artist.toLowerCase().contains(needle) ||
        album.toLowerCase().contains(needle);
  }

  static String _cleanText(Object? value) {
    return (value ?? '').toString().replaceAll('&amp;', '&').trim();
  }

  static DateTime? _dateAddedFromMediaStore(int? value) {
    if (value == null || value <= 0) return null;
    // Android MediaStore exposes DATE_ADDED in epoch seconds. Keep a
    // millisecond fallback for vendor implementations that already scale it.
    final milliseconds = value > 100000000000 ? value : value * 1000;
    try {
      return DateTime.fromMillisecondsSinceEpoch(milliseconds, isUtc: true);
    } on ArgumentError {
      return null;
    }
  }

  static String _bestStreamUrl(Map<String, dynamic> json) {
    // 1. Check downloadUrl / download_links array first (jiosaavn-api format).
    final downloadUrl =
        json['downloadUrl'] ?? json['download_url'] ?? json['download_links'];
    if (downloadUrl is List) {
      final urls = downloadUrl
          .map((item) {
            if (item is Map) {
              return _cleanText(item['url'] ?? item['link']);
            }
            return _cleanText(item);
          })
          .where((url) => url.isNotEmpty)
          .toList();
      if (urls.isNotEmpty) return urls.last; // Last = highest quality.
    }

    // 2. Direct string fields.
    final direct = _cleanText(json['media_url'] ?? json['media_preview_url']);
    if (direct.isNotEmpty) return direct;

    // 3. download_url as a plain string.
    if (downloadUrl is String && downloadUrl.isNotEmpty) {
      return _cleanText(downloadUrl);
    }

    return _cleanText(json['url']);
  }

  static String _bestImageUrl(Map<String, dynamic> json) {
    final image = json['image_url'] ?? json['image'] ?? json['song_image'];
    if (image is List) {
      final urls = image
          .map((item) {
            if (item is Map) return _cleanText(item['url'] ?? item['link']);
            return _cleanText(item);
          })
          .where((url) => url.isNotEmpty)
          .toList();
      if (urls.isNotEmpty) return urls.last;
    }
    return _cleanText(image);
  }

  static String _bestArtist(Map<String, dynamic> json) {
    // The jiosaavn-api uses camelCase 'primaryArtists' as a string.
    final primaryArtists = json['primaryArtists'];
    if (primaryArtists is String && primaryArtists.trim().isNotEmpty) {
      return _cleanText(primaryArtists);
    }
    // Some versions return primaryArtists as a list of artist objects.
    if (primaryArtists is List) {
      final names = _namesFromArtistList(primaryArtists);
      if (names.isNotEmpty) return names;
    }

    final direct = _cleanText(
      json['singers'] ?? json['primary_artists'] ?? json['song_artist'],
    );
    if (direct.isNotEmpty) return direct;

    final artists = json['artists'];
    if (artists is Map) {
      final primary = artists['primary'];
      final primaryNames = _namesFromArtistList(primary);
      if (primaryNames.isNotEmpty) return primaryNames;

      final allNames = _namesFromArtistList(artists['all']);
      if (allNames.isNotEmpty) return allNames;
    }

    // Subtitle often contains the artist name in search results.
    final subtitle = _cleanText(json['subtitle']);
    if (subtitle.isNotEmpty) return subtitle;

    return '';
  }

  static String _namesFromArtistList(Object? value) {
    if (value is! List) return '';
    return value
        .whereType<Map<Object?, Object?>>()
        .map((artist) => _cleanText(artist['name']))
        .where((name) => name.isNotEmpty)
        .toSet()
        .join(', ');
  }

  static String _bestAlbum(Map<String, dynamic> json) {
    final album = json['album'];
    if (album is Map) {
      final name = _cleanText(album['name']);
      if (name.isNotEmpty) return name;
    }
    return _cleanText(album ?? json['album_name']);
  }

  static String _preferHttps(String value) {
    var candidate = value.trim();
    if (candidate.startsWith('//')) candidate = 'https:$candidate';
    if (candidate.startsWith('http://')) {
      candidate = candidate.replaceFirst('http://', 'https://');
    }
    final uri = Uri.tryParse(candidate);
    return uri != null && uri.scheme == 'https' && uri.host.isNotEmpty
        ? candidate
        : '';
  }
}
