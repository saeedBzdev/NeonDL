import 'dart:io';

import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:qr_flutter/qr_flutter.dart';

import '../core/checksum.dart';
import '../core/fmt.dart';
import '../core/models.dart';
import '../core/segments.dart';
import '../services.dart';
import 'downloads_page.dart';
import 'file_open.dart';
import 'home.dart';
import 'refresh_sheet.dart';
import 'theme.dart';
import '../l10n/l10n.dart';

Future<void> showTaskSheet(BuildContext context, Services s, DownloadTask t) => showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      builder: (c) => ManagerBuilder(manager: s.manager, builder: (c) => _TaskSheet(services: s, task: t)),
    );

Future<void> showQr(BuildContext context, String data, {String title = 'QR Code'}) => showDialog(
      context: context,
      builder: (c) => AlertDialog(
        title: Text(title),
        content: SizedBox(
          width: 260,
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            Container(
              padding: const EdgeInsets.all(12),
              decoration: BoxDecoration(color: Colors.white, borderRadius: BorderRadius.circular(16)),
              child: QrImageView(data: data, size: 230, backgroundColor: Colors.white),
            ),
            const SizedBox(height: 10),
            SelectableText(data, textDirection: TextDirection.ltr, maxLines: 3, style: const TextStyle(fontSize: 11.5)),
          ]),
        ),
        actions: [
          TextButton(
              onPressed: () {
                Clipboard.setData(ClipboardData(text: data));
                Navigator.pop(c);
              },
              child: Text(tr('کپی لینک'))),
          FilledButton(onPressed: () => Navigator.pop(c), child: Text(tr('بستن'))),
        ],
      ),
    );

class _TaskSheet extends StatefulWidget {
  final Services services;
  final DownloadTask task;
  const _TaskSheet({required this.services, required this.task});
  @override
  State<_TaskSheet> createState() => _TaskSheetState();
}

class _TaskSheetState extends State<_TaskSheet> {
  final _expected = TextEditingController();
  String _algo = 'sha256';
  String? _computed;
  bool _hashing = false;

  @override
  void initState() {
    super.initState();
    final t = widget.task;
    _expected.text = t.expectedHash;
    _algo = t.hashAlgo;
    _computed = t.hashResult;
  }

  Future<void> _hash() async {
    final t = widget.task;
    if (!File(t.filePath).existsSync()) return;
    setState(() => _hashing = true);
    final a = algoForDigest(_expected.text) ?? _algo;
    final h = await fileHashIsolate(t.filePath, a);
    if (!mounted) return;
    setState(() {
      _algo = a;
      _computed = h;
      _hashing = false;
      t.hashAlgo = a;
      t.hashResult = h;
      t.expectedHash = _expected.text.trim();
      t.hashOk = t.expectedHash.isEmpty ? null : hashMatches(t.expectedHash, h);
    });
    widget.services.manager.save();
  }

