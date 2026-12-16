import 'dart:async';
import 'dart:io';

import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';

import '../core/fmt.dart';
import '../core/links.dart';
import '../core/manager.dart';
import '../core/models.dart';
import '../core/version.dart';
import '../services.dart';
import 'about_page.dart';
import 'add_sheet.dart';
import 'analytics_page.dart';
import 'archive_page.dart';
import 'browser_page.dart';
import 'downloads_page.dart';
import 'extractor_page.dart';
import 'file_open.dart';
import 'help_page.dart';
import 'refresh_sheet.dart';
import 'remote_page.dart';
import 'settings_page.dart';
import 'task_sheet.dart';
import 'theme.dart';
import 'torrent_page.dart';
import 'update_check_ui.dart';
import '../l10n/l10n.dart';
import '../win/desktop.dart';
import 'desktop_shell.dart';

enum Section { downloads, browser, torrent, remote, extractor, archive, analytics, settings, help, about }

class SectionInfo {
  final String title;
  final IconData icon;
  final Color color;
  const SectionInfo(this.title, this.icon, this.color);
}

Map<Section, SectionInfo> get sectionInfo => {
  Section.downloads: SectionInfo(tr('دانلودها'), Icons.download_rounded, Neon.cyan),
  Section.browser: SectionInfo(tr('مرورگر'), Icons.language_rounded, Neon.purple),
  Section.torrent: SectionInfo(tr('تورنت'), Icons.share_rounded, Neon.orange),
  Section.remote: SectionInfo(tr('سرور ریموت'), Icons.wifi_rounded, Neon.green),
  Section.extractor: SectionInfo(tr('استخراج لینک'), Icons.travel_explore_rounded, Neon.green),
  Section.archive: SectionInfo(tr('آرشیو وب'), Icons.public_rounded, Neon.purple),
  Section.analytics: SectionInfo(tr('آنالیتیکس'), Icons.bar_chart_rounded, Neon.cyan),
  Section.settings: SectionInfo(tr('تنظیمات'), Icons.settings_rounded, Neon.cyan),
  Section.help: SectionInfo(tr('راهنما'), Icons.help_outline_rounded, Neon.yellow),
  Section.about: SectionInfo(tr('درباره'), Icons.info_outline_rounded, Neon.pink),
};

/// Rebuilds when the download manager changes.
class ManagerBuilder extends StatefulWidget {
  final DownloadManager manager;
  final Widget Function(BuildContext) builder;
  const ManagerBuilder({super.key, required this.manager, required this.builder});
  @override
  State<ManagerBuilder> createState() => _ManagerBuilderState();
}

class _ManagerBuilderState extends State<ManagerBuilder> {
  void _l() {
    if (mounted) setState(() {});
  }

  @override
  void initState() {
    super.initState();
    widget.manager.addListener(_l);
  }

  @override
  void dispose() {
    widget.manager.removeListener(_l);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => widget.builder(context);
}

class HomeShell extends StatefulWidget {
  final Services services;
  final bool skipStartup;
  final Section initial;
  const HomeShell({super.key, required this.services, this.skipStartup = false, this.initial = Section.downloads});
  @override
  State<HomeShell> createState() => _HomeShellState();
}

class _HomeShellState extends State<HomeShell> with WidgetsBindingObserver {
  late Section _section = widget.initial;
  StreamSubscription? _evSub, _shareSub, _openSub, _addSub;
  String _lastClip = '';
  final _scaffold = GlobalKey<ScaffoldState>();
  final _downloadsKey = GlobalKey<DownloadsPageState>();

  Services get s => widget.services;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _evSub = s.manager.events.listen(_onEvent);
    _shareSub = s.sharedLinks.listen(_onShared);
    _openSub = s.openRequests.listen(_onOpen);
    _addSub = s.addRequests.listen((_) => _onAddRequest());
    if (!widget.skipStartup) {
      WidgetsBinding.instance.addPostFrameCallback((_) => _startup());
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _evSub?.cancel();
    _shareSub?.cancel();
    _openSub?.cancel();
    _addSub?.cancel();
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed && !widget.skipStartup) {
      _checkClipboard();
      s.refreshNotificationsEnabled();
    }
  }

  Future<void> _startup() async {
    await s.requestStartupPermissions();
    await s.refreshNotificationsEnabled();
    final shared = await s.takeSharedLink();
    if (shared != null) _onShared(shared);
    final open = await s.takeOpenRequest();
    if (open != null) _onOpen(open);
    if (await s.takeAddRequest()) _onAddRequest();
    await _maybeAskBattery();
    await _checkClipboard();
    // v1.8.5: daily automatic update check (silent unless a newer
    // version exists; the dialog's Download opens the Neon Team channel).
    if (mounted) await checkForUpdates(context, s);
  }

