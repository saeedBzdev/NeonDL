import 'dart:async';
import 'dart:convert';

import 'package:material_ui/material_ui.dart';
import 'package:webview_flutter/webview_flutter.dart';

import '../core/links.dart';
import '../services.dart';
import 'add_sheet.dart';
import 'theme.dart';
import '../l10n/l10n.dart';

const _scanJs = r'''
(function(){try{
 var exts=/\.(mp4|mkv|webm|avi|mov|flv|m4v|3gp|wmv|mp3|m4a|aac|flac|wav|ogg|opus|pdf|docx?|xlsx?|pptx?|epub|txt|csv|zip|rar|7z|tar|gz|tgz|bz2|xz|iso|apk|exe|msi|dmg|deb|m3u8|torrent)(\?|#|$)/i;
 var out={};
 function add(u){ if(!u||u.indexOf('blob:')===0||u.indexOf('data:')===0) return; try{u=new URL(u,location.href).href}catch(e){return} out[u]=1; }
 document.querySelectorAll('a[href]').forEach(function(a){ if(exts.test(a.href)||a.hasAttribute('download')) add(a.href); });
 document.querySelectorAll('video,audio,source,track').forEach(function(v){ add(v.src); add(v.currentSrc); });
 document.querySelectorAll('a[href^="magnet:"]').forEach(function(a){ out[a.href]=1; });
 try{ performance.getEntriesByType('resource').forEach(function(e){ if(exts.test(e.name)) add(e.name); }); }catch(e){}
 NeonDL.postMessage(JSON.stringify({u:Object.keys(out),c:document.cookie,t:document.title}));
}catch(e){}})();
''';

class FoundFile {
  final String url;
  final LinkType type;
  final String page;
  FoundFile(this.url, this.type, this.page);
}

/// One browser tab: its own WebView, address field, found-file list and
/// navigation state. Tabs stay alive while hidden (IndexedStack), so
/// switching tabs never reloads the page.
class _Tab {
  late final WebViewController controller;
  final addr = TextEditingController();
  final Map<String, FoundFile> found = {};
  String cookies = '';
  String ua = '';
  String page = '';
  int progress = 100;
  String? lastNav;
  DateTime lastNavAt = DateTime(2000);
  final Set<String> started = {};
}

class BrowserPage extends StatefulWidget {
  final Services services;
  final String? initialUrl;
  final String? localFile; // offline archive
  const BrowserPage({super.key, required this.services, this.initialUrl, this.localFile});
  @override
  State<BrowserPage> createState() => _BrowserPageState();
}

class _BrowserPageState extends State<BrowserPage> {
  final List<_Tab> _tabs = [];
  int _active = 0;
  Timer? _scan;

  static const _maxTabs = 10;

  bool get _available => WebViewPlatform.instance != null;
  _Tab get _tab => _tabs[_active];

  @override
  void initState() {
    super.initState();
    if (!_available) return;
    _newTab(initialUrl: widget.initialUrl, localFile: widget.localFile);
    _scan = Timer.periodic(const Duration(seconds: 4), (_) => _runScan());
  }

  @override
  void dispose() {
    _scan?.cancel();
    for (final t in _tabs) {
      t.addr.dispose();
    }
    super.dispose();
  }

  _Tab _newTab({String? initialUrl, String? localFile}) {
    final tab = _Tab();
    final c = WebViewController()
      ..setJavaScriptMode(JavaScriptMode.unrestricted)
      ..addJavaScriptChannel('NeonDL', onMessageReceived: (m) => _onJs(tab, m))
      ..setNavigationDelegate(NavigationDelegate(
        onNavigationRequest: (r) => _onNav(tab, r),
        onPageStarted: (u) {
          tab.started.add(u);
          setState(() {
            tab.page = u;
            tab.addr.text = u;
          });
        },
        onProgress: (p) => setState(() => tab.progress = p),
        onPageFinished: (u) {
          setState(() => tab.progress = 100);
          _runScan();
        },
        onUrlChange: (ch) {
          if (ch.url != null) setState(() => tab.addr.text = tab.page = ch.url!);
        },
      ));
    tab.controller = c;
    c.getUserAgent().then((v) => tab.ua = v ?? '');
    _tabs.add(tab);
    _active = _tabs.length - 1;
    if (localFile != null) {
      c.loadFile(localFile);
    } else {
      _goTab(tab, initialUrl ?? 'https://duckduckgo.com/');
    }
    return tab;
  }

