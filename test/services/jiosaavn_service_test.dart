import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:brutal_beats/services/jiosaavn_service.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('JioSaavnService fallbacks', () {
    late HttpServer server;
    late String baseUrl;

    setUp(() async {
      server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      baseUrl = 'http://${server.address.address}:${server.port}';
    });

    tearDown(() => server.close(force: true));

    test(
      'skips an unusable detail response and tries the next instance',
      () async {
        server.listen((request) async {
          if (request.uri.path == '/empty/songs') {
            request.response.write(
              jsonEncode(<String, Object?>{
                'data': <Object?>[
                  <String, Object?>{'id': 'wanted', 'name': 'No stream'},
                ],
              }),
            );
          } else if (request.uri.path == '/good/songs') {
            request.response.write(
              jsonEncode(<String, Object?>{
                'data': <Object?>[
                  <String, Object?>{
                    'id': 'wanted',
                    'name': 'Playable',
                    'downloadUrl': <Object?>[
                      <String, Object?>{
                        'quality': '320kbps',
                        'url': 'http://cdn.example.com/wanted.mp3',
                      },
                    ],
                  },
                ],
              }),
            );
          } else {
            request.response.statusCode = HttpStatus.notFound;
          }
          await request.response.close();
        });
        final service = JioSaavnService(
          instances: <({String base, String prefix})>[
            (base: baseUrl, prefix: '/empty'),
            (base: baseUrl, prefix: '/good'),
          ],
        );
        addTearDown(service.close);

        final song = await service.fetchSongById('js:wanted');

        expect(song, isNotNull);
        expect(song!.id, 'js:wanted');
        expect(song.data, isNotEmpty);
      },
    );

    test('returns an empty search after a later instance succeeds', () async {
      server.listen((request) async {
        if (request.uri.path.startsWith('/broken/')) {
          request.response.statusCode = HttpStatus.internalServerError;
          request.response.write('upstream failed');
        } else if (request.uri.path.endsWith('/search/songs') ||
            request.uri.path.endsWith('/search/albums')) {
          request.response.write(
            jsonEncode(<String, Object?>{
              'data': <String, Object?>{'results': <Object?>[]},
            }),
          );
        } else {
          request.response.statusCode = HttpStatus.notFound;
        }
        await request.response.close();
      });
      final service = JioSaavnService(
        instances: <({String base, String prefix})>[
          (base: baseUrl, prefix: '/broken'),
          (base: baseUrl, prefix: '/empty'),
        ],
      );
      addTearDown(service.close);

      final songs = await service.searchSongs('nothing here');

      expect(songs, isEmpty);
    });

    test('one overall deadline stops sequential search fallbacks', () async {
      final requestedPaths = <String>[];
      server.listen((request) {
        requestedPaths.add(request.uri.path);
        // Deliberately never send response headers. The client must abort this
        // request when the operation-wide budget expires.
      });
      final service = JioSaavnService(
        instances: <({String base, String prefix})>[
          (base: baseUrl, prefix: '/slow'),
          (base: baseUrl, prefix: '/must-not-start'),
        ],
        searchDeadline: const Duration(milliseconds: 100),
      );
      addTearDown(service.close);
      final stopwatch = Stopwatch()..start();

      await expectLater(
        service.searchSongs('bounded request'),
        throwsA(isA<TimeoutException>()),
      );
      stopwatch.stop();

      expect(stopwatch.elapsed, lessThan(const Duration(seconds: 1)));
      expect(requestedPaths, <String>['/slow/search/songs']);
    });

    test('a newer search aborts the superseded HTTP request', () async {
      final firstRequestStarted = Completer<void>();
      server.listen((request) async {
        final query = request.uri.queryParameters['query'];
        if (query == 'first') {
          firstRequestStarted.complete();
          // Keep the response open until the client aborts it.
          return;
        }
        request.response.write(
          jsonEncode(<String, Object?>{
            'data': <String, Object?>{
              'results': <Object?>[
                <String, Object?>{
                  'id': 'second',
                  'name': 'Second result',
                  'downloadUrl': <Object?>[
                    <String, Object?>{
                      'quality': '320kbps',
                      'url': 'https://cdn.example.com/second.mp3',
                    },
                  ],
                },
              ],
            },
          }),
        );
        await request.response.close();
      });
      final service = JioSaavnService(
        instances: <({String base, String prefix})>[
          (base: baseUrl, prefix: '/api'),
        ],
      );
      addTearDown(service.close);

      final first = service.searchSongs('first');
      await firstRequestStarted.future;
      final second = service.searchSongs('second');

      await expectLater(
        first,
        throwsA(
          predicate<Object>(
            (error) => error.toString().contains('search cancelled'),
          ),
        ),
      );
      expect((await second).single.id, 'js:second');
    });
  });
}
