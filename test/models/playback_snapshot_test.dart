import 'package:brutal_beats/models/playback_snapshot.dart';
import 'package:brutal_beats/models/song_model.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('PlaybackSnapshot captures an immutable queue value', () {
    final source = <BrutalSong>[_song('first')];
    final snapshot = PlaybackSnapshot(queue: source, currentIndex: 0);

    source.add(_song('second'));

    expect(snapshot.queue.map((song) => song.id), <String>['first']);
    expect(() => snapshot.queue.add(_song('blocked')), throwsUnsupportedError);
  });
}

BrutalSong _song(String id) {
  final url = 'https://example.com/$id.mp3';
  return BrutalSong(
    id: id,
    title: id,
    artist: 'Artist',
    album: 'Album',
    duration: const Duration(minutes: 3),
    uri: url,
    data: url,
    artworkId: 0,
    fileExtension: 'mp3',
  );
}
