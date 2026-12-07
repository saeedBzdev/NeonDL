// v1.8.0 — "Refresh link" sheet (تازه‌سازی لینک): paste a fresh URL for an
// unfinished download, check it (same probe the engine uses: GET with
// Range 0-0), compare the size with the task, then keep the downloaded parts
// and resume — or start over with the new link when the file differs.
// Logic lives in core/refresh.dart; this file is only the UI.
import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';

import '../core/engine.dart';
import '../core/fmt.dart';
import '../core/links.dart';
import '../core/models.dart';
import '../core/net.dart';
import '../core/refresh.dart';
import '../l10n/l10n.dart';
import '../services.dart';
import 'theme.dart';
import 'ua_field.dart';

/// Probe used by the sheet (tests replace it; real one = engine's probeUrl).
typedef RefreshProber = Future<ProbeResult> Function(String url, DownloadTask t, ProxyConfig? proxy,
    {required Map<String, String> headers, required String cookies, required String userAgent});

RefreshProber refreshProber = (url, t, proxy, {required headers, required cookies, required userAgent}) => probeUrl(url,
    proxy: proxy, headers: headers, cookies: cookies, userAgent: userAgent, authUser: t.authUser, authPass: t.authPass);

/// Opens the sheet for [t]. [url] pre-fills the field (else the clipboard
/// is used when it holds a link).
Future<void> showRefreshLinkSheet(BuildContext context, Services s, DownloadTask t, {String? url}) {
  return showModalBottomSheet(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    builder: (c) => RefreshLinkSheet(services: s, task: t, initialUrl: url),
  );
}

/// Short "kept" line: "12.4 MB downloaded of 80 MB".
String keptLine(DownloadTask t) => t.totalBytes > 0
    ? tr('{a} از {b} دانلود شده', {'a': sz(t.downloadedBytes), 'b': sz(t.totalBytes)})
    : tr('{a} دانلود شده', {'a': sz(t.downloadedBytes)});

/// Localized explanation of a [RefreshCheck].
String verdictText(DownloadTask t, RefreshCheck c) {
  final p = c.probe;
  return switch (c.verdict) {
    RefreshVerdict.ok => tr('حجم فایل یکسان است. بخش‌های دانلودشده نگه داشته می‌شوند.'),
    RefreshVerdict.validatorsChanged =>
      tr('حجم یکسان است ولی نسخه‌ی فایل روی سرور (ETag / Last-Modified) فرق دارد. شاید فایل عوض شده باشد؛ اگر مطمئنی ادامه بده.'),
    RefreshVerdict.sizeUnknown => tr('حجم فایل نامشخص است، پس نمی‌توان بخش‌های قبلی را نگه داشت. فقط شروع دوباره با لینک جدید ممکن است.'),
    RefreshVerdict.sizeMismatch => tr('حجم فایل فرق دارد ({a} به‌جای {b}). این فایل دیگری است؛ فقط شروع دوباره با لینک جدید ممکن است.',
        {'a': sz(p?.total ?? -1), 'b': sz(t.totalBytes)}),
    RefreshVerdict.noResume => tr('سرور از ادامه‌ی دانلود (Range) پشتیبانی نمی‌کند؛ فقط شروع دوباره با لینک جدید ممکن است.'),
    RefreshVerdict.htmlPage => tr('لینک جدید به‌جای فایل یک صفحه‌ی وب برمی‌گرداند. لینک مستقیم فایل را وارد کن.'),
    RefreshVerdict.httpError => tr('لینک جدید کار نمی‌کند (HTTP {code}).', {'code': '${p?.statusCode ?? 0}'}),
    RefreshVerdict.notSupported => tr('تازه‌سازی لینک برای این نوع دانلود پشتیبانی نمی‌شود.'),
  };
}

class RefreshLinkSheet extends StatefulWidget {
  final Services services;
  final DownloadTask task;
  final String? initialUrl;
  const RefreshLinkSheet({super.key, required this.services, required this.task, this.initialUrl});
  @override
  State<RefreshLinkSheet> createState() => _RefreshLinkSheetState();
}

class _RefreshLinkSheetState extends State<RefreshLinkSheet> {
  late final _url = TextEditingController(text: widget.initialUrl ?? '');
  late final _cookies = TextEditingController(text: widget.task.cookies);
  late final _headers = TextEditingController(text: headerLines(widget.task.headers));
  late final _ua = TextEditingController(text: widget.task.userAgent);
  RefreshCheck? _check;
  String? _checkedUrl;
  String? _error;
  bool _busy = false;

  DownloadTask get t => widget.task;
  bool get _supported => refreshSupported(t);

  @override
  void initState() {
    super.initState();
    if (widget.initialUrl == null) _pasteIfLink(onlyIfEmpty: true);
    _url.addListener(() {
      if (_checkedUrl != null && _url.text.trim() != _checkedUrl) setState(() => _check = null);
    });
  }

