import 'package:background_downloader/background_downloader.dart';
import 'package:flutter_test/flutter_test.dart';

class _Storage extends Fake implements PersistentStorage {
  final records = <String, TaskRecord>{};
  Future<void> Function()? afterRead;

  @override
  Future<void> initialize() async {}

  @override
  Future<void> storeTaskRecord(TaskRecord record) async {
    records[record.taskId] = record;
  }

  @override
  Future<TaskRecord?> retrieveTaskRecord(String taskId) async {
    final snapshot = records[taskId];
    await afterRead?.call();
    return snapshot;
  }

  @override
  Future<void> removeTaskRecord(String? taskId) async {
    records.remove(taskId);
  }

  @override
  Future<void> removeResumeData(String? taskId) async {}

  @override
  Future<void> removePausedTask(String? taskId) async {}

  @override
  Future<void> storePausedTask(Task task) async {}
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final storage = _Storage();
  final downloader = FileDownloader(persistentStorage: storage);
  final database = downloader.database;
  final engine = downloader.downloaderForTesting;
  final task = UploadTask(
    taskId: 'upload',
    url: 'https://example.invalid/upload',
    filename: 'clip.mp4',
    updates: Updates.statusAndProgress,
  );

  setUpAll(() async {
    await downloader.trackTasks(markDownloadedComplete: false);
  });

  tearDown(() {
    storage.afterRead = null;
    storage.records.clear();
    downloader.unregisterCallbacks();
  });

  tearDownAll(downloader.destroy);

  // A separate task's write follows all earlier updates in the database queue.
  Future<void> drainUpdates() async {
    final marker = task.copyWith(taskId: 'marker');
    final stored = database.updates.firstWhere(
      (r) => r.taskId == marker.taskId,
    );
    engine.processStatusUpdate(TaskStatusUpdate(marker, TaskStatus.enqueued));
    await stored;
  }

  test(
    'late progress cannot recreate an upload deleted after completion',
    () async {
      final progress = <TaskProgressUpdate>[];
      downloader.registerCallbacks(taskProgressCallback: progress.add);
      final completed = database.updates.first;
      engine.processStatusUpdate(TaskStatusUpdate(task, TaskStatus.complete));
      final record = await completed;
      expect(record.status, TaskStatus.complete);

      // The listener's cleanup finishes while the progress read is in flight.
      storage.afterRead = () => database.deleteRecordWithId(record.taskId);
      final update = TaskProgressUpdate(task, progressComplete);
      engine.processProgressUpdate(update);
      await drainUpdates();
      expect(progress, [update]);
      expect(storage.records, isNot(contains(task.taskId)));
    },
  );

  for (final status in TaskStatus.values.where((s) => s.isFinalState)) {
    test('late progress leaves $status intact until the next run', () async {
      final stored = database.updates.first;
      engine.processStatusUpdate(TaskStatusUpdate(task, status));
      final original = await stored;
      engine.processProgressUpdate(TaskProgressUpdate(task, 0.5));
      await drainUpdates();
      expect(await database.recordForId(task.taskId), same(original));

      engine.processStatusUpdate(TaskStatusUpdate(task, TaskStatus.running));
      engine.processProgressUpdate(TaskProgressUpdate(task, 0.25));
      await drainUpdates();
      final restarted = await database.recordForId(task.taskId);
      expect(restarted?.status, TaskStatus.running);
      expect(restarted?.progress, 0.25);
    });
  }

  test(
    'pause preserves progress and a resumed task tracks progress again',
    () async {
      final download = DownloadTask(
        url: 'https://example.invalid/file',
        allowPause: true,
        updates: Updates.statusAndProgress,
      );
      engine.processStatusUpdate(
        TaskStatusUpdate(download, TaskStatus.running),
      );
      engine.processProgressUpdate(TaskProgressUpdate(download, 0.4));
      engine.processStatusUpdate(TaskStatusUpdate(download, TaskStatus.paused));
      engine.processProgressUpdate(
        TaskProgressUpdate(download, progressPaused),
      );
      await drainUpdates();
      final paused = await database.recordForId(download.taskId);
      expect(paused?.status, TaskStatus.paused);
      expect(paused?.progress, 0.4);

      engine.processStatusUpdate(
        TaskStatusUpdate(download, TaskStatus.running),
      );
      engine.processProgressUpdate(TaskProgressUpdate(download, 0.8));
      await drainUpdates();
      expect((await database.recordForId(download.taskId))?.progress, 0.8);
    },
  );
}
