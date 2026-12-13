import 'dart:async';
import 'dart:io';

import 'package:background_downloader/background_downloader.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';

/// Run on Android 14+ to exercise UIDT. All bytes stay on the device.
void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  testWidgets(
    'concurrent priority-zero PUTs preserve ranges and reject invalid input',
    (tester) async {
      await tester.pumpWidget(const SizedBox.shrink());
      final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      final group = 'uidt-local-${DateTime.now().microsecondsSinceEpoch}';
      final downloader = FileDownloader();
      final files = <File>[];
      final received = <String, List<int>>{};
      final lengths = <String, int>{};
      final requests = <String>[];
      final terminal = <String, Completer<TaskStatus>>{};
      final inFlight = Completer<void>();
      final release = Completer<void>();
      final cancelInFlight = Completer<void>();
      final releaseAfterCancel = Completer<void>();

      // Keep both hashed IDs active together until Android has reported them.
      server.listen((request) async {
        final id = request.uri.pathSegments.single;
        requests.add(id);
        lengths[id] = request.contentLength;
        received[id] = await request.fold<List<int>>(
          [],
          (bytes, chunk) => bytes..addAll(chunk),
        );
        if (id.startsWith('cancel-')) {
          if (received.containsKey('cancel-Aa') &&
              received.containsKey('cancel-BB') &&
              !cancelInFlight.isCompleted) {
            cancelInFlight.complete();
          }
          await releaseAfterCancel.future;
        } else {
          if (received.containsKey('Aa') &&
              received.containsKey('BB') &&
              !inFlight.isCompleted) {
            inFlight.complete();
          }
          await release.future;
        }
        try {
          request.response.statusCode = HttpStatus.ok;
          await request.response.close();
        } on SocketException {
          // Only the explicitly cancelled upload may close the connection.
          if (id != 'cancel-Aa') rethrow;
        }
      });

      final subscription = downloader.updates.listen((update) {
        if (update is! TaskStatusUpdate || !update.status.isFinalState) return;
        terminal[update.task.taskId]?.complete(update.status);
      });
      addTearDown(() async {
        if (!release.isCompleted) release.complete();
        if (!releaseAfterCancel.isCompleted) releaseAfterCancel.complete();
        await subscription.cancel();
        await server.close(force: true);
        final outstanding = terminal.keys.where(
          (id) => !terminal[id]!.isCompleted,
        );
        if (outstanding.isNotEmpty) {
          await downloader.cancelTasksWithIds(outstanding);
        }
        for (final id in terminal.keys) {
          await downloader.database.deleteRecordWithId(id);
        }
        for (final file in files) {
          if (await file.exists()) await file.delete();
        }
      });
      await downloader.start(doRescheduleKilledTasks: false);
      final bytes = List.generate(32, (index) => index);

      Future<void> enqueue(
        String id, {
        String? range,
        bool empty = false,
        bool running = true,
      }) async {
        final task = UploadTask(
          taskId: '$group-$id',
          group: group,
          url: 'http://127.0.0.1:${server.port}/$id',
          filename: '$group-$id.bin',
          baseDirectory: BaseDirectory.applicationSupport,
          httpRequestMethod: 'PUT',
          post: 'binary',
          mimeType: 'application/octet-stream',
          headers: {if (range != null) 'Range': range},
          priority: 0,
          retries: 0,
          updates: Updates.status,
        );
        downloader.configureNotificationForTask(
          task,
          running:
              running
                  ? const TaskNotification('Local PUT', '{filename}')
                  : null,
          complete: const TaskNotification('Local PUT finished', '{filename}'),
        );
        final file = File(await task.filePath());
        files.add(file);
        await file.parent.create(recursive: true);
        await file.writeAsBytes(empty ? [] : bytes, flush: true);
        terminal[task.taskId] = Completer<TaskStatus>();
        expect(await downloader.enqueue(task), isTrue, reason: id);
      }

      Future<void> expectStatus(String id, TaskStatus status) async {
        final result = await terminal['$group-$id']!.future.timeout(
          const Duration(seconds: 30),
        );
        expect(result, status, reason: id);
      }

      // Java String.hashCode gives these two suffixes the same value.
      await enqueue('Aa', range: 'bytes=2-4');
      await enqueue('BB', range: 'bytes=29-');
      await inFlight.future.timeout(const Duration(seconds: 30));
      final active = await downloader.allTasks(group: group);
      expect(
        active.map((task) => task.taskId),
        unorderedEquals(['$group-Aa', '$group-BB']),
      );
      release.complete();
      await expectStatus('Aa', TaskStatus.complete);
      await expectStatus('BB', TaskStatus.complete);
      expect(received['Aa'], bytes.sublist(2, 5));
      expect(received['BB'], bytes.sublist(29));
      expect(lengths, {'Aa': 3, 'BB': 3});

      // Cancelling one hash collision must leave its neighbour running.
      await enqueue('cancel-Aa');
      await enqueue('cancel-BB');
      await cancelInFlight.future.timeout(const Duration(seconds: 30));
      expect(await downloader.cancelTaskWithId('$group-cancel-Aa'), isTrue);
      await expectStatus('cancel-Aa', TaskStatus.canceled);
      final remaining = await downloader.allTasks(group: group);
      expect(
        remaining.map((task) => task.taskId),
        contains('$group-cancel-BB'),
      );
      releaseAfterCancel.complete();
      await expectStatus('cancel-BB', TaskStatus.complete);

      await enqueue('outside', range: 'bytes=1-32');
      await expectStatus('outside', TaskStatus.failed);
      await enqueue('empty', empty: true);
      await expectStatus('empty', TaskStatus.failed);

      // Completion-only configurations must fall back to WorkManager.
      await enqueue('fallback', running: false);
      await expectStatus('fallback', TaskStatus.complete);
      expect(received['fallback'], bytes);
      expect(
        requests,
        unorderedEquals(['Aa', 'BB', 'cancel-Aa', 'cancel-BB', 'fallback']),
      );
    },
    skip: !Platform.isAndroid,
    timeout: const Timeout(Duration(minutes: 3)),
  );
}
