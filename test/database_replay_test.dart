import 'dart:convert';

import 'package:background_downloader/background_downloader.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

class _Storage extends Fake implements PersistentStorage {
  final failure = StateError('write failed');
  final writes = <TaskStatus>[];
  bool fail = true;

  @override
  Future<void> initialize() async {}

  @override
  Future<void> storeTaskRecord(TaskRecord record) async {
    if (fail) throw failure;
    writes.add(record.status);
  }

  @override
  Future<void> removeResumeData(String? taskId) async {}

  @override
  Future<void> removePausedTask(String? taskId) async {}
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const channel = MethodChannel('com.bbflight.background_downloader');
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  final task = UploadTask(
    url: 'https://example.invalid/upload',
    filename: 'clip.mp4',
  );
  final storage = _Storage();
  final callbacks = <TaskStatus>[];
  late FileDownloader downloader;
  TaskStatus? pending;

  setUpAll(() async {
    debugDefaultTargetPlatformOverride = TargetPlatform.android;
    downloader = FileDownloader(persistentStorage: storage);
    await downloader.trackTasks(markDownloadedComplete: false);
    debugDefaultTargetPlatformOverride = null;
  });

  setUp(() {
    downloader.downloaderForTesting.retrievedLocallyStoredData = false;
    storage.writes.clear();
    storage.fail = true;
    callbacks.clear();
    downloader.registerCallbacks(
      taskStatusCallback: (u) => callbacks.add(u.status),
    );
    pending = TaskStatus.complete;
    messenger.setMockMethodCallHandler(channel, (call) async {
      final status = pending;
      if (call.method != 'popStatusUpdates' || status == null) return '{}';
      pending = null;
      return jsonEncode({
        task.taskId: jsonEncode(TaskStatusUpdate(task, status)),
      });
    });
  });

  tearDown(() => messenger.setMockMethodCallHandler(channel, null));
  tearDownAll(() => downloader.destroy());

  Future<void> failReplay() async {
    await Future.wait([
      for (var i = 0; i < 2; i++)
        expectLater(
          downloader.resumeFromBackground(),
          throwsA(same(storage.failure)),
        ),
    ]);
    expect(callbacks, [TaskStatus.complete]);
    expect(storage.writes, isEmpty);
    expect(downloader.downloaderForTesting.retrievedLocallyStoredData, isFalse);
    storage.fail = false;
  }

  test(
    'a throwing callback does not leak or replay a successful write',
    () async {
      final error = StateError('callback failed');
      storage.fail = false;
      downloader.registerCallbacks(
        taskStatusCallback: (update) {
          callbacks.add(update.status);
          throw error;
        },
      );
      await expectLater(
        downloader.resumeFromBackground(),
        throwsA(same(error)),
      );
      expect(storage.writes, [TaskStatus.complete]);
      await downloader.resumeFromBackground();
      expect(callbacks, [TaskStatus.complete]);
      expect(storage.writes, [TaskStatus.complete]);
    },
  );

  test(
    'retry persists the popped status without repeating its callback',
    () async {
      await failReplay();
      await downloader.resumeFromBackground();
      expect(storage.writes, [TaskStatus.complete]);
      expect(callbacks, [TaskStatus.complete]);
    },
  );

  test(
    'a new live status supersedes the failed write for the same ID',
    () async {
      await failReplay();
      downloader.downloaderForTesting.processStatusUpdate(
        TaskStatusUpdate(task, TaskStatus.running),
      );
      await downloader.resumeFromBackground();
      expect(storage.writes, [TaskStatus.running]);
      expect(callbacks, [TaskStatus.complete, TaskStatus.running]);
    },
  );

  test(
    'a newer native status supersedes the failed write for the same ID',
    () async {
      await failReplay();
      pending = TaskStatus.enqueued;
      await downloader.resumeFromBackground();
      expect(storage.writes, [TaskStatus.enqueued]);
      expect(callbacks, [TaskStatus.complete, TaskStatus.enqueued]);
    },
  );
}
