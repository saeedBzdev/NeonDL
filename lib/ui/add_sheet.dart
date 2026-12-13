import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';

import '../core/checksum.dart';
import '../core/dup.dart';
import '../core/engine.dart';
import '../core/fmt.dart';
import '../core/hls.dart';
import '../core/links.dart';
import '../core/models.dart';
import '../core/net.dart';
import '../core/refresh.dart';
import '../core/segments.dart';
import '../services.dart';
import 'theme.dart';
import 'ua_field.dart';
import '../l10n/l10n.dart';

/// Probe used by the add sheet (tests replace it; the real one is the engine's probeUrl).
Future<ProbeResult> Function(String url,
    {ProxyConfig? proxy, Map<String, String> headers, String cookies, String userAgent}) addSheetProber = probeUrl;

/// "12 MB of 80 MB" (auto-match banner).
String keptLineShort(DownloadTask t) =>
    t.totalBytes > 0 ? tr('{a} از {b}', {'a': sz(t.downloadedBytes), 'b': sz(t.totalBytes)}) : sz(t.downloadedBytes);

Future<void> showAddSheet(BuildContext context, Services s,
    {String url = '', Map<String, String> headers = const {}, String cookies = '', String? userAgent, String? fileName}) {
  return showModalBottomSheet(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    builder: (c) => AddSheet(services: s, url: url, headers: headers, cookies: cookies, userAgent: userAgent, fileName: fileName),
  );
}

/// What to do when the target file already exists.
Future<DupAction?> askDuplicate(BuildContext context, String name, String suggested) => showDialog<DupAction>(
      context: context,
      builder: (c) => AlertDialog(
        title: Text(tr('فایل تکراری')),
        content: Text(tr('فایلی با نام «{name}» از قبل وجود دارد.\nتغییر نام به: {new}', {'name': name, 'new': suggested})),
        actions: [
          TextButton(onPressed: () => Navigator.pop(c, DupAction.cancel), child: Text(tr('لغو دانلود'))),
          OutlinedButton(onPressed: () => Navigator.pop(c, DupAction.replace), child: Text(tr('جایگزین'))),
          FilledButton(onPressed: () => Navigator.pop(c, DupAction.rename), child: Text(tr('تغییر نام'))),
        ],
      ),
    );

class AddSheet extends StatefulWidget {
  final Services services;
  final String url;
  final Map<String, String> headers;
  final String cookies;
  final String? userAgent;
  final String? fileName;
  const AddSheet(
      {super.key, required this.services, this.url = '', this.headers = const {}, this.cookies = '', this.userAgent, this.fileName});
  @override
  State<AddSheet> createState() => _AddSheetState();
}

enum _ProxyMode { global, none, http, socks5 }

class _AddSheetState extends State<AddSheet> {
  late final _url = TextEditingController(text: widget.url);
  late final _name = TextEditingController(text: widget.fileName ?? '');
  late final _dir = TextEditingController(text: widget.services.manager.settings.saveDir);
  late final _cookies = TextEditingController(text: widget.cookies);
  late final _headers = TextEditingController(text: headerLines(widget.headers));
  late final _ua = TextEditingController(text: widget.userAgent ?? widget.services.manager.settings.userAgent);
  final _pHost = TextEditingController(), _pPort = TextEditingController(), _pUser = TextEditingController(), _pPass = TextEditingController();
  final _hash = TextEditingController();
  final _authUser = TextEditingController(), _authPass = TextEditingController();
  late double _threads = widget.services.manager.settings.defaultThreads.toDouble();
  _ProxyMode _proxy = _ProxyMode.global;
  String _algo = 'sha256';
  DateTime? _schedule;
  bool _nameEdited = false;
  ProbeResult? _probe;
  bool _probing = false;
  String? _probeError;
  Timer? _deb;
  /// v1.8 auto-match: the user chose "Add as new download" for this URL.
  String? _matchDismissedFor;
  /// v1.8.5 HLS quality choice (null = automatic best). Reset when the URL
  /// changes so a choice never leaks onto a different stream.
  HlsVariant? _hlsVariant;
  bool _hlsSeparateAudio = false;
  String? _hlsChoiceFor;

  @override
  void initState() {
    super.initState();
    if (widget.fileName != null) _nameEdited = true;
    _url.addListener(_onUrl);
    if (widget.url.isNotEmpty) _onUrl();
    if (widget.url.isEmpty) _pasteIfLink();
  }