  void _addTab() {
    if (_tabs.length >= _maxTabs) {
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(tr('حداکثر ۱۰ تب باز است'))));
      return;
    }
    setState(() => _newTab());
  }

  void _closeTab(int i) {
    final closed = _tabs[i];
    if (_tabs.length == 1) {
      // Never leave the browser empty: replace the last tab with a fresh one.
      setState(() {
        _tabs.removeAt(i);
        _newTab();
      });
    } else {
      setState(() {
        _tabs.removeAt(i);
        if (i < _active) _active--;
        if (_active >= _tabs.length) _active = _tabs.length - 1;
      });
    }
    // Stop the closed page (media, timers) and free its address field once
    // the frame without it is built.
    try {
      closed.controller.loadHtmlString('<html></html>').catchError((_) {});
    } catch (_) {}
    WidgetsBinding.instance.addPostFrameCallback((_) => closed.addr.dispose());
  }

  void _runScan() {
    if (_tabs.isEmpty) return;
    _tab.controller.runJavaScript(_scanJs).catchError((_) {});
  }

  void _onJs(_Tab tab, JavaScriptMessage m) {
    try {
      final j = jsonDecode(m.message) as Map;
      tab.cookies = (j['c'] ?? '') as String;
      var changed = false;
      for (final u in (j['u'] as List).cast<String>()) {
        if (!tab.found.containsKey(u)) {
          tab.found[u] = FoundFile(u, classify(u), tab.page);
          changed = true;
        }
      }
      if (changed && mounted) setState(() {});
    } catch (_) {}
  }

  NavigationDecision _onNav(_Tab tab, NavigationRequest r) {
    final u = r.url;
    if (u.startsWith('magnet:')) {
      tab.found[u] = FoundFile(u, LinkType.torrent, tab.page);
      _offer(tab, u);
      return NavigationDecision.prevent;
    }
    if (!(u.startsWith('http://') || u.startsWith('https://') || u.startsWith('file://'))) {
      return NavigationDecision.prevent;
    }
    final now = DateTime.now();
    // Android reports a download (Content-Disposition / non-page response) as a
    // second navigation to the same URL that never started loading as a page.
    final repeated = u == tab.lastNav && now.difference(tab.lastNavAt).inSeconds < 20 && !tab.started.contains(u);
    tab.lastNav = u;
    tab.lastNavAt = now;
    if (isDownloadable(u) && classify(u) != LinkType.image || repeated) {
      tab.found[u] = FoundFile(u, classify(u), tab.page);
      _offer(tab, u);
      return NavigationDecision.prevent;
    }
    return NavigationDecision.navigate;
  }

  void _offer(_Tab tab, String url) {
    if (!mounted) return;
    setState(() {});
    _download(tab, url);
  }

  void _download(_Tab tab, String url) {
    if (url.startsWith('magnet:')) {
      widget.services.manager.addUrls([url], startNow: true);
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(tr('مگنت به دانلودها اضافه شد'))));
      return;
    }
    showAddSheet(context, widget.services,
        url: url, headers: {if (tab.page.startsWith('http')) 'Referer': tab.page}, cookies: tab.cookies, userAgent: tab.ua.isEmpty ? null : tab.ua);
  }

  void _go(String text) => _goTab(_tab, text);

  void _goTab(_Tab tab, String text) {
    var t = text.trim();
    if (t.isEmpty) return;
    if (!t.contains('://')) {
      t = t.contains('.') && !t.contains(' ') ? 'https://$t' : 'https://duckduckgo.com/?q=${Uri.encodeQueryComponent(t)}';
    }
    tab.controller.loadRequest(Uri.parse(t));
  }

  String _tabLabel(_Tab tab) {
    final host = Uri.tryParse(tab.page)?.host ?? '';
    if (host.isNotEmpty) return host;
    return tr('تب جدید');
  }

  void _showFound() {
    final files = _tab.found.values.toList();
    showModalBottomSheet(
      context: context,
      useSafeArea: true,
      isScrollControlled: true,
      builder: (c) => ListView(shrinkWrap: true, padding: const EdgeInsets.fromLTRB(14, 0, 14, 20), children: [
        Padding(
          padding: const EdgeInsets.only(bottom: 8),
          child: Text(tr('فایل‌های قابل‌دانلود این صفحه'), style: TextStyle(fontWeight: FontWeight.w800, fontSize: 16, color: context.pal.text)),
        ),
        if (files.isEmpty) Padding(padding: const EdgeInsets.all(20), child: Text(tr('چیزی پیدا نشد'), style: TextStyle(color: context.pal.muted))),
        for (final f in files)
          ListTile(
            contentPadding: EdgeInsets.zero,
            leading: NeonTile(_iconFor(f.type), _colorFor(f.type), size: 40),
            title: Text(Uri.tryParse(f.url)?.pathSegments.lastWhere((s) => s.isNotEmpty, orElse: () => f.url) ?? f.url,
                maxLines: 1, overflow: TextOverflow.ellipsis),
            subtitle: Text('${linkTypeFa(f.type)} · ${f.url}', maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 11.5)),
            trailing: IconButton(
                icon: const Icon(Icons.download_rounded, color: Neon.cyan),
                onPressed: () {
                  Navigator.pop(c);
                  _download(_tab, f.url);
                }),
          ),
      ]),
    );
  }

  @override
  Widget build(BuildContext context) {
    final p = context.pal;
    if (!_available) {
      return Center(child: Text(tr('مرورگر داخلی روی این پلتفرم در دسترس نیست'), style: TextStyle(color: p.muted)));
    }
    final tab = _tab;
    final media = tab.found.values.where((f) => f.type != LinkType.image).length;
    return Column(children: [
      // ---- tab strip ----
      Container(
        color: p.bg,
        height: 42,
        padding: const EdgeInsetsDirectional.only(start: 4, end: 4, top: 6),
        child: ListView(
          scrollDirection: Axis.horizontal,
          children: [
            for (var i = 0; i < _tabs.length; i++)
              Padding(
                padding: const EdgeInsetsDirectional.only(end: 6),
                child: InkWell(
                  key: ValueKey('tab-$i'),
                  borderRadius: BorderRadius.circular(12),
                  onTap: () {
                    setState(() => _active = i);
                    _runScan();
                  },
                  child: Container(
                    padding: const EdgeInsetsDirectional.only(start: 10, end: 4),
                    decoration: BoxDecoration(
                      color: i == _active ? p.surface : Colors.transparent,
                      borderRadius: BorderRadius.circular(12),
                      border: Border.all(color: i == _active ? p.accent : p.line),
                    ),
                    child: Row(mainAxisSize: MainAxisSize.min, children: [
                      SizedBox(
                        width: 86,
                        child: Text(_tabLabel(_tabs[i]), maxLines: 1, overflow: TextOverflow.ellipsis,
                            style: TextStyle(fontSize: 12.5, fontWeight: i == _active ? FontWeight.w800 : FontWeight.w600, color: p.text)),
                      ),
                      InkWell(
                        onTap: () => _closeTab(i),
                        borderRadius: BorderRadius.circular(10),
                        child: Icon(Icons.close_rounded, size: 16, color: p.muted),
                      ),
                    ]),
                  ),
                ),
              ),
            IconButton(
              tooltip: tr('تب جدید'),
              onPressed: _addTab,
              icon: const Icon(Icons.add_rounded, size: 20),
            ),
          ],
        ),
      ),
      Container(
        color: p.bg,
        padding: const EdgeInsets.fromLTRB(4, 6, 8, 6),
        child: Row(children: [
          widget.localFile != null || widget.initialUrl != null
              ? IconButton(onPressed: () => Navigator.maybePop(context), icon: const Icon(Icons.close_rounded))
              : IconButton(onPressed: () => Scaffold.of(context).openDrawer(), icon: const Icon(Icons.menu_rounded)),
          Expanded(
            child: TextField(
              key: ValueKey('addr-$_active'),
              controller: tab.addr,
              textDirection: TextDirection.ltr,
              keyboardType: TextInputType.url,
              textInputAction: TextInputAction.go,
              onSubmitted: _go,
              style: const TextStyle(fontSize: 13.5),
              decoration: InputDecoration(
                hintText: tr('آدرس یا جستجو'),
                prefixIcon: const Icon(Icons.language_rounded, size: 20),
                suffixIcon: IconButton(icon: const Icon(Icons.refresh_rounded, size: 20), onPressed: () => tab.controller.reload()),
              ),
            ),
          ),
          const SizedBox(width: 4),
          Badge(
            isLabelVisible: media > 0,
            backgroundColor: Neon.pink,
            label: Text('$media'),
            child: IconButton.filledTonal(
              onPressed: _showFound,
              icon: Icon(Icons.download_for_offline_rounded, color: media > 0 ? Neon.cyan : p.muted),
            ),
          ),
        ]),
      ),
      if (tab.progress < 100) LinearProgressIndicator(value: tab.progress / 100, minHeight: 2),
      Expanded(
        child: IndexedStack(
          index: _active,
          children: [for (final t in _tabs) WebViewWidget(key: ValueKey(t), controller: t.controller)],
        ),
      ),
      Container(
        color: p.surface,
        child: Row(mainAxisAlignment: MainAxisAlignment.spaceAround, children: [
          IconButton(onPressed: () async => (await tab.controller.canGoBack()) ? tab.controller.goBack() : null, icon: const Icon(Icons.arrow_forward_rounded)),
          IconButton(onPressed: () async => (await tab.controller.canGoForward()) ? tab.controller.goForward() : null, icon: const Icon(Icons.arrow_back_rounded)),
          IconButton(onPressed: () => _go('https://duckduckgo.com/'), icon: const Icon(Icons.home_rounded)),
          IconButton(
              tooltip: tr('بررسی دوباره صفحه'),
              onPressed: () {
                tab.found.clear();
                _runScan();
                setState(() {});
              },
              icon: const Icon(Icons.radar_rounded)),
        ]),
      ),
    ]);
  }
}

IconData _iconFor(LinkType t) => switch (t) {
      LinkType.video => Icons.movie_rounded,
      LinkType.audio => Icons.music_note_rounded,
      LinkType.document => Icons.description_rounded,
      LinkType.archive => Icons.folder_zip_rounded,
      LinkType.image => Icons.image_rounded,
      LinkType.app => Icons.android_rounded,
      LinkType.stream => Icons.live_tv_rounded,
      LinkType.torrent => Icons.share_rounded,
      LinkType.other => Icons.insert_drive_file_rounded,
    };

Color _colorFor(LinkType t) => switch (t) {
      LinkType.video || LinkType.stream => Neon.purple,
      LinkType.audio => Neon.pink,
      LinkType.document => Neon.cyan,
      LinkType.archive || LinkType.app => Neon.orange,
      LinkType.torrent => Neon.orange,
      _ => Neon.green,
    };

IconData linkIcon(LinkType t) => _iconFor(t);
Color linkColor(LinkType t) => _colorFor(t);
