import 'dart:async';
import 'dart:convert';

import 'dart:io';

import 'package:material_ui/material_ui.dart';

import '../adblock_service.dart';
import '../core/adblock.dart';
import '../core/fmt.dart';
import '../core/links.dart';
import '../services.dart';
import 'add_sheet.dart';
import 'theme.dart';
import 'web_engine.dart';
import '../win/desktop.dart';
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

/// v1.9 "Desktop site" User-Agent (desktop Chrome on Linux).
const kDesktopUA = 'Mozilla/5.0 (X11; Linux x86_64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/142.0.0.0 Safari/537.36';

/// v1.9 "Dark web pages": inverts a light page (images / video are inverted
/// back). Pages that are already dark — dark background where the page is
/// drawn, or light body text — are left alone. `on=false` removes it.
String darkPageJs(bool on) => '''
(function(on){try{
 var id='__neondl_dark';var el=document.getElementById(id);
 if(!on){if(el)el.remove();return;}
 if(el)return;
 function lum(c){var m=/rgba?\\(([^)]+)\\)/.exec(c||'');if(!m)return null;var p=m[1].split(',').map(parseFloat);
  if(p.length>3&&p[3]<0.1)return null;return (0.2126*p[0]+0.7152*p[1]+0.0722*p[2])/255;}
 function bgAt(n){for(;n&&n.nodeType===1;n=n.parentElement){var l=lum(getComputedStyle(n).backgroundColor);if(l!==null)return l;}return null;}
 var h=document.documentElement,b=document.body;
 var l=null;try{l=bgAt(document.elementFromPoint(innerWidth/2,Math.min(innerHeight/2,300)));}catch(e){}
 if(l===null&&b)l=lum(getComputedStyle(b).backgroundColor);
 if(l===null)l=lum(getComputedStyle(h).backgroundColor);
 if(l===null)l=1;
 var t=b?lum(getComputedStyle(b).color):null;
 if(l<0.45||(t!==null&&t>0.6))return;
 var s=document.createElement('style');s.id=id;
 s.textContent='html{filter:invert(1) hue-rotate(180deg)!important;background:#fff!important}'+
  'img,video,picture,canvas,iframe,embed,object,svg image,[style*="background-image"]{filter:invert(1) hue-rotate(180deg)!important}';
 (document.head||h).appendChild(s);
}catch(e){}})($on);
''';

