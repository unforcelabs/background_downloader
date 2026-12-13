import 'dart:async';
import 'dart:convert';

import 'package:background_downloader/background_downloader.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

class _DelayedStorage extends Fake implements PersistentStorage {
  final initialization = Completer<void>();
  final write = Completer<void>();
  int attempts = 0;
  bool writing = false;
  TaskRecord? record;

  @override
  Future<void> initialize() async {
    if (++attempts == 1) await initialization.future;
  }

  @override
  Future<void> storeTaskRecord(TaskRecord value) async {
    writing = true;
    await write.future;
    record = value;
  }

  @override
  Future<TaskRecord?> retrieveTaskRecord(String taskId) async => record;

  @override
  Future<void> removeResumeData(String? taskId) async {}

  @override
  Future<void> removePausedTask(String? taskId) async {}
}

void main() {
  testWidgets('startup shares initialization and waits for replayed writes', (
    tester,
  ) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.android;
    const channel = MethodChannel('com.bbflight.background_downloader');
    final storage = _DelayedStorage();
    final task = UploadTask(
      url: 'https://example.invalid/upload',
      filename: 'clip.mp4',
      updates: Updates.statusAndProgress,
    );
    storage.record = TaskRecord(task, TaskStatus.running, 0.5, -1);
    final messenger = tester.binding.defaultBinaryMessenger;
    final events = <String>[];
    messenger.setMockMethodCallHandler(channel, (call) async {
      events.add(call.method);
      return switch (call.method) {
        'popResumeData' => '{}',
        'popStatusUpdates' => jsonEncode({
          task.taskId: jsonEncode(TaskStatusUpdate(task, TaskStatus.complete)),
        }),
        'popProgressUpdates' => jsonEncode({
          task.taskId: jsonEncode(TaskProgressUpdate(task, progressComplete)),
        }),
        _ => throw StateError('Unexpected native method'),
      };
    });
    final downloader = FileDownloader(persistentStorage: storage);
    Future<void> start() => downloader.start(
      markDownloadedComplete: false,
      doRescheduleKilledTasks: false,
    );
    try {
      downloader.registerCallbacks(
        taskStatusCallback: (u) => events.add(u.status.name),
        taskProgressCallback: (u) => events.add('progress'),
      );
      final failure = StateError('initialization failed');
      final first = expectLater(start(), throwsA(same(failure)));
      final resume = expectLater(
        downloader.resumeFromBackground(),
        throwsA(same(failure)),
      );
      await tester.pump();
      expect(events, isEmpty);
      storage.initialization.completeError(failure);
      await Future.wait([first, resume]);
      expect(events, isEmpty);

      final observed = <TaskStatus?>[];
      Future<void> observe(Future<void> startup) async {
        await startup;
        observed.add(
          (await downloader.database.recordForId(task.taskId))?.status,
        );
      }

      final starts = [
        observe(start()),
        observe(start()),
        observe(downloader.resumeFromBackground()),
      ];
      await tester.pump();
      expect(storage.attempts, 2);
      expect(storage.writing, isTrue);
      expect(events, [
        'popResumeData',
        'popStatusUpdates',
        'complete',
        'popProgressUpdates',
        'progress',
      ]);
      expect(observed, isEmpty);

      storage.write.complete();
      await Future.wait(starts);
      expect(observed, List.filled(3, TaskStatus.complete));
      await downloader.resumeFromBackground();
      expect(events, hasLength(5));
    } finally {
      messenger.setMockMethodCallHandler(channel, null);
      debugDefaultTargetPlatformOverride = null;
      downloader.destroy();
    }
  });
}
