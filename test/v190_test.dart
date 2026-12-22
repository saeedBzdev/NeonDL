// v1.9.0: slow-part rescue planning, DoH settings, AdBlock list, animated
// segmented bar, new settings (+ their Settings switches). Network tests are
// in v190_net_test.dart.
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:neondl/core/adblock.dart';
import 'package:neondl/core/models.dart';
import 'package:neondl/core/net.dart';
import 'package:neondl/core/segments.dart';
import 'package:neondl/core/store.dart';
import 'package:neondl/l10n/l10n.dart';
import 'package:neondl/main.dart';
import 'package:neondl/services.dart';
import 'package:neondl/ui/home.dart';
import 'package:neondl/ui/settings_page.dart';
import 'package:neondl/ui/theme.dart';
import 'package:neondl/widget_bridge.dart';

const mb = 1024 * 1024;

void main() {
  tearDown(() {
    L10n.lang = AppLang.fa;
  });

  // ================================================================ rescue: planning
  group('planRescue', () {
    Segment seg(int s, int e, [int done = 0]) => Segment(s, e, done);

    test('splits the slow part by speed so both connections finish together', () {
      final slow = seg(0, 10 * mb - 1, mb);
      final fast = seg(10 * mb, 20 * mb - 1, 9 * mb);
      final plan = planRescue([slow, fast], {}, {slow: 100 * 1024, fast: 900 * 1024}, freeSpeed: 900 * 1024)!;
      expect(plan.index, 0);
      final rem = 9 * mb;
      // slow keeps rem * 100 / (100 + 900) = 10 %
      expect(plan.splitAt, mb + (rem * 0.1).floor());
      final n = applyRescue(slow, plan.splitAt);
      expect(slow.end, plan.splitAt - 1);
      expect(n.start, plan.splitAt);
      expect(n.end, 10 * mb - 1);
      expect(segmentsCover([slow, fast, n], 20 * mb), isTrue);
    });

    test('uses the live position (bytes in flight), not only the durable one', () {
      final s = seg(0, 8 * mb - 1, 0);
      final f = seg(8 * mb, 16 * mb - 1, 8 * mb - 10);
      final plan = planRescue([s, f], {s: 2 * mb}, {s: 50 * 1024}, freeSpeed: mb)!;
      expect(plan.splitAt, greaterThan(2 * mb));
      expect(plan.splitAt, lessThan(8 * mb));
    });

    test('nothing slow, too little left, or not measured yet: no rescue', () {
      final a = seg(0, 10 * mb - 1), b = seg(10 * mb, 20 * mb - 1);
      expect(planRescue([a, b], {}, {a: 800 * 1024, b: 900 * 1024}, freeSpeed: 1000 * 1024), isNull);
      final small = seg(0, mb ~/ 2);
      expect(planRescue([small], {}, {small: 1}, freeSpeed: mb), isNull);
      expect(planRescue([a, b], {}, {}, freeSpeed: mb), isNull); // not measured
      expect(planRescue([a], {}, {a: 1000}), isNull); // only itself: it is the average
    });

    test('a stalled connection (0 B/s) hands over almost everything', () {
      final s = seg(0, 4 * mb - 1);
      final plan = planRescue([s], {}, {s: 0}, freeSpeed: 2 * mb)!;
      expect(plan.splitAt, kRescueMinKeep);
    });

    test('picks the part with the longest time left', () {
      final a = seg(0, 4 * mb - 1), b = seg(4 * mb, 12 * mb - 1);
      final plan = planRescue([a, b], {}, {a: 100 * 1024, b: 120 * 1024}, freeSpeed: 2 * mb)!;
      expect(plan.index, 1); // 8 MB at 120 KB/s is longer than 4 MB at 100 KB/s
    });
  });

  // ================================================================ AdBlock
  group('AdBlock list', () {
    test('parses hosts files, AdBlock domain rules and plain domains', () {
      final s = parseBlockList('''
# comment
! adblock comment
[Adblock Plus 2.0]
127.0.0.1 localhost
0.0.0.0 ads.example.com
127.0.0.1  tracker.example.net # trailing comment
||popunder.example.org^
||cdn.example.io^\$third-party
||example.com/path/ad.js
@@||good.example.com^
example.com##.banner
plain-host.example
not a host
''');
      expect(s, {'ads.example.com', 'tracker.example.net', 'popunder.example.org', 'cdn.example.io', 'plain-host.example'});
    });

    test('a listed domain blocks its sub-domains, never a bare TLD', () {
      final l = {'doubleclick.net', 'ads.example.com'};
      expect(hostBlocked('doubleclick.net', l), isTrue);
      expect(hostBlocked('securepubads.g.doubleclick.net', l), isTrue);
      expect(hostBlocked('x.ads.example.com', l), isTrue);
      expect(hostBlocked('example.com', l), isFalse);
      expect(hostBlocked('notdoubleclick.net', l), isFalse);
      expect(hostBlocked('net', {'net'}), isFalse);
    });

    test('first-party requests are never blocked', () {
      final l = {'ads.example.co.uk', 'adnetwork.com'};
      expect(siteOf('www.bbc.co.uk'), 'bbc.co.uk');
      expect(siteOf('a.b.example.com'), 'example.com');
      expect(siteOf('dl.site.ac.ir'), 'site.ac.ir');
      expect(shouldBlockUrl('https://cdn.adnetwork.com/x.js', 'https://news.site/a', l), isTrue);
      expect(shouldBlockUrl('https://cdn.adnetwork.com/x.js', 'https://www.adnetwork.com/', l), isFalse);
      expect(shouldBlockUrl('https://ads.example.co.uk/p', 'https://www.example.co.uk/', l), isFalse);
      expect(shouldBlockUrl('magnet:?xt=urn:btih:abc', 'https://news.site/', l), isFalse);
      expect(shouldBlockNavigation('https://adnetwork.com/pop', 'https://downloads.site/file', l), isTrue);
    });

    test('bundled asset parses to a few thousand hosts and blocks the big networks', () {
      final hosts = {...parseBlockList(File('assets/adblock/hosts.txt').readAsStringSync()), ...kExtraAdHosts};
      expect(hosts.length, greaterThan(3000));
      for (final h in ['pagead2.googlesyndication.com', 'ad.doubleclick.net', 'popads.net', 'cdn.taboola.com']) {
        expect(hostBlocked(h, hosts), isTrue, reason: h);
      }
      for (final h in ['github.com', 'www.google.com', 'dl.google.com', 'telegram.org']) {
        expect(hostBlocked(h, hosts), isFalse, reason: h);
      }
    });
  });

  // ================================================================ settings model
  test('settings: v1.9 defaults, JSON round trip, old files', () {
    final d = AppSettings();
    expect([d.slowRescue, d.adBlock, d.browserDark, d.dohMode, d.overlay], [true, false, false, 'off', false]);
    final s = AppSettings(slowRescue: false, adBlock: true, browserDark: true, dohMode: 'custom', dohUrl: 'https://d/q', overlay: true);
    final r = AppSettings.fromJson(jsonDecode(jsonEncode(s.toJson())));
    expect([r.slowRescue, r.adBlock, r.browserDark, r.dohMode, r.dohUrl, r.overlay], [false, true, true, 'custom', 'https://d/q', true]);
    final old = AppSettings.fromJson({'threads': 4});
    expect([old.slowRescue, old.adBlock, old.dohMode, old.overlay], [true, false, 'off', false]);
    expect(AppSettings.fromJson({'doh': 'weird'}).dohMode, 'off');
  });

  test('widget payload carries the floating-window labels', () {
    L10n.lang = AppLang.en;
    final labels = HomeWidgetBridge.buildPayload(Services.I.manager)['labels'] as Map;
    expect(labels['addClip'], 'Add from clipboard');
    expect(labels['minimize'], 'Minimize');
  });

  // ================================================================ animated bar
  testWidgets('segmented bar animates smoothly while downloading, jumps when paused, idles when done', (tester) async {
    Future<void> show(List<double> parts, {bool active = true}) => tester.pumpWidget(MaterialApp(
        theme: ThemeData(extensions: const [Palette.navy]),
        home: Scaffold(body: Center(child: SizedBox(width: 300, child: TaskProgressBar(.2, parts: parts, active: active))))));
    double fill(int i) => tester
        .widget<FractionallySizedBox>(find.descendant(of: find.byKey(ValueKey('seg-$i')), matching: find.byType(FractionallySizedBox)))
        .widthFactor!;

    await show([.1, .3]);
    expect(fill(0), closeTo(.1, 1e-9)); // first frame: no animation from zero
    await show([.5, .3]);
    expect(fill(0), closeTo(.1, .01));
    await tester.pump(const Duration(milliseconds: 300));
    expect(fill(0), greaterThan(.1));
    expect(fill(0), lessThan(.5));
    expect(fill(1), closeTo(.3, 1e-9));
    await tester.pump(SegmentedNeonBar.step);
    expect(fill(0), closeTo(.5, 1e-9));
    expect(tester.binding.hasScheduledFrame, isFalse); // nothing ticks between updates

    await show([.8, .3], active: false); // paused: jump, no ticker
    expect(fill(0), closeTo(.8, 1e-9));
    expect(tester.binding.hasScheduledFrame, isFalse);
  });

  // ================================================================ settings UI
  Future<Services> pumpSettings(WidgetTester tester) async {
    L10n.lang = AppLang.en;
    final s = Services.I;
    s.manager.store = Store(Directory.systemTemp.createTempSync('v190').path);
    s.manager.settings = AppSettings(saveDir: '/tmp', language: 'en', background: 'navy');
    s.manager.tasks.clear();
    await tester.binding.setSurfaceSize(const Size(420, 900));
    await tester.pumpWidget(NeonDlApp(key: UniqueKey(), services: s, skipStartup: true, initialSection: Section.settings));
    await tester.pump();
    return s;
  }

  Future<void> tapSwitch(WidgetTester tester, String key) async {
    final sw = find.byKey(ValueKey(key));
    await tester.scrollUntilVisible(sw, 200, scrollable: find.descendant(of: find.byType(SettingsPage), matching: find.byType(Scrollable)).first);
    await tester.ensureVisible(sw);
    await tester.pump();
    await tester.runAsync(() async {
      await tester.tap(sw);
      await Future.delayed(const Duration(milliseconds: 100));
    });
    await tester.pump();
  }

  testWidgets('settings: slow-part rescue, ad blocker and dark pages switches persist', (tester) async {
    final s = await pumpSettings(tester);
    expect(s.manager.settings.slowRescue, isTrue);
    await tapSwitch(tester, 'slow-rescue');
    expect(find.text('Slow-part rescue'), findsOneWidget);
    expect(s.manager.settings.slowRescue, isFalse);
    // v1.9.1: AdBlock is off by default; the switch turns it on.
    expect(s.manager.settings.adBlock, isFalse);
    await tapSwitch(tester, 'adblock');
    expect(s.manager.settings.adBlock, isTrue);
    await tapSwitch(tester, 'browser-dark');
    expect(s.manager.settings.browserDark, isTrue);
    expect(find.text('Dark web pages'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('settings: DoH picker shows a custom URL field only for "Custom URL"', (tester) async {
    final s = await pumpSettings(tester);
    final dd = find.byKey(const ValueKey('doh-mode'));
    await tester.scrollUntilVisible(dd, 200, scrollable: find.descendant(of: find.byType(SettingsPage), matching: find.byType(Scrollable)).first);
    expect(find.text('Secure DNS (DoH)'), findsOneWidget);
    await tester.ensureVisible(dd);
    await tester.pump();
    expect(find.byKey(const ValueKey('doh-url')), findsNothing);
    await tester.tap(dd);
    await tester.pumpAndSettle();
    await tester.runAsync(() async {
      await tester.tap(find.text('Custom URL').last);
      await Future.delayed(const Duration(milliseconds: 100));
    });
    await tester.pumpAndSettle();
    expect(s.manager.settings.dohMode, 'custom');
    expect(find.byKey(const ValueKey('doh-url')), findsOneWidget);
    expect(dohResolver, isNull); // no valid custom URL yet -> system DNS
  });
}
