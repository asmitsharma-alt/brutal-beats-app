import 'package:brutal_beats/models/playlist_model.dart';
import 'package:brutal_beats/models/song_model.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('BrutalSong serializes cleanly', () {
    final song = BrutalSong(
      id: '42',
      title: 'Big Border',
      artist: 'Poster Club',
      album: 'Hard Shadows',
      duration: Duration(seconds: 215),
      uri: 'content://track/42',
      data: '/music/big-border.mp3',
      artworkId: 42,
      fileExtension: 'mp3',
      dateAdded: DateTime.utc(2025, 12, 31),
    );

    final restored = BrutalSong.fromJson(song.toJson());

    expect(restored.id, song.id);
    expect(restored.title, song.title);
    expect(restored.duration, song.duration);
    expect(restored.dateAdded, song.dateAdded);
    expect(restored.matches('poster'), isTrue);
  });

  test('BrutalSong can be built from a raw file path', () {
    final song = BrutalSong.fromFilePath(
      '/storage/emulated/0/Music/Set One/Drop.mp3',
    );

    expect(song.id, 'file:/storage/emulated/0/music/set one/drop.mp3');
    expect(song.title, 'Drop');
    expect(song.artist, 'Unknown Artist');
    expect(song.album, 'Set One');
    expect(song.duration, Duration.zero);
    expect(song.uri, 'file:///storage/emulated/0/Music/Set%20One/Drop.mp3');
    expect(song.fileExtension, 'mp3');
  });

  test('BrutalSong can be built from fallback JioSaavn API data', () {
    final song = BrutalSong.fromJioSaavn({
      'id': 'rjkrTnma',
      'name': 'Kesariya',
      'duration': 268,
      'album': {'name': 'Brahmastra'},
      'artists': {
        'primary': [
          {'name': 'Pritam'},
          {'name': 'Arijit Singh'},
        ],
      },
      'image': [
        {'quality': '50x50', 'url': 'http://c.saavncdn.com/871/cover-50.jpg'},
        {'quality': '500x500', 'url': 'http://c.saavncdn.com/871/cover.jpg'},
      ],
      'downloadUrl': [
        {'quality': '96kbps', 'url': 'http://aac.saavncdn.com/871/song_96.mp4'},
        {
          'quality': '320kbps',
          'url': 'http://aac.saavncdn.com/871/song_320.mp4',
        },
      ],
    });

    expect(song.id, 'js:rjkrTnma');
    expect(song.title, 'Kesariya');
    expect(song.artist, 'Pritam, Arijit Singh');
    expect(song.album, 'Brahmastra');
    expect(song.duration, const Duration(seconds: 268));
    expect(song.data, 'https://aac.saavncdn.com/871/song_320.mp4');
    expect(song.imageUrl, 'https://c.saavncdn.com/871/cover.jpg');
  });

  test('BrutalSong rejects non-network online media sources', () {
    final song = BrutalSong.fromJioSaavn({
      'id': 'unsafe',
      'title': 'Unsafe',
      'media_url': 'file:///data/user/0/private.mp3',
      'image': 'data:image/png;base64,AAAA',
    });

    expect(song.data, isEmpty);
    expect(song.uri, isEmpty);
    expect(song.imageUrl, isEmpty);
  });

  test('PlaylistModel round trips song ids', () {
    final sourceIds = <String>['1', '2'];
    final playlist = PlaylistModel(
      id: 'one',
      name: 'Sharp Corners',
      songIds: sourceIds,
      createdAt: DateTime.utc(2026),
    );
    sourceIds.add('mutated');

    final json = playlist.toJson();
    (json['songIds']! as List<String>).add('json-only');
    final restored = PlaylistModel.fromJson(playlist.toJson());

    expect(restored.name, 'Sharp Corners');
    expect(restored.songIds, ['1', '2']);
    expect(playlist.songIds, ['1', '2']);
    expect(() => playlist.songIds.add('nope'), throwsUnsupportedError);
  });
}
