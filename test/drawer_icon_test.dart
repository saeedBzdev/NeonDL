// v1.5: the drawer header shows the app's glass-arrow PNG on a theme-adaptive
// card (his edit) instead of the bolt on a fixed gradient. Checks the asset is
// bundled and small, the tile follows the palette in light and dark
// backgrounds and in all three styles, and sits at the start edge in RTL.
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:neondl/core/models.dart';
import 'package:neondl/core/store.dart';
import 'package:neondl/l10n/l10n.dart';
import 'package:neondl/main.dart';
import 'package:neondl/services.dart';
import 'package:neondl/ui/home.dart';
import 'package:neondl/ui/theme.dart';

void main() {
  tearDown(() => L10n.lang = AppLang.fa);

  test('drawer icon asset is bundled, square and small', () async {
    final f = File('assets/icons/app-icon-glass-arrow.png');
    expect(f.existsSync(), isTrue);
    expect(f.lengthSync(), lessThan(80 * 1024));
    final bytes = f.readAsBytesSync();
    // PNG IHDR: width/height big-endian at offset 16/20.
    final bd = ByteData.sublistView(Uint8List.fromList(bytes));
    expect(bd.getUint32(16), bd.getUint32(20));
    expect(bd.getUint32(16), inInclusiveRange(144, 256));
  });

  Future<void> pumpDrawer(WidgetTester tester, {required String lang, required String bg, AppStyle style = AppStyle.neon}) async {
    final ms = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    for (final ch in ['neondl/notify', 'neondl/system', 'flutter_foreground_task/methods', 'plugins.flutter.io/path_provider', 'io.material.plugins/dynamic_color']) {
      ms.setMockMethodCallHandler(MethodChannel(ch), (_) async => null);
    }
    L10n.lang = AppLang.values.firstWhere((l) => l.name == lang);
    final s = Services.I;
    s.manager.store = Store(Directory.systemTemp.createTempSync('drawer').path);
    s.manager.settings = AppSettings(saveDir: '/tmp', language: lang, background: bg, style: style);
    s.manager.tasks.clear();
    await tester.binding.setSurfaceSize(const Size(500, 1000));
    await tester.pumpWidget(NeonDlApp(services: s, skipStartup: true, initialSection: Section.downloads));
    await tester.pump();
    tester.firstState<ScaffoldState>(find.byType(Scaffold)).openDrawer();
    for (var i = 0; i < 6; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
  }

  BoxDecoration tileOf(WidgetTester tester) {
    final c = tester.widget<Container>(find.ancestor(of: find.byKey(const Key('drawer-app-icon')), matching: find.byType(Container)).first);
    return c.decoration! as BoxDecoration;
  }

  for (final style in AppStyle.values) {
    for (final bg in ['light', 'navy', 'amoled']) {
      testWidgets('drawer tile follows the palette: ${style.name} / $bg', (tester) async {
        await pumpDrawer(tester, lang: 'en', bg: bg, style: style);
        expect(find.byKey(const Key('drawer-app-icon')), findsOneWidget);
        expect(find.text('NeonDL · v1.5'), findsOneWidget);
        final ctx = tester.element(find.byKey(const Key('drawer-app-icon')));
        final p = ctx.pal;
        final d = tileOf(tester);
        expect(d.color, p.card);
        expect(d.gradient, isNull);
        final brightness = Theme.of(ctx).brightness;
        expect(brightness, bg == 'light' ? Brightness.light : Brightness.dark);
      });
    }
  }

  testWidgets('drawer header is mirrored in RTL (fa): icon at the right of the title', (tester) async {
    await pumpDrawer(tester, lang: 'fa', bg: 'navy');
    final icon = tester.getCenter(find.byKey(const Key('drawer-app-icon')));
    final title = tester.getCenter(find.text('NeonDL · v1.5'));
    expect(icon.dx, greaterThan(title.dx));
  });

  testWidgets('drawer header in LTR (en): icon at the left of the title', (tester) async {
    await pumpDrawer(tester, lang: 'en', bg: 'light');
    final icon = tester.getCenter(find.byKey(const Key('drawer-app-icon')));
    final title = tester.getCenter(find.text('NeonDL · v1.5'));
    expect(icon.dx, lessThan(title.dx));
  });

  test('asset decodes as RGBA with transparent corners', () async {
    final bytes = File('assets/icons/app-icon-glass-arrow.png').readAsBytesSync();
    final codec = await ui.instantiateImageCodec(bytes);
    final img = (await codec.getNextFrame()).image;
    final px = (await img.toByteData(format: ui.ImageByteFormat.rawRgba))!;
    expect(px.getUint8(3), 0, reason: 'top-left alpha');
    expect(px.getUint8(px.lengthInBytes - 1), 0, reason: 'bottom-right alpha');
  });
}
