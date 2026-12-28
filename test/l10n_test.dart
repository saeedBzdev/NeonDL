import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:neondl/core/fmt.dart';
import 'package:neondl/core/models.dart';
import 'package:neondl/core/store.dart';
import 'package:neondl/l10n/l10n.dart';
import 'package:neondl/l10n/translations.dart';
import 'package:neondl/main.dart';
import 'package:neondl/services.dart';
import 'package:neondl/ui/home.dart';

void main() {
  tearDown(() => L10n.lang = AppLang.fa);

  group('tr()', () {
    test('Persian is the source language and the default', () {
      L10n.lang = AppLang.fa;
      expect(tr('تنظیمات'), 'تنظیمات');
      expect(L10n.direction, TextDirection.rtl);
    });

    test('switching language changes strings, direction and digits', () {
      L10n.lang = AppLang.en;
      expect(tr('تنظیمات'), 'Settings');
      expect(L10n.direction, TextDirection.ltr);
      expect(fa(1405), '1405');
      L10n.lang = AppLang.ar;
      expect(tr('تنظیمات'), 'الإعدادات');
      expect(L10n.direction, TextDirection.rtl);
      expect(fa(12), '١٢');
      L10n.lang = AppLang.zh;
      expect(tr('تنظیمات'), '设置');
      expect(L10n.direction, TextDirection.ltr);
      L10n.lang = AppLang.fa;
      expect(fa(12), '۱۲');
    });

    test('placeholders are filled in every language', () {
      for (final l in AppLang.values) {
        L10n.lang = l;
        final s = tr('{n} لینک پیدا شد', {'n': 7});
        expect(s, contains('7'));
        expect(s, isNot(contains('{n}')));
      }
    });

    test('language codes round-trip and unknown codes fall back to the app default (en)', () {
      for (final l in AppLang.values) {
        expect(langFromCode(l.name), l);
      }
      // v2.0: the default app language is English (AppSettings default), so
      // unknown / missing codes fall back to en, not fa.
      expect(langFromCode('de'), AppLang.en);
      expect(langFromCode(null), AppLang.en);
    });

    test('every tr() string used in lib/ has en/ar/zh translations', () {
      final missing = <String>{};
      final re = RegExp(r"(?<![\w])tr\('((?:[^'\\\n]|\\.)*)'");
      for (final f in Directory('lib').listSync(recursive: true).whereType<File>()) {
        if (!f.path.endsWith('.dart') || f.path.endsWith('translations.dart')) continue;
        for (final m in re.allMatches(f.readAsStringSync())) {
          final k = m.group(1)!.replaceAll(r'\n', '\n');
          if (!kTranslations.containsKey(k)) missing.add('${f.path}: $k');
        }
      }
      expect(missing, isEmpty);
      for (final e in kTranslations.entries) {
        expect(e.value.length, 3, reason: e.key);
        for (final t in e.value) {
          expect(t.trim(), isNotEmpty, reason: e.key);
        }
      }
    });

    test('settings persist the language (and migrate v1.0 theme)', () {
      final s = AppSettings.fromJson(AppSettings(language: 'zh', style: AppStyle.glass, background: 'sunset').toJson());
      expect(s.language, 'zh');
      expect(s.style, AppStyle.glass);
      expect(s.background, 'sunset');
      final old = AppSettings.fromJson({'theme': 'amoled', 'ua': 'NeonDL/1.0 (Linux; Android)'});
      expect(old.language, 'fa');
      expect(old.style, AppStyle.neon);
      expect(old.background, 'amoled');
      expect(old.userAgent, kDefaultUA);
    });

    test('built-in NeonDL UAs up to 1.5 migrate to the current default; custom ones stay', () {
      expect(kDefaultUA, 'NeonDL/1.6 (Linux; Android)');
      for (final v in ['1.0', '1.1', '1.2', '1.3', '1.4', '1.5']) {
        expect(AppSettings.fromJson({'ua': 'NeonDL/$v (Linux; Android)'}).userAgent, kDefaultUA, reason: v);
      }
      expect(AppSettings.fromJson({'ua': 'NeonDL/1.3 custom'}).userAgent, 'NeonDL/1.3 custom');
      expect(AppSettings.fromJson({'ua': 'Mozilla/5.0 X'}).userAgent, 'Mozilla/5.0 X');
    });
  });

  /// Lets the settings file write (real IO) finish, then rebuilds.
  Future<void> settle(WidgetTester tester) async {
    for (var i = 0; i < 25; i++) {
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 20)));
      await tester.pump();
    }
  }

  testWidgets('switching the language in settings applies instantly (texts + RTL/LTR)', (tester) async {
    final ms = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    for (final ch in ['neondl/system', 'neondl/notify', 'flutter_foreground_task/methods', 'plugins.flutter.io/path_provider', 'io.material.plugins/dynamic_color']) {
      ms.setMockMethodCallHandler(MethodChannel(ch), (_) async => null);
    }
    final s = Services.I;
    s.manager.store = Store(Directory.systemTemp.createTempSync('l10n').path);
    // Start in Persian (since v1.6 a fresh install defaults to English).
    s.manager.settings = AppSettings(saveDir: '/tmp', language: 'fa');
    await tester.pumpWidget(NeonDlApp(services: s, skipStartup: true, initialSection: Section.settings));
    await tester.pump();
    expect(find.text('تنظیمات'), findsWidgets);
    expect(Directionality.of(tester.element(find.text('تنظیمات').first)), TextDirection.rtl);

    // Tap "English" in the language picker.
    await tester.tap(find.byKey(const ValueKey('lang-en')));
    await settle(tester);
    expect(s.manager.settings.language, 'en');
    expect(find.text('Settings'), findsWidgets);
    expect(find.text('تنظیمات'), findsNothing);
    expect(Directionality.of(tester.element(find.text('Settings').first)), TextDirection.ltr);

    // Chinese, then Arabic (RTL again)
    await tester.tap(find.byKey(const ValueKey('lang-zh')));
    await settle(tester);
    expect(find.text('设置'), findsWidgets);
    await tester.tap(find.byKey(const ValueKey('lang-ar')));
    await settle(tester);
    expect(find.text('الإعدادات'), findsWidgets);
    expect(Directionality.of(tester.element(find.text('الإعدادات').first)), TextDirection.rtl);
  });
}