  Future<void> _pasteIfLink({bool onlyIfEmpty = false}) async {
    try {
      final d = await Clipboard.getData(Clipboard.kTextPlain);
      final u = urlsInText(d?.text ?? '').where((u) => u.startsWith('http')).toList();
      if (u.isEmpty || !mounted) return;
      if (onlyIfEmpty && _url.text.isNotEmpty) return;
      _url.text = u.first;
    } catch (_) {}
  }

  Map<String, String> get _hdrs => parseHeaderLines(_headers.text);

  Future<void> _probe() async {
    final url = _url.text.trim();
    final uri = Uri.tryParse(url);
    if (uri == null || !(uri.scheme == 'http' || uri.scheme == 'https') || uri.host.isEmpty) {
      setState(() => _error = tr('آدرس معتبر نیست'));
      return;
    }
    setState(() {
      _busy = true;
      _error = null;
      _check = null;
    });
    try {
      final m = widget.services.manager;
      final p = await refreshProber(url, t, t.proxy ?? m.settings.proxy,
          headers: _hdrs, cookies: _cookies.text.trim(), userAgent: _ua.text.trim().isEmpty ? kDefaultUA : _ua.text.trim());
      if (!mounted) return;
      setState(() {
        _check = evaluateRefresh(t, p);
        _checkedUrl = url;
      });
    } catch (e) {
      if (mounted) setState(() => _error = '$e'.split('\n').first);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _apply({required bool keep}) async {
    final c = _check;
    if (c == null) return;
    if (!keep) {
      final ok = await showDialog<bool>(
        context: context,
        builder: (d) => AlertDialog(
          title: Text(tr('شروع دوباره با لینک جدید؟')),
          content: Text(tr('{a} دانلودشده پاک می‌شود و دانلود از صفر با لینک جدید شروع می‌شود.', {'a': sz(t.downloadedBytes)})),
          actions: [
            TextButton(onPressed: () => Navigator.pop(d, false), child: Text(tr('لغو'))),
            FilledButton(key: const ValueKey('refresh-confirm-startover'), onPressed: () => Navigator.pop(d, true), child: Text(tr('شروع دوباره'))),
          ],
        ),
      );
      if (ok != true || !mounted) return;
    }
    setState(() => _busy = true);
    final hdrs = _hdrs;
    final ok = await widget.services.manager.refreshLink(t.id, _url.text.trim(),
        check: c,
        keepParts: keep,
        headers: _sameHeaders(hdrs, t.headers) ? null : hdrs,
        cookies: _cookies.text.trim() == t.cookies ? null : _cookies.text.trim(),
        userAgent: _ua.text.trim() == t.userAgent ? null : _ua.text.trim());
    if (!mounted) return;
    setState(() => _busy = false);
    final messenger = ScaffoldMessenger.maybeOf(context);
    Navigator.pop(context);
    messenger?.showSnackBar(SnackBar(
        content: Text(!ok
            ? tr('تازه‌سازی لینک انجام نشد')
            : keep
                ? tr('لینک به‌روز شد — ادامه‌ی دانلود')
                : tr('لینک به‌روز شد — دانلود از اول'))));
  }

  static bool _sameHeaders(Map<String, String> a, Map<String, String> b) =>
      a.length == b.length && a.entries.every((e) => b[e.key] == e.value);

  @override
  Widget build(BuildContext context) {
    final p = context.pal;
    final bottom = MediaQuery.of(context).viewInsets.bottom;
    final c = _check;
    return Padding(
      padding: EdgeInsets.only(bottom: bottom),
      child: ListView(
        key: const ValueKey('refresh-sheet'),
        shrinkWrap: true,
        padding: const EdgeInsets.fromLTRB(18, 0, 18, 22),
        children: [
          Row(children: [
            const NeonTile(Icons.link_rounded, Neon.cyan, size: 40),
            const SizedBox(width: 12),
            Expanded(
              child: Text(tr('تازه‌سازی لینک'),
                  maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 18, fontWeight: FontWeight.w800, color: p.text)),
            ),
            if (_busy) const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2)),
          ]),
          const SizedBox(height: 12),
          Text(t.fileName, maxLines: 2, overflow: TextOverflow.ellipsis, style: TextStyle(fontWeight: FontWeight.w700, color: p.text)),
          const SizedBox(height: 4),
          Text(keptLine(t), style: TextStyle(color: p.muted, fontSize: 12.5)),
          const SizedBox(height: 14),
          if (!_supported) ...[
            _note(Icons.block_rounded, Neon.orange, tr('تازه‌سازی لینک برای این نوع دانلود پشتیبانی نمی‌شود.'), key: 'refresh-unsupported'),
            const SizedBox(height: 14),
            Align(
              alignment: AlignmentDirectional.centerEnd,
              child: FilledButton(onPressed: () => Navigator.pop(context), child: Text(tr('بستن'))),
            ),
          ] else ...[
            TextField(
              key: const ValueKey('refresh-url'),
              controller: _url,
              textDirection: TextDirection.ltr,
              keyboardType: TextInputType.url,
              decoration: InputDecoration(
                labelText: tr('لینک جدید'),
                prefixIcon: const Icon(Icons.link_rounded),
                suffixIcon: IconButton(tooltip: tr('چسباندن'), icon: const Icon(Icons.content_paste_rounded), onPressed: _pasteIfLink),
              ),
              onSubmitted: (_) => _probe(),
            ),
            const SizedBox(height: 8),
            Text(tr('هدرها، کوکی‌ها، Referer و User-Agent فعلی حفظ می‌شوند مگر این‌که پایین تغییرشان بدهی.'),
                style: TextStyle(color: p.muted, fontSize: 12)),
            const SizedBox(height: 6),
            _advanced(),
            if (_error != null) ...[const SizedBox(height: 10), _note(Icons.error_outline_rounded, Neon.red, _error!)],
            if (c != null) ...[
              const SizedBox(height: 12),
              _note(
                c.canKeep ? (c.warn ? Icons.warning_amber_rounded : Icons.check_circle_rounded) : Icons.warning_amber_rounded,
                c.canKeep ? (c.warn ? Neon.yellow : Neon.green) : (c.canStartOver ? Neon.orange : Neon.red),
                verdictText(t, c),
                key: 'refresh-verdict-${c.verdict.name}',
              ),
            ],
            const SizedBox(height: 14),
            if (c == null)
              FilledButton.icon(
                key: const ValueKey('refresh-check'),
                onPressed: _busy ? null : _probe,
                icon: const Icon(Icons.travel_explore_rounded),
                label: Text(tr('بررسی لینک')),
              )
            else
              Wrap(spacing: 8, runSpacing: 8, children: [
                if (c.canKeep)
                  FilledButton.icon(
                    key: const ValueKey('refresh-keep'),
                    onPressed: _busy ? null : () => _apply(keep: true),
                    icon: const Icon(Icons.play_arrow_rounded),
                    label: Text(tr('نگه‌داشتن {a} و ادامه', {'a': sz(t.downloadedBytes)})),
                  ),
                if (c.canStartOver)
                  OutlinedButton.icon(
                    key: const ValueKey('refresh-startover'),
                    onPressed: _busy ? null : () => _apply(keep: false),
                    icon: const Icon(Icons.restart_alt_rounded),
                    label: Text(tr('شروع دوباره با لینک جدید')),
                  ),
                TextButton(onPressed: _busy ? null : _probe, child: Text(tr('بررسی دوباره'))),
              ]),
          ],
        ],
      ),
    );
  }

  Widget _note(IconData i, Color c, String text, {String? key}) => Container(
        key: key == null ? null : ValueKey(key),
        padding: const EdgeInsets.all(10),
        decoration: BoxDecoration(color: c.withValues(alpha: .12), borderRadius: BorderRadius.circular(12)),
        child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Icon(i, color: c, size: 18),
          const SizedBox(width: 8),
          Expanded(child: Text(text, style: TextStyle(color: context.pal.text, fontSize: 12.5))),
        ]),
      );

  Widget _advanced() {
    final p = context.pal;
    return Theme(
      data: Theme.of(context).copyWith(dividerColor: Colors.transparent),
      child: Container(
        decoration: BoxDecoration(borderRadius: BorderRadius.circular(16), border: Border.all(color: p.line)),
        child: ExpansionTile(
          shape: const RoundedRectangleBorder(),
          leading: const Icon(Icons.tune_rounded, color: Neon.purple),
          title: Text(tr('هدرها، کوکی و User-Agent'), style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 14)),
          childrenPadding: const EdgeInsets.fromLTRB(12, 0, 12, 12),
          children: [
            TextField(
              controller: _cookies,
              textDirection: TextDirection.ltr,
              maxLines: 2,
              minLines: 1,
              decoration: InputDecoration(labelText: tr('کوکی (Cookie)'), prefixIcon: const Icon(Icons.cookie_rounded)),
            ),
            const SizedBox(height: 10),
            TextField(
              controller: _headers,
              textDirection: TextDirection.ltr,
              maxLines: 4,
              minLines: 2,
              decoration: InputDecoration(labelText: tr('هدرهای سفارشی (هر خط یک هدر)'), hintText: 'Referer: https://example.com'),
            ),
            const SizedBox(height: 10),
            UaField(controller: _ua, label: 'User-Agent'),
          ],
        ),
      ),
    );
  }
}
