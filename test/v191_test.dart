// v1.9.1: browser crash fix (AdBlock hook) + AdBlock off by default.
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:neondl/core/models.dart';

void main() {
  group('AdBlock is off by default', () {
    test('fresh settings and old files without the key', () {
      expect(AppSettings().adBlock, isFalse);
      expect(AppSettings.fromJson({'threads': 4}).adBlock, isFalse);
    });

    test('1.9.0 test builds (always saved adBlock: true) end up off', () {
      expect(AppSettings.fromJson({'adBlock': true}).adBlock, isFalse);
    });

    test('turning it on survives a save / load and a backup round trip', () {
      final s = AppSettings()..adBlock = true;
      final j = s.toJson();
      expect(j['adBlockOn'], isTrue);
      expect(j.containsKey('adBlock'), isFalse);
      expect(AppSettings.fromJson(jsonDecode(jsonEncode(j))).adBlock, isTrue);
      expect(AppSettings.fromJson(jsonDecode(jsonEncode(AppSettings().toJson()))).adBlock, isFalse);
    });
  });

  // The native hook cannot run in a Dart test, so these guard the source
  // against the 1.9.0 crash coming back: webview_flutter_android's WebView
  // throws AssertionError for any chrome client that is not its own
  // SecureWebChromeClient, and an Error is not an Exception.
  group('native AdBlock hook (AdBlockWeb.kt) stays crash-safe', () {
    final kt = File('android/app/src/main/kotlin/com/neondl/neondl/AdBlockWeb.kt').readAsStringSync();
    final main = File('android/app/src/main/kotlin/com/neondl/neondl/MainActivity.kt').readAsStringSync();

    test('pop-up filter extends the plugin SecureWebChromeClient, never a plain WebChromeClient', () {
      expect(kt, contains(') : WebChromeClientProxyApi.SecureWebChromeClient()'));
      expect(RegExp(r':\s*WebChromeClient\(\)').hasMatch(kt), isFalse);
      // Wrapped only when the WebView's current chrome client is the plugin type.
      expect(kt, contains('is WebChromeClientProxyApi.SecureWebChromeClient -> wv.webChromeClient = BlockingChrome('));
      // The wrapped client still gets the WebViewClient used for window.open.
      expect(kt, contains('inner.setWebViewClient(webViewClient)'));
    });

    test('hooks catch Throwable and restore the plugin clients', () {
      expect(kt, isNot(contains('catch (_: Exception)')));
      expect(RegExp(r'catch \(\w+: Throwable\)').allMatches(kt).length, greaterThanOrEqualTo(6));
      expect(kt, contains('wv.webViewClient = origClient'));
      expect(kt, contains('wv.webChromeClient = origChrome'));
      expect(main, contains('"browserAttach" -> result.success(try {'));
      expect(main, contains('"browserDesktop" -> result.success(try {'));
    });

    test('nothing is installed while AdBlock is off', () {
      expect(kt, contains('if (existing == null && !enabled) return false'));
      final page = File('lib/ui/browser_page.dart').readAsStringSync();
      expect(page, contains('if (!_adBlock && !tab.hooked) return;'));
    });
  });
}