  @override
  Widget build(BuildContext context) {
    final t = widget.task;
    final m = widget.services.manager;
    final p = context.pal;
    final c = colorForTask(t);
    Widget kv(String k, String v, {bool ltr = false}) => Padding(
          padding: const EdgeInsets.symmetric(vertical: 4),
          child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
            SizedBox(width: 92, child: Text(k, style: TextStyle(color: p.muted, fontSize: 13))),
            Expanded(
                child: SelectableText(v,
                    textDirection: ltr ? TextDirection.ltr : null, style: TextStyle(fontSize: 13, color: p.text), maxLines: 4)),
          ]),
        );
    final ok = t.hashOk;
    return ListView(shrinkWrap: true, padding: const EdgeInsets.fromLTRB(18, 0, 18, 24), children: [
      Row(children: [
        NeonTile(iconForTask(t), c, size: 48),
        const SizedBox(width: 12),
        Expanded(child: Text(t.fileName, maxLines: 2, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 16, fontWeight: FontWeight.w800, color: p.text))),
      ]),
      const SizedBox(height: 14),
      TaskProgressBar(t.progress,
          parts: t.status == TaskStatus.completed ? null : partProgress(t, live: m.livePositions(t.id)),
          color: c,
          active: t.status == TaskStatus.downloading),
      const SizedBox(height: 6),
      Text('${statusFa(t, networkBlocked: m.networkBlocked)} · ${fa((t.progress * 100).toStringAsFixed(1))}$pct', style: TextStyle(color: c, fontWeight: FontWeight.w700)),
      if ((t.kind == TaskKind.http || t.kind == TaskKind.ftp) && t.segments.length > 1) ...[
        const SizedBox(height: 10),
        _SegmentsView(task: t),
      ],
      const SizedBox(height: 10),
      kv(tr('لینک'), t.url, ltr: true),
      kv(tr('مسیر'), t.kind == TaskKind.torrent ? '${t.saveDir}/${t.fileName}' : t.filePath, ltr: true),
      kv(tr('حجم'), fa('${sz(t.downloadedBytes)} / ${sz(t.totalBytes)}')),
      kv(tr('نوع'), switch (t.kind) { TaskKind.http => 'HTTP ${t.resumable ? tr('(قابل ادامه)') : tr('(تک‌رشته)')}', TaskKind.hls => 'HLS · ${tr('{a}/{b} قطعه', {'a': fa(t.hlsDone), 'b': fa(t.hlsTotal)})}', TaskKind.torrent => tr('تورنت'), TaskKind.ftp => 'FTP' }),
      // Connections actually used (v1.6); before the start: the fixed count or "smart (max n)".
      kv(tr('رشته‌ها'), _partsLabel(t)),
      if (t.proxy != null && t.proxy!.enabled) kv(tr('پروکسی'), t.proxy.toString(), ltr: true),
      if (t.peakSpeed > 0) kv(tr('بیشینه سرعت'), sp(t.peakSpeed)),
      // Unknown creation date (records saved before createdAt existed):
      // show nothing instead of a 1970 date.
      if (t.createdAt.millisecondsSinceEpoch > 0) kv(tr('ایجاد'), jalaliStr(t.createdAt)),
      if (t.completedAt != null) kv(tr('پایان'), jalaliStr(t.completedAt!)),
      if (t.error != null) kv(tr('پیام'), t.error!),
      const SizedBox(height: 10),
      Wrap(spacing: 8, runSpacing: 8, children: [
        if (t.status == TaskStatus.paused || t.status == TaskStatus.queued || t.status == TaskStatus.scheduled || t.status == TaskStatus.waiting)
          FilledButton.icon(onPressed: () => m.resume(t.id), icon: const Icon(Icons.play_arrow_rounded), label: Text(tr('شروع / ادامه'))),
        if (t.isActive) OutlinedButton.icon(onPressed: () => m.pause(t.id), icon: const Icon(Icons.pause_rounded), label: Text(tr('توقف'))),
        if (t.status == TaskStatus.failed || t.status == TaskStatus.completed)
          OutlinedButton.icon(
              onPressed: () => m.retry(t.id),
              icon: const Icon(Icons.refresh_rounded),
              label: Text(t.status == TaskStatus.failed ? tr('تلاش دوباره') : tr('دانلود مجدد'))),
        // v1.8: give an unfinished download a new (fresh) link and keep its parts.
        if (t.status != TaskStatus.completed)
          (t.linkExpired ? FilledButton.icon : OutlinedButton.icon)(
              key: const ValueKey('sheet-refresh-link'),
              onPressed: () => showRefreshLinkSheet(context, widget.services, t),
              icon: const Icon(Icons.link_rounded),
              label: Text(tr('تازه‌سازی لینک'))),
        if (t.status == TaskStatus.completed)
          FilledButton.icon(
              key: const ValueKey('sheet-open'),
              onPressed: () => openTaskFile(context, widget.services, t),
              icon: const Icon(Icons.open_in_new_rounded),
              label: Text(tr('باز کردن'))),
        if (widget.services.isWindows)
          OutlinedButton.icon(
              key: const ValueKey('sheet-folder'),
              onPressed: () => widget.services.showInFolder(taskFilePath(t)),
              icon: const Icon(Icons.folder_open_rounded),
              label: Text(tr('نمایش در پوشه'))),
        OutlinedButton.icon(onPressed: () => showQr(context, t.magnet ?? t.url), icon: const Icon(Icons.qr_code_2_rounded), label: const Text('QR Code')),
        OutlinedButton.icon(
            onPressed: () {
              Clipboard.setData(ClipboardData(text: t.magnet ?? t.url));
              ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(tr('لینک کپی شد'))));
            },
            icon: const Icon(Icons.copy_rounded),
            label: Text(tr('کپی لینک'))),
        OutlinedButton.icon(
            style: OutlinedButton.styleFrom(foregroundColor: Neon.red),
            onPressed: () async {
              final withFile = await confirmDelete(context, 1);
              if (withFile == null) return;
              await m.remove(t.id, deleteFile: withFile);
              if (context.mounted) Navigator.pop(context);
            },
            icon: const Icon(Icons.delete_outline_rounded),
            label: Text(tr('حذف'))),
      ]),
      if (t.kind != TaskKind.torrent) ...[
        SectionTitle(tr('بررسی صحت فایل (Checksum)')),
        Row(children: [
          Expanded(
            child: TextField(
              controller: _expected,
              textDirection: TextDirection.ltr,
              decoration: InputDecoration(labelText: tr('هش مورد انتظار را بچسبان')),
              onChanged: (v) {
                final a = algoForDigest(v);
                if (a != null) setState(() => _algo = a);
              },
            ),
          ),
          const SizedBox(width: 8),
          DropdownButton<String>(
            value: _algo,
            underline: const SizedBox(),
            items: [for (final a in kHashAlgos) DropdownMenuItem(value: a, child: Text(a.toUpperCase()))],
            onChanged: (v) => setState(() => _algo = v!),
          ),
        ]),
        const SizedBox(height: 8),
        Row(children: [
          FilledButton.icon(
            onPressed: _hashing || t.status != TaskStatus.completed ? null : _hash,
            icon: _hashing
                ? const SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2))
                : const Icon(Icons.fingerprint_rounded),
            label: Text(tr('محاسبه و مقایسه')),
          ),
          const SizedBox(width: 10),
          if (ok != null)
            Row(children: [
              Icon(ok ? Icons.verified_rounded : Icons.gpp_bad_rounded, color: ok ? Neon.green : Neon.red),
              const SizedBox(width: 4),
              Text(ok ? tr('مطابقت دارد') : tr('مطابقت ندارد!'), style: TextStyle(color: ok ? Neon.green : Neon.red, fontWeight: FontWeight.w700)),
            ]),
        ]),
        if (_computed != null) ...[
          const SizedBox(height: 8),
          SelectableText('${t.hashAlgo.toUpperCase()}: $_computed', textDirection: TextDirection.ltr, style: TextStyle(fontSize: 11.5, color: p.muted)),
        ],
      ],
    ]);
  }
}

