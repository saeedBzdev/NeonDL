// One browser-tab engine behind a small interface, so the in-app browser
// (browser_page.dart) runs on Android with webview_flutter (unchanged
// behaviour) and on Windows with WebView2 through flutter_inappwebview_windows
// (used directly, so Android gets no new native plugin).
//
// What the page needs: load / reload / history, run the link-scan script and
// receive its JSON (Android: JavaScript channel `NeonDL`; Windows: the script
// runs through evaluateJavascript and its result is delivered the same way),
// a navigation veto for download links, and (Windows only) WebView2 download
// starts reported through the DevTools protocol.
import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_inappwebview_platform_interface/flutter_inappwebview_platform_interface.dart' as iaw;
import 'package:flutter_inappwebview_windows/flutter_inappwebview_windows.dart' as iaw_win;
import 'package:material_ui/material_ui.dart';
import 'package:webview_flutter/webview_flutter.dart' as wf;
import 'package:webview_flutter_android/webview_flutter_android.dart' as wfa;

/// Callbacks a tab wires into its engine.
class WebEngineCallbacks {
  void Function(String url)? onPageStarted;
  void Function(int progress)? onProgress;
  void Function(String url)? onPageFinished;
  void Function(String url)? onUrlChange;

  /// The scan script's message (a JSON string).
  void Function(String message)? onMessage;

  /// Return false to stop the navigation (download links, magnets).
  bool Function(String url)? onNavigate;

  /// Windows: WebView2 is about to download [url] itself (Content-Disposition
  /// responses the URL check could not recognise). The engine already asked
  /// WebView2 to deny it when the DevTools protocol allows that.
  void Function(String url, String? suggestedName)? onDownload;
}

abstract class WebEngine {
  WebEngine(this.cb);
  final WebEngineCallbacks cb;

  /// An engine exists on this platform (Android/iOS webview_flutter, or
  /// Windows WebView2 plugin registered).
  static bool get available {
    if (Platform.isWindows) return iaw.InAppWebViewPlatform.instance != null;
    return wf.WebViewPlatform.instance != null;
  }

  /// Windows: the installed WebView2 runtime version, null when missing.
  /// Elsewhere returns 'system'.
  static Future<String?> runtimeVersion() async {
    if (!Platform.isWindows) return 'system';
    try {
      return await iaw_win.WindowsWebViewEnvironment.static().getAvailableVersion();
    } catch (_) {
      return null;
    }
  }

  factory WebEngine.create(WebEngineCallbacks cb) => Platform.isWindows ? _WinEngine(cb) : _AndroidEngine(cb);

  Future<void> loadUrl(String url);
  Future<void> loadFile(String path);
  Future<void> loadBlank();
  Future<void> reload();
  Future<bool> canGoBack();
  Future<void> goBack();
  Future<bool> canGoForward();
  Future<void> goForward();

  /// Runs [js]; whatever it passes to `NeonDL.postMessage(...)` arrives in
  /// [WebEngineCallbacks.onMessage].
  Future<void> runScript(String js);
  Future<String> userAgent();

  /// v1.9 per-tab User-Agent; null = the engine's default.
  Future<void> setUserAgent(String? ua);

  /// Android: the native WebView identifier (ad filter, desktop mode,
  /// chrome client in MainActivity). Null on Windows.
  int? get nativeId => null;
  Widget view(Key key);
}

// ------------------------------------------------------------------ Android
class _AndroidEngine extends WebEngine {
  _AndroidEngine(super.cb) {
    c = wf.WebViewController()
      ..setJavaScriptMode(wf.JavaScriptMode.unrestricted)
      ..addJavaScriptChannel('NeonDL', onMessageReceived: (m) => cb.onMessage?.call(m.message))
      ..setNavigationDelegate(wf.NavigationDelegate(
        onNavigationRequest: (r) =>
            (cb.onNavigate?.call(r.url) ?? true) ? wf.NavigationDecision.navigate : wf.NavigationDecision.prevent,
        onPageStarted: (u) => cb.onPageStarted?.call(u),
        onProgress: (p) => cb.onProgress?.call(p),
        onPageFinished: (u) => cb.onPageFinished?.call(u),
        onUrlChange: (ch) {
          if (ch.url != null) cb.onUrlChange?.call(ch.url!);
        },
      ));
  }
  late final wf.WebViewController c;

  @override
  Future<void> loadUrl(String url) => c.loadRequest(Uri.parse(url));
  @override
  Future<void> loadFile(String path) => c.loadFile(path);
  @override
  Future<void> loadBlank() => c.loadHtmlString('<html></html>');
  @override
  Future<void> reload() => c.reload();
  @override
  Future<bool> canGoBack() => c.canGoBack();
  @override
  Future<void> goBack() => c.goBack();
  @override
  Future<bool> canGoForward() => c.canGoForward();
  @override
  Future<void> goForward() => c.goForward();
  @override
  Future<void> runScript(String js) => c.runJavaScript(js);
  @override
  Future<String> userAgent() async => await c.getUserAgent() ?? '';
  @override
  Future<void> setUserAgent(String? ua) => c.setUserAgent(ua);
  @override
  int? get nativeId {
    final plat = c.platform;
    if (plat is wfa.AndroidWebViewController) {
      try {
        return plat.webViewIdentifier;
      } catch (_) {}
    }
    return null;
  }

  @override
  Widget view(Key key) => wf.WebViewWidget(key: key, controller: c);
}