  Future<void> _maybeAskBattery() async {
    final st = s.manager.settings;
    if (st.askedBattery || !s.isAndroid) return;
    if (await s.isIgnoringBattery()) return;
    final maker = await s.manufacturer();
    final xiaomi = maker.contains('xiaomi') || maker.contains('redmi') || maker.contains('poco');
    if (!mounted) return;
    st.askedBattery = true;
    await s.manager.updateSettings(st);
    if (!mounted) return;
    await showDialog(
      context: context,
      builder: (c) => AlertDialog(
        title: Text(tr('دانلود در پس‌زمینه')),
        content: Text(xiaomi
            ? tr('گوشی‌های شیائومی (MIUI/HyperOS) برنامه‌ها را در پس‌زمینه می‌بندند. برای اینکه دانلودها قطع نشوند، «بهینه‌سازی باتری» را برای نئون دانلود غیرفعال کن و «شروع خودکار (Autostart)» را روشن کن.')
            : tr('برای اینکه دانلودها در پس‌زمینه قطع نشوند، بهینه‌سازی باتری را برای نئون دانلود غیرفعال کن.')),
        actions: [
          TextButton(onPressed: () => Navigator.pop(c), child: Text(tr('بعداً'))),
          if (xiaomi)
            TextButton(
                onPressed: () {
                  s.openAutostart();
                },
                child: const Text('Autostart')),
          FilledButton(
              onPressed: () {
                Navigator.pop(c);
                s.requestIgnoreBattery();
              },
              child: Text(tr('غیرفعال کردن بهینه‌سازی'))),
        ],
      ),
    );
  }

