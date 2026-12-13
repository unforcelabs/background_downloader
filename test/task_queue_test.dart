import 'package:background_downloader/background_downloader.dart';
import 'package:flutter_test/flutter_test.dart';

final class TestTaskQueue extends MemoryTaskQueue {
  final attempts = <String>[];
  bool Function(Task task)? accept;

  @override
  Future<bool> enqueue(Task task) {
    attempts.add(task.taskId);
    if (task.taskId == 'async-error') return Future.error(StateError('async'));
    if (accept?.call(task) == false) return Future.value(false);
    Future.delayed(const Duration(seconds: 4), () => taskFinished(task));
    return Future.value(true);
  }
}

const workingUrl = 'https://google.com';

void main() {
  late TestTaskQueue tq;

  var task = DownloadTask(url: 'testUrl');

  setUp(() {
    tq = TestTaskQueue();

    tq.maxConcurrent = 10000000;
    tq.minInterval = const Duration(milliseconds: 550);
  });

  void queueTest(String name, Future<void> Function(WidgetTester) body) {
    testWidgets(name, (tester) async {
      try {
        await body(tester);
      } finally {
        tq.reset();
        await tester.pump(const Duration(seconds: 5));
      }
    });
  }

  group('Add to queue', () {
    queueTest('add', (tester) async {
      expect(tq.isEmpty, isTrue);
      tq.add(task);
      await tester.pump(const Duration(seconds: 5));
      expect(tq.isEmpty, isTrue);
    });

    queueTest('add multiple', (tester) async {
      expect(tq.isEmpty, isTrue);
      for (var n = 0; n < 10; n++) {
        task = DownloadTask(taskId: '$n', url: 'testUrl');
        tq.add(task);
      }
      expect(tq.isEmpty, isFalse);
      await tester.pump(const Duration(seconds: 10));
      expect(tq.isEmpty, isTrue);
      tq.add(DownloadTask(url: 'testUrl'));
      expect(tq.isEmpty, isTrue);
      await tester.pump(const Duration(seconds: 5));
      expect(tq.isEmpty, isTrue);
    });

    queueTest('addAll', (tester) async {
      expect(tq.isEmpty, isTrue);
      final tasks = <Task>[];
      for (var n = 0; n < 10; n++) {
        task = DownloadTask(taskId: '$n', url: 'testUrl');
        tasks.add(task);
      }
      tq.addAll(tasks);
      expect(tq.isEmpty, isFalse);
      await tester.pump(const Duration(seconds: 10));
      expect(tq.isEmpty, isTrue);
    });
  });

  group('Concurrent', () {
    queueTest('maxConcurrent', (tester) async {
      tq.maxConcurrent = 2;
      expect(tq.isEmpty, isTrue);
      for (var n = 0; n < 10; n++) {
        task = DownloadTask(taskId: '$n', url: 'testUrl');
        tq.add(task);
      }
      expect(tq.isEmpty, isFalse);
      await tester.pump(const Duration(seconds: 10));
      expect(tq.isEmpty, isFalse);
      expect(tq.waiting.length, greaterThan(0));
      await tester.pump(const Duration(seconds: 20));
      expect(tq.isEmpty, isTrue);
    });

    queueTest('numActiveWithHostname', (tester) async {
      expect(
        () => DownloadTask(url: '::invalid::').hostName,
        throwsFormatException,
      );
      expect(DownloadTask(url: 'empty').hostName, equals(''));
      expect(DownloadTask(url: workingUrl).hostName, equals('google.com'));
      task = DownloadTask(taskId: '1', url: workingUrl);
      tq.add(task);
      expect(tq.numActive, equals(1));
      expect(tq.numActiveWithHostname('google.com'), equals(1));
      expect(tq.numActiveWithHostname('somethingElse.com'), equals(0));
      await tester.pump(const Duration(seconds: 5));
      expect(tq.isEmpty, isTrue);
    });

    queueTest('maxConcurrentByHost', (tester) async {
      tq.maxConcurrentByHost = 2;
      expect(tq.isEmpty, isTrue);
      for (var n = 0; n < 10; n++) {
        task = DownloadTask(taskId: '$n', url: workingUrl);
        tq.add(task);
      }
      expect(tq.isEmpty, isFalse);
      await tester.pump(const Duration(seconds: 10));
      expect(tq.isEmpty, isFalse);
      expect(tq.waiting.length, greaterThan(0));
      await tester.pump(const Duration(seconds: 20));
      expect(tq.isEmpty, isTrue);
    });

    queueTest('numActiveWithGroup', (tester) async {
      task = DownloadTask(taskId: '1', url: workingUrl);
      tq.add(task);
      expect(tq.numActive, equals(1));
      expect(tq.numActiveWithGroup('default'), equals(1));
      expect(tq.numActiveWithGroup('other'), equals(0));
      await tester.pump(const Duration(seconds: 5));
      expect(tq.isEmpty, isTrue);
    });

    queueTest('maxConcurrentByGroup', (tester) async {
      tq.maxConcurrentByGroup = 2;
      expect(tq.isEmpty, isTrue);
      for (var n = 0; n < 10; n++) {
        task = DownloadTask(taskId: '$n', url: workingUrl);
        tq.add(task);
      }
      expect(tq.isEmpty, isFalse);
      await tester.pump(const Duration(seconds: 10));
      expect(tq.isEmpty, isFalse);
      expect(tq.waiting.length, greaterThan(0));
      await tester.pump(const Duration(seconds: 20));
      expect(tq.isEmpty, isTrue);
    });

    queueTest('combine maxConcurrent with limit from ByHost', (tester) async {
      // we load only two urls, so the maxConcurrentByHost is going to be
      // the limiting factor
      tq.maxConcurrentByHost = 2;
      tq.maxConcurrent = 5;
      expect(tq.isEmpty, isTrue);
      for (var n = 0; n < 10; n++) {
        task = DownloadTask(taskId: 'google-$n', url: workingUrl);
        tq.add(task);
      }
      for (var n = 0; n < 10; n++) {
        task = DownloadTask(taskId: 'other-$n', url: 'http://netflix.com');
        tq.add(task);
      }
      expect(tq.isEmpty, isFalse);
      await tester.pump(const Duration(seconds: 10));
      expect(tq.isEmpty, isFalse);
      expect(tq.waiting.length, greaterThan(0));
      await tester.pump(const Duration(seconds: 35));
      expect(tq.isEmpty, isTrue);
    });

    queueTest('combine maxConcurrent without limit from ByHost', (
      tester,
    ) async {
      // now we load only multiple urls, so the maxConcurrentByHost is not
      // going to be the limiting factor
      tq.maxConcurrentByHost = 2;
      tq.maxConcurrent = 5;
      expect(tq.isEmpty, isTrue);
      for (var n = 0; n < 10; n++) {
        task = DownloadTask(taskId: 'google-$n', url: workingUrl);
        tq.add(task);
      }
      for (var n = 0; n < 10; n++) {
        // different url for each
        task = DownloadTask(taskId: 'other-$n', url: 'http://netflix$n.com');
        tq.add(task);
      }
      expect(tq.isEmpty, isFalse);
      await tester.pump(const Duration(seconds: 10));
      expect(tq.isEmpty, isFalse);
      expect(tq.waiting.length, greaterThan(0));
      await tester.pump(const Duration(seconds: 35));
      expect(tq.isEmpty, isTrue);
    });
  });

  group('errors', () {
    queueTest('false and thrown enqueue release every limit', (tester) async {
      tq.maxConcurrent = tq.maxConcurrentByGroup = tq.maxConcurrentByHost = 1;
      final errors = <String>[];
      final sub = tq.enqueueErrors.listen((task) => errors.add(task.taskId));
      tq.accept = (task) {
        if (task.taskId == 'sync-error') throw StateError('sync');
        return task.taskId != 'reject';
      };
      for (final id in ['reject', 'sync-error', 'async-error', 'good']) {
        tq.add(DownloadTask(taskId: id, url: workingUrl));
      }
      await tester.pump(const Duration(seconds: 3));
      expect(errors, ['reject', 'sync-error', 'async-error']);
      expect(tq.enqueued.single.taskId, 'good');
      expect(tq.numActiveWithHostname('google.com'), 1);
      expect(tq.numActiveWithGroup('default'), 1);
      await tester.pump(const Duration(seconds: 5));
      expect(tq.numActive, 0);
      expect(tq.numActiveWithHostname('google.com'), 0);
      expect(tq.numActiveWithGroup('default'), 0);
      addTearDown(sub.cancel);
    });

    queueTest('reset frees only that group and dispatches waiting work', (
      tester,
    ) async {
      tq.maxConcurrent = 2;
      final a = DownloadTask(taskId: 'a', url: workingUrl, group: 'a');
      tq.add(a);
      tq.add(DownloadTask(taskId: 'b', url: workingUrl, group: 'b'));
      await tester.pump(const Duration(seconds: 2));
      tq.add(DownloadTask(taskId: 'c', url: workingUrl, group: 'c'));
      tq.reset(group: 'a');
      tq.taskFinished(a);
      expect(tq.numActiveWithGroup('a'), 0);
      expect(tq.numActiveWithGroup('b'), 1);
      expect(tq.numActiveWithGroup('c'), 1);
      expect(tq.numActive, 2);
    });

    queueTest('same task ID cannot hold two simultaneous reservations', (
      tester,
    ) async {
      final task = DownloadTask(taskId: 'a', url: workingUrl);
      tq.add(task);
      tq.add(task);
      await tester.pump(const Duration(seconds: 2));
      expect(tq.attempts, ['a']);
      expect(tq.numActiveWithHostname('google.com'), 1);
      await tester.pump(const Duration(seconds: 8));
      expect(tq.numActiveWithHostname('google.com'), 0);
    });
  });

  group('Pause and Resume', () {
    queueTest('pauseAll global', (tester) async {
      tq.maxConcurrent = 2;
      for (var n = 0; n < 10; n++) {
        task = DownloadTask(taskId: '$n', url: 'testUrl');
        tq.add(task);
      }
      expect(tq.waiting.length, equals(9));

      // Initial processing
      await tester.pump(const Duration(seconds: 1));
      // Should have dequeued 2 tasks
      expect(tq.waiting.length, lessThan(10));
      expect(tq.numActive, equals(2));

      await tq.pauseAll();

      // Wait a bit - queue should not advance
      final waitingBefore = tq.waiting.length;
      await tester.pump(
        const Duration(seconds: 6),
      ); // wait for active tasks to finish
      // Active tasks finish, but no new tasks should be dequeued
      expect(tq.waiting.length, equals(waitingBefore));
      expect(tq.numActive, equals(0));

      await tq.resumeAll();
      await tester.pump(const Duration(seconds: 1));
      expect(tq.numActive, equals(2));
    });

    queueTest('pauseAll by group', (tester) async {
      tq.maxConcurrent = 4;
      for (var n = 0; n < 5; n++) {
        task = DownloadTask(taskId: 'A-$n', url: 'testUrl', group: 'A');
        tq.add(task);
      }
      for (var n = 0; n < 5; n++) {
        task = DownloadTask(taskId: 'B-$n', url: 'testUrl', group: 'B');
        tq.add(task);
      }

      // Pause group A immediately
      await tq.pauseAll(group: 'A');

      // Wait for queue to process
      await tester.pump(const Duration(seconds: 2));

      // Tasks from group A should be waiting, group B should be active
      expect(tq.numActiveWithGroup('B'), greaterThan(0));
      expect(tq.numActiveWithGroup('A'), lessThan(2)); // A-0 may be active

      // Wait for B to finish
      await tester.pump(const Duration(seconds: 10));
      expect(tq.numActiveWithGroup('B'), equals(0));

      // A should still be waiting
      expect(tq.numWaitingWithGroup('A'), equals(4));

      await tq.resumeAll(group: 'A');
      await tester.pump(const Duration(seconds: 1));
      expect(tq.numActiveWithGroup('A'), greaterThan(0));
    });

    queueTest('pauseAll by specific tasks', (tester) async {
      tq.maxConcurrent = 5;
      final tasksA = <DownloadTask>[];
      final tasksB = <DownloadTask>[];

      for (var n = 0; n < 5; n++) {
        var t = DownloadTask(taskId: 'A-$n', url: 'testUrl', group: 'A');
        tasksA.add(t);
        tq.add(t);
      }
      for (var n = 0; n < 5; n++) {
        var t = DownloadTask(taskId: 'B-$n', url: 'testUrl', group: 'B');
        tasksB.add(t);
        tq.add(t);
      }

      // Pause specific tasks from group A
      await tq.pauseAll(tasks: tasksA);

      await tester.pump(const Duration(seconds: 2));

      // Group B should be running, Group A should be paused
      expect(tq.numActiveWithGroup('B'), greaterThan(0));
      expect(tq.numActiveWithGroup('A'), lessThan(2)); // A-0 may be active

      await tq.resumeAll(tasks: tasksA);
      await tester.pump(const Duration(seconds: 2));
      expect(tq.numActiveWithGroup('A'), greaterThan(0));
    });
  });
}