  @override
  void dispose() {
    _deb?.cancel();
    super.dispose();
  }

  Future<void> _pasteIfLink() async {
    try {
      final d = await Clipboard.getData(Clipboard.kTextPlain);
      final u = urlsInText(d?.text ?? '');
      if (u.isNotEmpty && _url.text.isEmpty && mounted) _url.text = u.first;
    } catch (_) {}
  }

  bool get _isMagnet => _url.text.trim().startsWith('magnet:');
  bool get _isFtp => Uri.tryParse(_url.text.trim())?.scheme == 'ftp';
  bool get _isHls => (_probe?.isHls ?? false) || extOf(_url.text.trim()) == 'm3u8';

  void _onUrl() {
    final u = _url.text.trim();
    if (_hlsChoiceFor != null && _hlsChoiceFor != u) {
      _hlsVariant = null;
      _hlsSeparateAudio = false;
      _hlsChoiceFor = null;
    }
    if (!_nameEdited && u.isNotEmpty && !_isMagnet) {
      var n = fileNameFromUrl(u);
      if (n.toLowerCase().endsWith('.m3u8')) n = '${n.substring(0, n.length - 5)}.ts';
      _name.text = n;
    }
    // `user:pass@` in the URL pre-fills the Basic-auth / FTP login fields.
    final uri = Uri.tryParse(u);
    if (uri != null && uri.userInfo.isNotEmpty) {
      final a = splitAuth(uri);
      _authUser.text = a.user;
      _authPass.text = a.pass;
    }
    _deb?.cancel();
    _deb = Timer(const Duration(milliseconds: 700), _runProbe);
    setState(() {});
  }

  ProxyConfig? _proxyConfig() => switch (_proxy) {
        _ProxyMode.global => null,
        _ProxyMode.none => const ProxyConfig(type: ProxyType.none),
        _ProxyMode.http || _ProxyMode.socks5 => ProxyConfig(
            type: _proxy == _ProxyMode.http ? ProxyType.http : ProxyType.socks5,
            host: _pHost.text.trim(),
            port: int.tryParse(_pPort.text.trim()) ?? 0,
            user: _pUser.text.trim(),
            pass: _pPass.text),
      };

  Future<void> _runProbe() async {
    final u = Uri.tryParse(_url.text.trim());
    if (u == null || !(u.scheme == 'http' || u.scheme == 'https') || u.host.isEmpty) return;
    setState(() {
      _probing = true;
      _probeError = null;
    });
    try {
      final px = _proxyConfig();
      final r = await addSheetProber(u.toString(),
          proxy: px ?? widget.services.manager.settings.proxy,
          headers: withBasicAuth(parseHeaderLines(_headers.text), _authUser.text.trim(), _authPass.text),
          cookies: _cookies.text,
          userAgent: _ua.text);
      if (!mounted || _url.text.trim() != u.toString()) return;
      setState(() {
        _probe = r;
        if (r.statusCode >= 400) _probeError = 'HTTP ${r.statusCode}';
        if (!_nameEdited) {
          var n = r.fileName ?? fileNameFromUrl(r.finalUrl);
          if (r.isHls) n = '${splitExt(n).$1}.ts';
          _name.text = n;
        }
      });
    } catch (e) {
      if (mounted) setState(() => _probeError = '$e'.split('\n').first);
    } finally {
      if (mounted) setState(() => _probing = false);
    }
  }