  void _onEvent(ManagerEvent e) {
    if (!mounted) return;
    final msg = switch (e.kind) {
      'completed' => '✓ ${tr('دانلود کامل شد: {name}', {'name': e.message})}${e.task?.hashOk == false ? ' — ${tr('چک‌سام مطابقت ندارد!')}' : ''}',
      'failed' => '✗ ${tr('دانلود ناموفق: {name}', {'name': e.message})}',
      _ => null,
    };
    if (msg != null) {
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(msg), duration: const Duration(seconds: 3)));
    }
  }

  /// Tap on a download notification: open the finished file, or the task.
  void _onOpen(Map<String, String?> req) {
    if (!mounted) return;
    final path = req['path'];
    if (path != null && FileSystemEntity.typeSync(path) == FileSystemEntityType.file) {
      openPathWithFeedback(context, s, path);
      return;
    }
    final t = req['id'] == null ? null : s.manager.byId(req['id']!);
    if (_section != Section.downloads) setState(() => _section = Section.downloads);
    if (t == null) return;
    // v1.8: "Refresh link" on a failure notification.
    if (req['refresh'] != null && t.status != TaskStatus.completed) {
      showRefreshLinkSheet(context, s, t);
    } else {
      showTaskSheet(context, s, t);
    }
  }

  /// v1.8: "Add" on the home-screen widget / "Add from clipboard" tile: open
  /// the add sheet (it pre-fills the link from the clipboard by itself).
  Future<void> _onAddRequest() async {
    if (!mounted) return;
    if (_section != Section.downloads) setState(() => _section = Section.downloads);
    // Android only lets a focused app read the clipboard: give the window a
    // moment to gain focus after the launch from the widget / tile.
    await Future.delayed(const Duration(milliseconds: 250));
    if (!mounted) return;
    String url = '';
    try {
      final d = await Clipboard.getData(Clipboard.kTextPlain);
      final u = urlsInText(d?.text ?? '');
      if (u.isNotEmpty) url = u.first;
    } catch (_) {}
    if (!mounted) return;
    if (url.startsWith('magnet:')) {
      setState(() => _section = Section.torrent);
      TorrentPage.pendingMagnet.value = url;
      return;
    }
    await showAddSheet(context, s, url: url);
  }

  void _onShared(String text) {
    if (!mounted) return;
    final urls = urlsInText(text);
    if (urls.isEmpty) {
      // No recognizable link in the shared text (bare domain, plain text):
      // the old code silently did nothing here. Open the add sheet anyway
      // with the shared text in the Link field so it can be edited.
      var t = text.trim();
      if (t.isEmpty) return;
      if (t.length > 2048) t = t.substring(0, 2048); // a shared article, not a link
      // Bare host ("example.com/x", "example.com:8080/x"): Uri.parse would
      // read "example.com" as a scheme in the port case, so test for "://".
      if (!t.contains(RegExp(r'\s')) && t.contains('.') && !t.contains('://')) t = 'https://$t';
      showAddSheet(context, s, url: t);
      return;
    }
    if (urls.first.startsWith('magnet:')) {
      setState(() => _section = Section.torrent);
      TorrentPage.pendingMagnet.value = urls.first;
      return;
    }
    if (urls.length == 1) {
      showAddSheet(context, s, url: urls.first);
    } else {
      _pickLinks(urls);
    }
  }

  Future<void> _checkClipboard() async {
    if (!s.manager.settings.clipboardMonitor || !mounted) return;
    try {
      final data = await Clipboard.getData(Clipboard.kTextPlain);
      final text = data?.text ?? '';
      if (text.isEmpty || text == _lastClip) return;
      _lastClip = text;
      final urls = urlsInText(text).where((u) => !s.manager.tasks.any((t) => t.url == u)).toList();
      if (urls.isEmpty || !mounted) return;
      if (urls.length == 1) {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(
          duration: const Duration(seconds: 8),
          content: Text('${tr('لینک در کلیپ‌بورد پیدا شد:')}\n${urls.first}', maxLines: 3, overflow: TextOverflow.ellipsis),
          action: SnackBarAction(label: tr('دانلود'), textColor: Neon.cyan, onPressed: () => showAddSheet(context, s, url: urls.first)),
        ));
      } else {
        _pickLinks(urls);
      }
    } catch (_) {}
  }

  Future<void> _pickLinks(List<String> urls) => showLinkPicker(context, s, urls);

  void go(Section sec) {
    setState(() => _section = sec);
    if (_scaffold.currentState?.isDrawerOpen ?? false) Navigator.pop(context);
  }

  Widget _body() => switch (_section) {
        Section.downloads => DownloadsPage(key: _downloadsKey, services: s, onNavigate: go),
        Section.browser => BrowserPage(services: s),
        Section.torrent => TorrentPage(services: s),
        Section.remote => RemotePage(services: s),
        Section.extractor => ExtractorPage(services: s),
        Section.archive => ArchivePage(services: s),
        Section.analytics => AnalyticsPage(services: s),
        Section.settings => SettingsPage(services: s),
        Section.help => const HelpPage(),
        Section.about => const AboutPage(),
      };

  /// Ctrl+V on Windows (outside text fields): add the copied link.
  void onPasteShortcut() => _onAddRequest();

  @override
  Widget build(BuildContext context) {
    final info = sectionInfo[_section]!;
    if (useDesktopLayout(context)) {
      // Windows, wide window: sidebar + main area (desktop_shell.dart).
      return DesktopShell(
        services: s,
        section: _section,
        onSection: go,
        onPaste: onPasteShortcut,
        child: _body(),
      );
    }
    return PopScope(
      canPop: _section == Section.downloads,
      onPopInvokedWithResult: (did, _) {
        if (!did) setState(() => _section = Section.downloads);
      },
      child: Scaffold(
        key: _scaffold,
        drawer: _drawer(),
        appBar: _section == Section.browser
            ? null
            : AppBar(
                title: Row(children: [
                  NeonTile(info.icon, info.color, size: 34),
                  const SizedBox(width: 10),
                  Flexible(
                    child: Text(_section == Section.downloads ? tr('نئون دانلود') : info.title, maxLines: 1, overflow: TextOverflow.ellipsis),
                  ),
                ]),
                actions: _section == Section.downloads
                    ? DownloadsPage.appBarActions(context, s, go,
                        onFilter: () => _downloadsKey.currentState?.openFilterPanel(),
                        onSearch: () => _downloadsKey.currentState?.toggleSearch())
                    : null,
              ),
        body: GlowBackground(child: SafeArea(top: _section == Section.browser, child: _body())),
      ),
    );
  }

  Widget _drawer() {
    final p = context.pal;
    Widget item(Section sec) {
      final i = sectionInfo[sec]!;
      final sel = sec == _section;
      return Padding(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 3),
        child: Material(
          color: sel ? i.color.withValues(alpha: .10) : Colors.transparent,
          borderRadius: BorderRadius.circular(16),
          child: InkWell(
            key: Key('drawer-${sec.name}'),
            borderRadius: BorderRadius.circular(16),
            onTap: () => go(sec),
            child: Padding(
              padding: const EdgeInsets.all(8),
              child: Row(children: [
                NeonTile(i.icon, i.color, size: 40),
                const SizedBox(width: 14),
                Expanded(
                  child: Text(i.title,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(fontSize: 15.5, fontWeight: sel ? FontWeight.w800 : FontWeight.w600, color: p.text)),
                ),
              ]),
            ),
          ),
        ),
      );
    }

    return Drawer(
      child: SafeArea(
        child: ListView(padding: const EdgeInsets.symmetric(vertical: 8), children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(20, 12, 20, 18),
            child: Row(children: [
              Container(
                width: 52,
                height: 52,
                decoration: BoxDecoration(
                  borderRadius: BorderRadius.circular(16),
                  // Theme-adaptive tile: the app's own card surface, so the
                  // icon background follows the selected theme/background
                  // (dark glass on dark themes, light glass on light ones).
                  color: p.card,
                  border: Border.all(color: p.line),
                  boxShadow: [BoxShadow(color: p.accent.withValues(alpha: .25), blurRadius: 16)],
                ),
                padding: const EdgeInsets.all(5),
                child: Image.asset(
                  'assets/icons/app-icon-glass-arrow.png',
                  key: const Key('drawer-app-icon'),
                  fit: BoxFit.contain,
                  filterQuality: FilterQuality.medium,
                  excludeFromSemantics: true, // the app name sits right next to it
                  // Never leave an empty tile if the asset can't be decoded.
                  errorBuilder: (_, _, _) => Icon(Icons.download_rounded, color: p.accent, size: 30),
                ),
              ),
              const SizedBox(width: 14),
              Flexible(
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Text(tr('نئون دانلود'), maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 20, fontWeight: FontWeight.w800, color: p.text)),
                  Text('NeonDL · v$kAppMajorMinor', style: TextStyle(fontSize: 12, color: p.muted)),
                ]),
              ),
            ]),
          ),
          item(Section.downloads),
          item(Section.browser),
          item(Section.torrent),
          item(Section.remote),
          item(Section.analytics),
          item(Section.settings),
          item(Section.help),
          Padding(padding: const EdgeInsets.fromLTRB(24, 14, 24, 6), child: Text(tr('ابزارها'), style: TextStyle(color: p.muted, fontSize: 12.5))),
          item(Section.extractor),
          item(Section.archive),
          // About sits on its own at the very bottom, below the tools.
          Padding(padding: const EdgeInsets.fromLTRB(24, 10, 24, 6), child: Divider(key: const Key('drawer-about-divider'), height: 1, color: p.line)),
          item(Section.about),
        ]),
      ),
    );
  }
}

