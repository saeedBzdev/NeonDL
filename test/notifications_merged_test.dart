// v1.4: ONE ongoing notification. While downloads run, the merged progress
// notification is posted into the foreground-service slot (id 4242); one
// active task -> its own Pause/Cancel, several -> Pause all (+ Resume all).
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:neondl/core/manager.dart';
import 'package:neondl/core/models.dart';
import 'package:neondl/l10n/l10n.dart';
import 'package:neondl/notifications.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const ch = MethodChannel('neondl/notify');
  late List<MethodCall> calls;
  late DownloadManager m;
  late DownloadNotifications n;

  DownloadTask task(String id, TaskStatus st, {int done = 50, int total = 100}) => DownloadTask(
      id: id, url: 'https://e.com/$id.zip', fileName: '$id.zip', saveDir: '/tmp', status: st)
    ..downloadedBytes = done
    ..totalBytes = total;

  Iterable<Map> progressCalls() => calls.where((c) => c.method == 'progress').map((c) => c.arguments as Map);
  Map lastMerged() => progressCalls().lastWhere((a) => a['merged'] == true);
  Future<void> wait() => Future<void>.delayed(const Duration(milliseconds: 1000));

  setUp(() async {
    L10n.lang = AppLang.en;
    calls = [];
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(ch, (c) async {
      calls.add(c);
      return c.method == 'enabled' ? true : null;
    });
    m = DownloadManager();
    n = DownloadNotifications(m);
  });

  tearDown(() {
    n.dispose();
    L10n.lang = AppLang.fa;
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(ch, null);
  });

  test('one active download -> merged slot with its own Pause/Cancel', () async {
    m.tasks.add(task('a', TaskStatus.downloading));
    await n.start();
    final a = lastMerged();
    expect(a['fgsId'], DownloadNotifications.fgsNotificationId);
    expect(a['id'], 'a');
    expect(a['title'], 'a.zip');
    expect(a['percent'], 50);
    expect(a.containsKey('pauseAll'), isFalse);
    expect(a.containsKey('resumeAll'), isFalse);
    // No per-task (non-merged) progress row while it runs.
    expect(progressCalls().where((x) => x['merged'] != true), isEmpty);
  });

  test('several actives -> aggregate with Pause all; paused ones add Resume all (throttled update is not lost)',
      () async {
    m.tasks.add(task('a', TaskStatus.downloading));
    await n.start();
    m.tasks
      ..add(task('b', TaskStatus.downloading, done: 0, total: 100))
      ..add(task('c', TaskStatus.paused));
    m.notify(); // inside the 900 ms throttle: must be posted by the trailing timer
    await wait();
    final a = lastMerged();
    expect(a['id'], 'all');
    expect(a['percent'], 25); // (50 + 0) / (100 + 100)
    expect(a['pauseAll'], 'Pause all');
    expect(a['resumeAll'], 'Resume all');
  });

  test('single active with another paused download also offers Resume all', () async {
    m.tasks
      ..add(task('a', TaskStatus.downloading))
      ..add(task('p', TaskStatus.paused));
    await n.start();
    final a = lastMerged();
    expect(a['id'], 'a');
    expect(a.containsKey('pauseAll'), isFalse);
    expect(a['resumeAll'], 'Resume all');
  });

  test('when nothing runs the slot is released and a paused task gets its own row', () async {
    m.tasks.add(task('a', TaskStatus.downloading));
    await n.start();
    calls.clear();
    m.tasks.single.status = TaskStatus.paused;
    m.notify();
    expect(calls.where((c) => c.method == 'cancelSlot').map((c) => (c.arguments as Map)['id']),
        [DownloadNotifications.fgsNotificationId]);
    final row = progressCalls().single;
    expect(row['merged'], isNot(true));
    expect(row['id'], 'a');
    expect(row['paused'], isTrue);
  });

  test('Pause all action reaches the manager', () async {
    m.tasks
      ..add(task('a', TaskStatus.downloading))
      ..add(task('b', TaskStatus.downloading));
    await n.start();
    await n.handleAction('pauseAll', 'all');
    expect(m.tasks.every((t) => t.status == TaskStatus.paused), isTrue);
  });
}