/// v1.9: hides empty ad slots once their requests are blocked.
const _cosmeticJs = '''
(function(){try{if(document.getElementById('__neondl_ab'))return;var s=document.createElement('style');s.id='__neondl_ab';
s.textContent='$kAdBlockCosmeticCss';(document.head||document.documentElement).appendChild(s);}catch(e){}})();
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
  late final WebEngine controller;
  final addr = TextEditingController();
  final Map<String, FoundFile> found = {};
  String cookies = '';
  String ua = '';
  String page = '';
  int progress = 100;
  String? lastNav;
  DateTime lastNavAt = DateTime(2000);
  final Set<String> started = {};
  // v1.9
  /// Native WebView identifier (Android), for the ad filter / desktop mode.
  int? wid;
  /// v1.9.1: the native ad filter was installed on this tab's WebView.
  bool hooked = false;
  /// Desktop / mobile User-Agent for this tab.
  bool desktop = false;
  /// Pop-ups / redirects to ad hosts blocked here on the current page.
  int blockedNav = 0;
  /// Sub-resources / pop-up windows blocked natively on the current page.
  int blockedNative = 0;
  int get blocked => blockedNav + blockedNative;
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

  bool get _available => WebEngine.available && _runtimeOk;

  /// Windows: false when the WebView2 runtime is missing (checked once).
  bool _runtimeOk = true;
  _Tab get _tab => _tabs[_active];

  bool get _adBlock => widget.services.manager.settings.adBlock;
  bool get _dark => widget.services.manager.settings.browserDark;

  @override
  void initState() {
    super.initState();
    if (!_available) return;
    if (_adBlock) AdBlockService.I.ensureLoaded(widget.services);
    _newTab(initialUrl: widget.initialUrl, localFile: widget.localFile);
    _scan = Timer.periodic(const Duration(seconds: 4), (_) {
      _runScan();
      _pollBlocked();
    });
    if (Platform.isWindows) {
      WebEngine.runtimeVersion().then((v) {
        if (v == null && mounted) setState(() => _runtimeOk = false);
      });
    }
  }

  @override
  void dispose() {
    _scan?.cancel();
    for (final t in _tabs) {
      t.addr.dispose();
      if (t.wid != null) widget.services.browserDetach(t.wid!);
    }
    super.dispose();
  }

  /// Installs the native ad filter on [tab] (Android 8+), after the list is
  /// loaded, only while AdBlock is on (off by default). With AdBlock off and
  /// nothing installed the tab's WebView is left exactly as the plugin made it.
  /// Any failure leaves a working browser without blocking.
  Future<void> _attach(_Tab tab) async {
    final id = tab.wid;
    if (id == null) return;
    if (!_adBlock && !tab.hooked) return;
    try {
      if (_adBlock) await AdBlockService.I.ensureLoaded(widget.services);
      tab.hooked = await widget.services.browserAttach(id, adblock: _adBlock) || tab.hooked;
    } catch (_) {}
  }

  Future<void> _pollBlocked() async {
    if (_tabs.isEmpty || !_adBlock) return;
    final tab = _tab;
    final id = tab.wid;
    if (id == null) return;
    final n = await widget.services.adblockCount(id);
    if (mounted && n != tab.blockedNative) setState(() => tab.blockedNative = n);
  }

  /// Per-page extras after a load: hide empty ad slots, dark mode.
  void _decorate(_Tab tab) {
    if (_adBlock) tab.controller.runScript(_cosmeticJs).catchError((_) {});
    if (_dark) tab.controller.runScript(darkPageJs(true)).catchError((_) {});
  }

  Future<void> _setDesktop(_Tab tab, bool on) async {
    setState(() => tab.desktop = on);
    await tab.controller.setUserAgent(on ? kDesktopUA : null);
    if (tab.wid != null) await widget.services.browserDesktop(tab.wid!, on);
    tab.ua = await tab.controller.userAgent();
    if (tab.ua.isEmpty && on) tab.ua = kDesktopUA;
    await tab.controller.reload();
  }

  Future<void> _setDark(bool on) async {
    final st = widget.services.manager.settings..browserDark = on;
    await widget.services.manager.updateSettings(st);
    for (final t in _tabs) {
      t.controller.runScript(darkPageJs(on)).catchError((_) {});
    }
    if (mounted) setState(() {});
  }

  Future<void> _setAdBlock(bool on) async {
    final st = widget.services.manager.settings..adBlock = on;
    await widget.services.manager.updateSettings(st);
    for (final t in _tabs) {
      await _attach(t);
    }
    if (mounted) setState(() {});
    await _tab.controller.reload();
  }

  _Tab _newTab({String? initialUrl, String? localFile}) {
    final tab = _Tab();
    final cb = WebEngineCallbacks()
      ..onMessage = ((m) => _onJs(tab, m))
      ..onNavigate = ((u) => _onNav(tab, u))
      ..onPageStarted = (u) {
        tab.started.add(u);
        if (tab.wid != null) widget.services.adblockReset(tab.wid!);
        if (!mounted) return;
        setState(() {
          tab.page = u;
          tab.addr.text = u;
          tab.blockedNav = 0;
          tab.blockedNative = 0;
        });
      }
      ..onProgress = (p) {
        if (mounted) setState(() => tab.progress = p);
      }
      ..onPageFinished = (u) {
        if (!mounted) return;
        setState(() => tab.progress = 100);
        _decorate(tab);
        _runScan();
        _pollBlocked();
      }
      ..onUrlChange = (u) {
        if (mounted) setState(() => tab.addr.text = tab.page = u);
      }
      // Windows: a download WebView2 started itself (Content-Disposition).
      ..onDownload = (u, name) {
        if (!mounted) return;
        tab.found[u] = FoundFile(u, classify(name ?? u), tab.page);
        _offer(tab, u);
      };
    final c = WebEngine.create(cb);
    tab.controller = c;
    c.userAgent().then((v) => tab.ua = v);
    // Android: native WebView id for the ad filter / desktop mode.
    final wid = c.nativeId;
    if (wid != null) {
      tab.wid = wid;
      _attach(tab);
    }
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
    if (closed.wid != null) widget.services.browserDetach(closed.wid!);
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
      closed.controller.loadBlank().catchError((_) {});
    } catch (_) {}
    WidgetsBinding.instance.addPostFrameCallback((_) => closed.addr.dispose());
  }

  void _runScan() {
    if (_tabs.isEmpty) return;
    _tab.controller.runScript(_scanJs).catchError((_) {});
  }

  void _onJs(_Tab tab, String message) {
    try {
      final j = jsonDecode(message) as Map;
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

  /// true = let the page navigate, false = prevent (download / magnet / ad).
  bool _onNav(_Tab tab, String u) {
    if (u.startsWith('magnet:')) {
      tab.found[u] = FoundFile(u, LinkType.torrent, tab.page);
      _offer(tab, u);
      return false;
    }
    if (!(u.startsWith('http://') || u.startsWith('https://') || u.startsWith('file://') ||
        // WebView2 reports these internal pages as navigations.
        (Platform.isWindows && (u.startsWith('about:') || u.startsWith('data:'))))) {
      return false;
    }
    // v1.9 AdBlock: a page sending the tab (redirect, pop-up, pop-under) to an
    // ad host. Pages the user opens from the address bar never come here.
    if (_adBlock && tab.page.startsWith('http') && shouldBlockNavigation(u, tab.page, AdBlockService.I.hosts)) {
      setState(() => tab.blockedNav++);
      return false;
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
      return false;
    }
    return true;
  }

  String _lastOffer = '';
  DateTime _lastOfferAt = DateTime(2000);

  void _offer(_Tab tab, String url) {
    if (!mounted) return;
    // Windows can report one download twice (URL check + WebView2 event).
    final now = DateTime.now();
    if (url == _lastOffer && now.difference(_lastOfferAt).inSeconds < 3) return;
    _lastOffer = url;
    _lastOfferAt = now;
    setState(() {});
    _download(tab, url);
  }

  void _download(_Tab tab, String url) {
    if (url.startsWith('magnet:')) {
      // v2.0: confirm before starting a magnet download from the internal
      // browser — a page can drop arbitrary magnet links into the queue.
      showDialog<void>(
        context: context,
        builder: (c) => AlertDialog(
          title: Text(tr('شروع دانلود مگنت؟'), style: TextStyle(color: context.pal.text)),
          content: Text(tr('این صفحه یک لینک مگنت باز کرده است. دانلود شروع شود؟'), style: TextStyle(color: context.pal.muted)),
          actions: [
            TextButton(onPressed: () => Navigator.pop(c), child: Text(tr('لغو'))),
            FilledButton(
              onPressed: () {
                Navigator.pop(c);
                widget.services.manager.addUrls([url], startNow: true);
                ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(tr('مگنت به دانلودها اضافه شد'))));
              },
              child: Text(tr('دانلود')),
            ),
          ],
        ),
      );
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
    tab.controller.loadUrl(t);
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

  /// Browser menu: blocked counter, AdBlock, Desktop site, Dark web pages.
  Widget _menu(_Tab tab) {
    final p = context.pal;
    final n = tab.blocked;
    return PopupMenuButton<String>(
      key: const ValueKey('browser-menu'),
      tooltip: tr('تنظیمات مرورگر'),
      onSelected: (v) {
        switch (v) {
          case 'adblock':
            _setAdBlock(!_adBlock);
          case 'desktop':
            _setDesktop(tab, !tab.desktop);
          case 'dark':
            _setDark(!_dark);
        }
      },
      itemBuilder: (c) => [
        CheckedPopupMenuItem(
            key: const ValueKey('menu-adblock'),
            value: 'adblock',
            checked: _adBlock,
            child: Text(_adBlock ? tr('مسدودساز تبلیغات ({n} مسدود)', {'n': fa(n)}) : tr('مسدودساز تبلیغات'))),
        // Windows (WebView2) already loads the desktop site.
        if (!Platform.isWindows)
          CheckedPopupMenuItem(key: const ValueKey('menu-desktop'), value: 'desktop', checked: tab.desktop, child: Text(tr('نسخه دسکتاپ سایت'))),
        CheckedPopupMenuItem(key: const ValueKey('menu-dark'), value: 'dark', checked: _dark, child: Text(tr('صفحات وب تیره'))),
      ],
      child: Badge(
        key: const ValueKey('adblock-badge'),
        isLabelVisible: _adBlock && n > 0,
        backgroundColor: Neon.green,
        textColor: Colors.black,
        label: Text(fa(n > 99 ? 99 : n)),
        child: Padding(
          padding: const EdgeInsets.all(8),
          child: Icon(_adBlock ? Icons.shield_rounded : Icons.shield_outlined, color: _adBlock ? Neon.green : p.muted, size: 22),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final p = context.pal;
    if (!_available) {
      return Center(
          child: Padding(
        padding: const EdgeInsets.all(24),
        child: Text(
            !_runtimeOk
                ? tr('مرورگر داخلی به Microsoft Edge WebView2 Runtime نیاز دارد؛ آن را از سایت مایکروسافت نصب کن.')
                : tr('مرورگر داخلی روی این پلتفرم در دسترس نیست'),
            textAlign: TextAlign.center,
            style: TextStyle(color: p.muted)),
      ));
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
              // Windows desktop layout: the sidebar replaces the drawer.
              : useDesktopLayout(context)
                  ? const SizedBox(width: 8)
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
          const SizedBox(width: 2),
          _menu(tab),
          const SizedBox(width: 2),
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
          children: [for (final t in _tabs) t.controller.view(ValueKey(t))],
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