// ------------------------------------------------------------------ Windows
class _WinEngine extends WebEngine {
  _WinEngine(super.cb) {
    _widget = iaw_win.WindowsInAppWebViewWidget(iaw_win.WindowsInAppWebViewWidgetCreationParams(
      initialSettings: iaw.InAppWebViewSettings(
        javaScriptEnabled: true,
        useShouldOverrideUrlLoading: true,
        isInspectable: false,
      ),
      onWebViewCreated: (controller) {
        _c = controller as iaw.PlatformInAppWebViewController;
        _setupDownloads();
        final p = List.of(_pending);
        _pending.clear();
        for (final f in p) {
          f();
        }
      },
      onLoadStart: (_, url) {
        if (url != null) cb.onPageStarted?.call(url.toString());
      },
      onProgressChanged: (_, p) => cb.onProgress?.call(p),
      onLoadStop: (_, url) => cb.onPageFinished?.call(url?.toString() ?? ''),
      onUpdateVisitedHistory: (_, url, _) {
        if (url != null) cb.onUrlChange?.call(url.toString());
      },
      shouldOverrideUrlLoading: (_, action) async {
        final u = action.request.url?.toString() ?? '';
        if (u.isEmpty) return iaw.NavigationActionPolicy.ALLOW;
        return (cb.onNavigate?.call(u) ?? true) ? iaw.NavigationActionPolicy.ALLOW : iaw.NavigationActionPolicy.CANCEL;
      },
    ));
  }

  late final iaw_win.WindowsInAppWebViewWidget _widget;
  iaw.PlatformInAppWebViewController? _c;
  final List<void Function()> _pending = [];
  String _ua = '';

  /// Runs [f] now, or as soon as the native view exists.
  Future<void> _when(Future<void> Function(iaw.PlatformInAppWebViewController c) f) {
    final c = _c;
    if (c != null) return f(c).catchError((_) {});
    final done = Completer<void>();
    _pending.add(() => f(_c!).catchError((_) {}).whenComplete(done.complete));
    return done.future;
  }

  /// WebView2 downloads on its own for responses with Content-Disposition.
  /// Ask it (DevTools protocol) to deny downloads but report them, so the
  /// page can hand them to NeonDL instead. Best effort: when the protocol
  /// call is refused, WebView2 keeps its own download flow.
  Future<void> _setupDownloads() async {
    final c = _c;
    if (c == null) return;
    void onEvent(dynamic data) {
      try {
        final m = data is Map ? data : jsonDecode('$data') as Map;
        final url = '${m['url'] ?? ''}';
        if (url.isEmpty) return;
        final name = m['suggestedFilename'] as String?;
        cb.onDownload?.call(url, name);
      } catch (_) {}
    }

    try {
      await c.callDevToolsProtocolMethod(
          methodName: 'Browser.setDownloadBehavior', parameters: {'behavior': 'deny', 'eventsEnabled': true});
      await c.addDevToolsProtocolEventListener(eventName: 'Browser.downloadWillBegin', callback: onEvent);
      return;
    } catch (_) {}
    try {
      await c.callDevToolsProtocolMethod(methodName: 'Page.enable', parameters: {});
      await c.callDevToolsProtocolMethod(methodName: 'Page.setDownloadBehavior', parameters: {'behavior': 'deny'});
      await c.addDevToolsProtocolEventListener(eventName: 'Page.downloadWillBegin', callback: onEvent);
    } catch (_) {}
  }

  @override
  Future<void> loadUrl(String url) =>
      _when((c) => c.loadUrl(urlRequest: iaw.URLRequest(url: iaw.WebUri(url))));
  @override
  Future<void> loadFile(String path) =>
      _when((c) => c.loadUrl(urlRequest: iaw.URLRequest(url: iaw.WebUri(Uri.file(path).toString()))));
  @override
  Future<void> loadBlank() => _when((c) => c.loadData(data: '<html></html>'));
  @override
  Future<void> reload() => _when((c) => c.reload());
  @override
  Future<bool> canGoBack() async {
    try {
      return await _c?.canGoBack() ?? false;
    } catch (_) {
      return false;
    }
  }

  @override
  Future<void> goBack() => _when((c) => c.goBack());
  @override
  Future<bool> canGoForward() async {
    try {
      return await _c?.canGoForward() ?? false;
    } catch (_) {
      return false;
    }
  }

  @override
  Future<void> goForward() => _when((c) => c.goForward());

  @override
  Future<void> runScript(String js) => _when((c) async {
        // The scan script calls NeonDL.postMessage(json): shadow NeonDL with a
        // local that captures the message and return it as the result.
        final wrapped = '(function(){var __r=null;var NeonDL={postMessage:function(m){__r=m;}};$js;return __r;})()';
        final r = await c.evaluateJavascript(source: wrapped);
        if (r == null) return;
        cb.onMessage?.call(r is String ? r : jsonEncode(r));
      });

  @override
  Future<String> userAgent() async {
    if (_ua.isNotEmpty) return _ua;
    final done = Completer<String>();
    await _when((c) async {
      final r = await c.evaluateJavascript(source: 'navigator.userAgent');
      _ua = r is String ? r : '';
      if (!done.isCompleted) done.complete(_ua);
    });
    if (!done.isCompleted) done.complete(_ua);
    return done.future;
  }

  @override
  Future<void> setUserAgent(String? ua) => _when((c) async {
        _ua = '';
        await c.setSettings(settings: iaw.InAppWebViewSettings(userAgent: ua ?? ''));
      });

  @override
  Widget view(Key key) => _WinView(key: key, widget: _widget);
}

/// Builds the platform widget once per tab (its build() creates the texture
/// view; rebuilding the same object keeps it).
class _WinView extends StatelessWidget {
  const _WinView({super.key, required this.widget});
  final iaw_win.WindowsInAppWebViewWidget widget;
  @override
  Widget build(BuildContext context) => widget.build(context);
}