String _partsLabel(DownloadTask t) {
  if (t.kind != TaskKind.http && t.kind != TaskKind.ftp) return fa(t.threads);
  final decided = t.parts > 0 || t.segments.isNotEmpty || (t.totalBytes > 0 && !t.resumable);
  if (decided) {
    final n = effectivePartCount(t);
    return t.smart ? '${fa(n)} · ${tr('هوشمند')}' : fa(n);
  }
  return t.smart ? tr('هوشمند (حداکثر {n})', {'n': fa(t.threads)}) : fa(t.threads);
}

/// Visual map of segments (which byte ranges are done).
class _SegmentsView extends StatelessWidget {
  final DownloadTask task;
  const _SegmentsView({required this.task});
  @override
  Widget build(BuildContext context) {
    final total = task.totalBytes;
    if (total <= 0) return const SizedBox();
    return SizedBox(
      height: 14,
      child: CustomPaint(painter: _SegPainter(task.segments, total, context.pal.line), size: const Size(double.infinity, 14)),
    );
  }
}

class _SegPainter extends CustomPainter {
  final List<Segment> segs;
  final int total;
  final Color bg;
  _SegPainter(this.segs, this.total, this.bg);
  @override
  void paint(Canvas canvas, Size size) {
    final r = RRect.fromRectAndRadius(Offset.zero & size, const Radius.circular(5));
    canvas.save();
    canvas.clipRRect(r);
    canvas.drawRect(Offset.zero & size, Paint()..color = bg);
    final paint = Paint()..color = Neon.cyan;
    for (final s in segs) {
      final done = s.done.clamp(0, s.length);
      if (done <= 0) continue;
      // RTL layout: draw from the right edge
      final x1 = size.width - (s.start + done) / total * size.width;
      final x2 = size.width - s.start / total * size.width;
      canvas.drawRect(Rect.fromLTRB(x1, 0, x2, size.height), paint);
    }
    final sep = Paint()..color = Colors.black.withValues(alpha: .35);
    for (final s in segs) {
      final x = size.width - s.start / total * size.width;
      canvas.drawRect(Rect.fromLTWH(x - .5, 0, 1, size.height), sep);
    }
    canvas.restore();
  }

  @override
  bool shouldRepaint(covariant CustomPainter old) => true;
}
