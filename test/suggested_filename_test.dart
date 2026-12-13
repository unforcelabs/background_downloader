import 'package:background_downloader/background_downloader.dart';
import 'package:background_downloader/src/desktop/desktop_downloader.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

void main() {
  final task = DownloadTask(url: 'https://storage.test/clip');

  setUp(() {
    final saved = DesktopDownloader.httpClient;
    DesktopDownloader.httpClient = MockClient((request) async {
      expect(request.method, 'HEAD');
      return http.Response('', 200, headers: {'etag': 'fixture'});
    });
    addTearDown(() {
      DesktopDownloader.httpClient.close();
      DesktopDownloader.httpClient = saved;
    });
  });

  test('passes HEAD headers and unique preference to the builder', () async {
    final result = await task.withSuggestedFilename(
      unique: true,
      taskWithFilenameBuilder: (input, headers, unique) async {
        expect(headers['etag'], 'fixture');
        expect(unique, isTrue);
        return input;
      },
    );
    expect(result, same(task));
  });

  test('a network failure calls the builder once with empty headers', () async {
    DesktopDownloader.httpClient = MockClient((_) async {
      throw http.ClientException('offline');
    });
    var calls = 0;
    await task.withSuggestedFilename(
      taskWithFilenameBuilder: (input, headers, unique) async {
        calls++;
        expect(headers, isEmpty);
        return input;
      },
    );
    expect(calls, 1);
  });

  for (final synchronous in [true, false]) {
    test('a builder error propagates once (sync = $synchronous)', () async {
      var calls = 0;
      final error = StateError('builder');
      await expectLater(
        task.withSuggestedFilename(
          taskWithFilenameBuilder: (_, headers, unique) {
            calls++;
            if (synchronous) throw error;
            return Future.error(error);
          },
        ),
        throwsA(same(error)),
      );
      expect(calls, 1);
    });
  }
}