  /// v1.8.5: for an HLS master playlist with several variants, let the
  /// user pick the quality (best muxed preselected). Returns false only
  /// when the user cancels the picker; any fetch/parse problem or a single
  /// variant proceeds silently with the automatic choice, as before.
  Future<bool> _pickHlsQuality(String cleanUrl, String authUser, String authPass) async {
    if (_hlsChoiceFor == _url.text.trim() && _hlsVariant != null) return true;
    final HlsPlaylist pl;
    try {
      pl = await fetchHlsPlaylist(cleanUrl,
          proxy: _proxyConfig() ?? widget.services.manager.settings.proxy,
          headers: parseHeaderLines(_headers.text),
          cookies: _cookies.text.trim(),
          userAgent: _ua.text.trim(),
          authUser: authUser,
          authPass: authPass);
    } catch (_) {
      return true; // unreachable/odd playlist: the download itself will report
    }
    if (!pl.isMaster || pl.variants.length < 2 || !mounted) return true;
    final variants = sortedVariants(pl.variants);
    var selected = pickBestVariant(pl.variants, pl.audioGroups);
    final picked = await showDialog<HlsVariant>(
      context: context,
      builder: (c) => StatefulBuilder(
        builder: (c, setLocal) => AlertDialog(
          key: const ValueKey('hls-quality-dialog'),
          title: Text(tr('کیفیت ویدیو')),
          content: SizedBox(
            width: double.maxFinite,
            child: ListView(
              shrinkWrap: true,
              children: [
                for (final v in variants)
                  ListTile(
                    key: ValueKey('hls-quality-${v.resolution}-${v.bandwidth}'),
                    contentPadding: EdgeInsets.zero,
                    leading: Icon(
                        identical(v, selected) ? Icons.radio_button_checked_rounded : Icons.radio_button_off_rounded,
                        color: identical(v, selected) ? Neon.cyan : null),
                    onTap: () => setLocal(() => selected = v),
                    title: Text(variantLabel(v).isEmpty ? tr('کیفیت نامشخص') : variantLabel(v),
                        textDirection: TextDirection.ltr),
                    subtitle: variantNeedsSeparateAudio(v, pl.audioGroups)
                        ? Text(tr('صدای جدا دارد؛ ویدیو بدون صدا ذخیره می‌شود'),
                            style: const TextStyle(color: Neon.orange, fontSize: 12))
                        : null,
                  ),
              ],
            ),
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(c), child: Text(tr('لغو'))),
            FilledButton(
                key: const ValueKey('hls-quality-ok'),
                onPressed: () => Navigator.pop(c, selected),
                child: Text(tr('انتخاب'))),
          ],
        ),
      ),
    );
    if (picked == null) return false;
    _hlsVariant = picked;
    _hlsSeparateAudio = variantNeedsSeparateAudio(picked, pl.audioGroups);
    _hlsChoiceFor = _url.text.trim();
    return true;
  }

  Future<void> _submit(bool startNow) async {
    final s = widget.services;
    final m = s.manager;
    final url = _url.text.trim();
    if (url.isEmpty) return;
    if (_isMagnet) {
      await m.addUrls([url], startNow: startNow);
      if (mounted) Navigator.pop(context);
      return;
    }
    final uri = Uri.tryParse(url);
    if (uri == null || !(uri.scheme == 'http' || uri.scheme == 'https' || uri.scheme == 'ftp')) {
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(tr('آدرس معتبر نیست'))));
      return;
    }
    // Move `user:pass@` out of the URL into the auth fields (Basic auth for
    // http(s), login for ftp) so no password is stored in the link itself.
    final auth = splitAuth(uri);
    final cleanUrl = auth.uri.toString();
    final authUser = _authUser.text.trim().isEmpty ? auth.user : _authUser.text.trim();
    final authPass = _authPass.text.isEmpty ? auth.pass : _authPass.text;
    final dir = _dir.text.trim().isEmpty ? m.settings.saveDir : _dir.text.trim();
    if (!await s.canWrite(dir)) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(tr('امکان نوشتن در این پوشه نیست. از تنظیمات «دسترسی به همه فایل‌ها» را فعال کن.'))));
      return;
    }
    var name = sanitizeFileName(_name.text.trim().isEmpty ? fileNameFromUrl(cleanUrl) : _name.text.trim());
    var replace = false;
    if (m.isDuplicate(dir, name)) {
      final suggested = m.uniqueFileName(dir, name);
      if (!mounted) return;
      final a = await askDuplicate(context, name, suggested);
      if (a == null || a == DupAction.cancel) return;
      if (a == DupAction.rename) name = suggested;
      replace = a == DupAction.replace;
    }
    // Fetch variants from the probe's final URL when there was a redirect,
    // so relative variant playlists resolve against the real host.
    final hlsUrl = (_probe != null && _probe!.statusCode < 400) ? _probe!.finalUrl : cleanUrl;
    if (_isHls && !await _pickHlsQuality(hlsUrl, authUser, authPass)) return;
    if (!mounted) return;
    final hash = _hash.text.trim();
    final t = DownloadTask(
      id: m.newId(),
      url: cleanUrl,
      fileName: name,
      saveDir: dir,
      threads: _threads.round(),
      smart: m.settings.smartParts,
      kind: _isFtp ? TaskKind.ftp : (_isHls ? TaskKind.hls : TaskKind.http),
      headers: parseHeaderLines(_headers.text),
      cookies: _cookies.text.trim(),
      userAgent: _ua.text.trim(),
      authUser: authUser,
      authPass: authPass,
      proxy: _proxyConfig(),
      scheduledAt: _schedule,
      hashAlgo: hash.isNotEmpty ? (algoForDigest(hash) ?? _algo) : _algo,
      expectedHash: hash,
      hlsVariantUrl: _isHls ? _hlsVariant?.uri.toString() : null,
      hlsQuality: _isHls && _hlsVariant != null ? variantLabel(_hlsVariant!) : '',
      hlsSeparateAudio: _isHls && _hlsSeparateAudio,
    );
    if (_probe != null && _probe!.statusCode < 400 && !_isHls && !_isFtp && _probe!.finalUrl == cleanUrl) {
      // reuse the probe so the download starts instantly
      t.totalBytes = _probe!.total;
      t.resumable = _probe!.resumable;
      t.etag = _probe!.etag;
      t.lastModified = _probe!.lastModified;
    }
    m.add(t, startNow: startNow, replaceExisting: replace);
    if (mounted) Navigator.pop(context);
  }

  /// v1.8 auto-match: an unfinished download with the same file name and
  /// size as the probed link (keeps its parts when the link is reused).
  (DownloadTask, RefreshCheck)? _refreshMatch() {
    final pr = _probe;
    final url = _url.text.trim();
    if (pr == null || pr.statusCode >= 400 || pr.total <= 0 || _isHls || _isFtp || _isMagnet) return null;
    if (_matchDismissedFor == url) return null;
    final clean = Uri.tryParse(url) == null ? url : splitAuth(Uri.parse(url)).uri.toString();
    final names = {_name.text.trim(), if (pr.fileName != null) pr.fileName!, fileNameFromUrl(pr.finalUrl), fileNameFromUrl(clean)};
    for (final n in names) {
      final t = findRefreshCandidate(widget.services.manager.tasks, fileName: sanitizeFileName(n), size: pr.total, url: clean);
      if (t == null) continue;
      final c = evaluateRefresh(t, pr);
      if (c.canKeep) return (t, c);
    }
    return null;
  }

  Future<void> _useAsNewLink(DownloadTask t, RefreshCheck c) async {
    final hdrs = parseHeaderLines(_headers.text);
    final ok = await widget.services.manager.refreshLink(t.id, _url.text.trim(),
        check: c,
        keepParts: true,
        // Headers / cookies that came with the new link (e.g. from the browser)
        // replace the old ones; otherwise the download keeps its own.
        headers: hdrs.isEmpty ? null : hdrs,
        cookies: _cookies.text.trim().isEmpty ? null : _cookies.text.trim());
    if (!mounted) return;
    final messenger = ScaffoldMessenger.maybeOf(context);
    Navigator.pop(context);
    messenger?.showSnackBar(SnackBar(content: Text(ok ? tr('لینک به‌روز شد — ادامه‌ی دانلود') : tr('تازه‌سازی لینک انجام نشد'))));
  }

  Widget _matchBanner(DownloadTask t, RefreshCheck c) {
    final p = context.pal;
    return Container(
      key: const ValueKey('refresh-match'),
      margin: const EdgeInsets.only(top: 10),
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: Neon.cyan.withValues(alpha: .10),
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: Neon.cyan.withValues(alpha: .35)),
      ),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Row(children: [
          const Icon(Icons.link_rounded, color: Neon.cyan, size: 20),
          const SizedBox(width: 8),
          Expanded(
              child: Text(tr('این لینک همان فایل یک دانلود ناتمام است'),
                  style: TextStyle(fontWeight: FontWeight.w700, color: p.text, fontSize: 13.5))),
        ]),
        const SizedBox(height: 4),
        Text('${t.fileName} · ${keptLineShort(t)}', maxLines: 2, overflow: TextOverflow.ellipsis, style: TextStyle(color: p.muted, fontSize: 12)),
        if (c.warn) ...[
          const SizedBox(height: 4),
          Text(tr('حجم یکسان است ولی نسخه‌ی فایل روی سرور (ETag / Last-Modified) فرق دارد. شاید فایل عوض شده باشد؛ اگر مطمئنی ادامه بده.'),
              style: const TextStyle(color: Neon.yellow, fontSize: 12)),
        ],
        const SizedBox(height: 8),
        FilledButton.icon(
          key: const ValueKey('refresh-match-use'),
          onPressed: () => _useAsNewLink(t, c),
          icon: const Icon(Icons.play_arrow_rounded),
          label: Text(tr('استفاده به‌عنوان لینک جدید دانلود قبلی (نگه‌داشتن {a} دانلودشده)', {'a': sz(t.downloadedBytes)}),
              textAlign: TextAlign.center),
        ),
        const SizedBox(height: 6),
        OutlinedButton(
          key: const ValueKey('refresh-match-new'),
          onPressed: () => setState(() => _matchDismissedFor = _url.text.trim()),
          child: Text(tr('افزودن به‌عنوان دانلود جدید')),
        ),
      ]),
    );
  }

  Future<void> _pickSchedule() async {
    final now = DateTime.now();
    final d = await showDatePicker(context: context, firstDate: now, lastDate: now.add(const Duration(days: 365)), initialDate: _schedule ?? now);
    if (d == null || !mounted) return;
    final t = await showTimePicker(context: context, initialTime: TimeOfDay.fromDateTime(_schedule ?? now.add(const Duration(hours: 1))));
    if (t == null) return;
    setState(() => _schedule = DateTime(d.year, d.month, d.day, t.hour, t.minute));
  }

  @override
  Widget build(BuildContext context) {
    final p = context.pal;
    final bottom = MediaQuery.of(context).viewInsets.bottom;
    return Padding(
      padding: EdgeInsets.only(bottom: bottom),
      child: ListView(
        shrinkWrap: true,
        padding: const EdgeInsets.fromLTRB(18, 0, 18, 22),
        children: [
          Row(children: [
            const NeonTile(Icons.add_link_rounded, Neon.cyan, size: 40),
            const SizedBox(width: 12),
            Text(tr('دانلود جدید'), style: TextStyle(fontSize: 18, fontWeight: FontWeight.w800, color: p.text)),
            const Spacer(),
            if (_probing) const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2)),
          ]),
          const SizedBox(height: 16),
          TextField(
            controller: _url,
            textDirection: TextDirection.ltr,
            keyboardType: TextInputType.url,
            decoration: InputDecoration(
              labelText: tr('آدرس (URL / magnet)'),
              prefixIcon: const Icon(Icons.link_rounded),
              suffixIcon: IconButton(
                  icon: const Icon(Icons.content_paste_rounded),
                  onPressed: () async {
                    final d = await Clipboard.getData(Clipboard.kTextPlain);
                    final u = urlsInText(d?.text ?? '');
                    if (u.isNotEmpty) _url.text = u.first;
                  }),
            ),
          ),
          const SizedBox(height: 8),
          _infoRow(),
          if (_refreshMatch() case (final mt, final mc)) _matchBanner(mt, mc),
          const SizedBox(height: 10),
          if (!_isMagnet) ...[
            TextField(
              controller: _name,
              onChanged: (_) => _nameEdited = true,
              decoration: InputDecoration(labelText: tr('نام فایل'), prefixIcon: Icon(Icons.drive_file_rename_outline_rounded)),
            ),
            const SizedBox(height: 10),
            TextField(
              controller: _dir,
              textDirection: TextDirection.ltr,
              decoration: InputDecoration(
                labelText: tr('پوشه‌ی ذخیره'),
                prefixIcon: const Icon(Icons.folder_rounded),
                suffixIcon: IconButton(
                    tooltip: tr('پیش‌فرض'),
                    icon: const Icon(Icons.restore_rounded),
                    onPressed: () => _dir.text = widget.services.manager.settings.saveDir),
              ),
            ),
            const SizedBox(height: 8),
            Row(children: [
              // Smart download: the slider is the maximum, the size picks the count.
              Text(widget.services.manager.settings.smartParts ? tr('حداکثر رشته‌ها') : tr('تعداد رشته‌ها'),
                  style: TextStyle(color: p.muted)),
              Expanded(
                child: Slider(
                    value: _threads, min: 1, max: 32, divisions: 31, label: fa(_threads.round()), onChanged: (v) => setState(() => _threads = v)),
              ),
              SizedBox(width: 30, child: Text(fa(_threads.round()), style: const TextStyle(fontWeight: FontWeight.w800, color: Neon.cyan))),
            ]),
            _scheduleRow(),
            const SizedBox(height: 6),
            _advanced(),
          ],
          const SizedBox(height: 16),
          Row(children: [
            Expanded(
              child: FilledButton.icon(
                onPressed: () => _submit(true),
                icon: const Icon(Icons.download_rounded),
                label: Text(_schedule != null ? tr('زمان‌بندی (Start)') : tr('شروع (Start)')),
              ),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: OutlinedButton.icon(
                onPressed: () => _submit(false),
                icon: const Icon(Icons.playlist_add_rounded),
                label: Text(tr('صف (Queue)')),
              ),
            ),
          ]),
        ],
      ),
    );
  }

  Widget _infoRow() {
    final p = context.pal;
    final chips = <Widget>[];
    Widget chip(String t, Color c, IconData i) => Container(
          margin: const EdgeInsetsDirectional.only(end: 6, top: 4),
          padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 4),
          decoration: BoxDecoration(color: c.withValues(alpha: .12), borderRadius: BorderRadius.circular(10)),
          child: Row(mainAxisSize: MainAxisSize.min, children: [
            Icon(i, size: 14, color: c),
            const SizedBox(width: 4),
            Text(t, style: TextStyle(fontSize: 12, color: c, fontWeight: FontWeight.w600)),
          ]),
        );
    if (_isMagnet) chips.add(chip(tr('مگنت / تورنت'), Neon.orange, Icons.share_rounded));
    if (_isFtp) chips.add(chip('FTP', Neon.cyan, Icons.cloud_download_rounded));
    if (_isHls) chips.add(chip(tr('استریم HLS — همه‌ی قطعات ادغام می‌شوند'), Neon.green, Icons.live_tv_rounded));
    final pr = _probe;
    if (pr != null && pr.statusCode < 400 && !_isHls) {
      chips.add(chip(pr.total > 0 ? sz(pr.total) : tr('حجم نامشخص'), Neon.cyan, Icons.data_usage_rounded));
      chips.add(pr.resumable
          ? chip(tr('قابل ادامه (Range)'), Neon.green, Icons.check_circle_rounded)
          : chip(tr('بدون پشتیبانی ادامه — تک‌رشته'), Neon.orange, Icons.warning_amber_rounded));
      if (widget.services.manager.settings.smartParts && pr.resumable && pr.total > 0 && !_isFtp) {
        final n = smartPartCount(pr.total, _threads.round());
        chips.add(Container(
            key: const ValueKey('smart-parts-chip'),
            child: chip(tr('دانلود هوشمند: {n} بخش', {'n': fa(n)}), Neon.cyan, Icons.auto_awesome_rounded)));
      }
    }
    if (_probeError != null) chips.add(chip(_probeError!, Neon.red, Icons.error_outline_rounded));
    if (chips.isEmpty) return Text(tr('لینک را وارد کن تا اطلاعات فایل بررسی شود.'), style: TextStyle(color: p.muted, fontSize: 12));
    return Wrap(children: chips);
  }

  Widget _scheduleRow() {
    final p = context.pal;
    return Row(children: [
      Icon(Icons.schedule_rounded, color: _schedule != null ? Neon.purple : p.muted, size: 20),
      const SizedBox(width: 8),
      Expanded(
          child: Text(_schedule == null ? tr('زمان‌بندی (Schedule): بلافاصله') : tr('شروع در {date}', {'date': jalaliStr(_schedule!)}),
              style: TextStyle(color: _schedule != null ? Neon.purple : p.muted))),
      if (_schedule != null) IconButton(onPressed: () => setState(() => _schedule = null), icon: const Icon(Icons.close_rounded, size: 18)),
      TextButton(onPressed: _pickSchedule, child: Text(tr('تنظیم تاریخ/ساعت'))),
    ]);
  }

  Widget _advanced() {
    final p = context.pal;
    return Theme(
      data: Theme.of(context).copyWith(dividerColor: Colors.transparent),
      child: Container(
        decoration: BoxDecoration(borderRadius: BorderRadius.circular(16), border: Border.all(color: p.line)),
        child: ExpansionTile(
          shape: const RoundedRectangleBorder(),
          leading: const Icon(Icons.tune_rounded, color: Neon.purple),
          title: Text(tr('تنظیمات پیشرفته (Advanced Options)'), style: TextStyle(fontWeight: FontWeight.w700, fontSize: 14)),
          subtitle: Text(tr('پروکسی، کوکی، هدر، User-Agent، ورود، چک‌سام'), style: TextStyle(color: p.muted, fontSize: 12)),
          childrenPadding: const EdgeInsets.fromLTRB(12, 0, 12, 12),
          children: [
            const SizedBox(height: 4),
            Align(alignment: AlignmentDirectional.centerStart, child: Text(tr('پروکسی همین دانلود'), style: TextStyle(color: p.muted, fontSize: 12.5))),
            const SizedBox(height: 6),
            SegmentedButton<_ProxyMode>(
              showSelectedIcon: false,
              segments: [
                ButtonSegment(value: _ProxyMode.global, label: Text(tr('پیش‌فرض'))),
                ButtonSegment(value: _ProxyMode.none, label: Text(tr('بدون'))),
                ButtonSegment(value: _ProxyMode.http, label: Text('HTTP')),
                ButtonSegment(value: _ProxyMode.socks5, label: Text('SOCKS5')),
              ],
              selected: {_proxy},
              onSelectionChanged: (v) => setState(() => _proxy = v.first),
            ),
            if (_proxy == _ProxyMode.http || _proxy == _ProxyMode.socks5) ...[
              const SizedBox(height: 8),
              Row(children: [
                Expanded(flex: 3, child: TextField(controller: _pHost, textDirection: TextDirection.ltr, decoration: const InputDecoration(labelText: 'Host'))),
                const SizedBox(width: 8),
                Expanded(
                    flex: 2,
                    child: TextField(controller: _pPort, keyboardType: TextInputType.number, textDirection: TextDirection.ltr, decoration: const InputDecoration(labelText: 'Port'))),
              ]),
              const SizedBox(height: 8),
              Row(children: [
                Expanded(child: TextField(controller: _pUser, textDirection: TextDirection.ltr, decoration: InputDecoration(labelText: tr('User (اختیاری)')))),
                const SizedBox(width: 8),
                Expanded(
                    child: TextField(controller: _pPass, obscureText: true, textDirection: TextDirection.ltr, decoration: const InputDecoration(labelText: 'Password'))),
              ]),
            ],
            const SizedBox(height: 12),
            Align(
                alignment: AlignmentDirectional.centerStart,
                child: Text(tr('ورود (Basic Auth / FTP)'), style: TextStyle(color: p.muted, fontSize: 12.5))),
            const SizedBox(height: 6),
            Row(children: [
              Expanded(
                  child: TextField(
                      controller: _authUser,
                      textDirection: TextDirection.ltr,
                      decoration: InputDecoration(labelText: tr('نام کاربری'), prefixIcon: const Icon(Icons.person_rounded)))),
              const SizedBox(width: 8),
              Expanded(
                  child: TextField(
                      controller: _authPass,
                      textDirection: TextDirection.ltr,
                      obscureText: true,
                      decoration: InputDecoration(labelText: tr('رمز عبور'), prefixIcon: const Icon(Icons.lock_rounded)))),
            ]),
            const SizedBox(height: 12),
            TextField(
              controller: _cookies,
              textDirection: TextDirection.ltr,
              maxLines: 2,
              minLines: 1,
              decoration: InputDecoration(labelText: tr('کوکی (Cookie)'), hintText: 'name=value; name2=value2', prefixIcon: Icon(Icons.cookie_rounded)),
            ),
            const SizedBox(height: 10),
            TextField(
              controller: _headers,
              textDirection: TextDirection.ltr,
              maxLines: 4,
              minLines: 2,
              decoration: InputDecoration(labelText: tr('هدرهای سفارشی (هر خط یک هدر)'), hintText: 'Referer: https://example.com\nAuthorization: Bearer …'),
            ),
            const SizedBox(height: 10),
            UaField(controller: _ua, label: 'User-Agent'),
            const SizedBox(height: 12),
            Row(children: [
              Expanded(
                child: TextField(
                  controller: _hash,
                  textDirection: TextDirection.ltr,
                  onChanged: (v) {
                    final a = algoForDigest(v);
                    if (a != null) setState(() => _algo = a);
                  },
                  decoration: InputDecoration(labelText: tr('هش مورد انتظار (اختیاری)'), prefixIcon: Icon(Icons.verified_user_rounded)),
                ),
              ),
              const SizedBox(width: 8),
              DropdownButton<String>(
                value: _algo,
                underline: const SizedBox(),
                items: [for (final a in kHashAlgos) DropdownMenuItem(value: a, child: Text(a.toUpperCase().replaceAll('SHA', 'SHA-')))],
                onChanged: (v) => setState(() => _algo = v!),
              ),
            ]),
          ],
        ),
      ),
    );
  }
}