/// Multi-link picker: choose which links to add, then Start or Queue.
/// Returns the number of downloads added.
Future<int> showLinkPicker(BuildContext context, Services s, List<String> urls) async {
  final selected = urls.toSet();
  final r = await showDialog<String>(
    context: context,
    builder: (c) => StatefulBuilder(
      builder: (c, set) => AlertDialog(
        title: Text(tr('{n} لینک پیدا شد', {'n': fa(urls.length)})),
        content: SizedBox(
          width: double.maxFinite,
          child: ListView(shrinkWrap: true, children: [
            if (urls.length > 2)
              Align(
                alignment: AlignmentDirectional.centerEnd,
                child: TextButton.icon(
                  onPressed: () => set(() => selected.length == urls.length ? selected.clear() : selected.addAll(urls)),
                  icon: Icon(selected.length == urls.length ? Icons.deselect_rounded : Icons.select_all_rounded, size: 18),
                  label: Text(selected.length == urls.length ? tr('هیچ‌کدام') : tr('انتخاب همه')),
                ),
              ),
            for (final u in urls)
              CheckboxListTile(
                dense: true,
                value: selected.contains(u),
                onChanged: (v) => set(() => v! ? selected.add(u) : selected.remove(u)),
                title: Text(u, maxLines: 2, overflow: TextOverflow.ellipsis, textDirection: TextDirection.ltr, style: const TextStyle(fontSize: 12.5)),
                secondary: Text(linkTypeFa(classify(u)), style: const TextStyle(fontSize: 11, color: Neon.cyan)),
              ),
          ]),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(c), child: Text(tr('لغو'))),
          OutlinedButton(onPressed: () => Navigator.pop(c, 'queue'), child: Text(tr('افزودن به صف'))),
          FilledButton(onPressed: () => Navigator.pop(c, 'start'), child: Text(tr('شروع'))),
        ],
      ),
    ),
  );
  if (r == null || selected.isEmpty) return 0;
  final n = await s.manager.addUrls(selected.toList(), startNow: r == 'start');
  if (context.mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(tr('{n} دانلود اضافه شد', {'n': fa(n)}))));
  return n;
}
