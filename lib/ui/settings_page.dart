import 'dart:async';
import 'dart:io';

import 'package:material_ui/material_ui.dart';

import '../core/backup.dart';
import '../core/fmt.dart';
import '../core/models.dart';
import '../core/scheduler.dart';
import '../services.dart';
import '../core/links.dart';
import 'home.dart' show showLinkPicker;
import 'theme.dart';
import 'ua_field.dart';
import 'update_check_ui.dart';
import '../l10n/l10n.dart';

class SettingsPage extends StatefulWidget {
  final Services services;
  const SettingsPage({super.key, required this.services});
  @override
  State<SettingsPage> createState() => _SettingsPageState();
}

class _SettingsPageState extends State<SettingsPage> {
  late AppSettings st = widget.services.manager.settings;
  late final _dir = TextEditingController(text: st.saveDir);
  late final _pHost = TextEditingController(text: st.proxy.host);
  late final _pPort = TextEditingController(text: st.proxy.port > 0 ? '${st.proxy.port}' : '');
  late final _pUser = TextEditingController(text: st.proxy.user);
  late final _pPass = TextEditingController(text: st.proxy.pass);
  late final _speed = TextEditingController(text: st.speedLimitKBs > 0 ? '${st.speedLimitKBs}' : '');
  late final _ua = TextEditingController(text: st.userAgent);
  late ProxyType _ptype = st.proxy.type;

  Future<void> _save() async {
    st.proxy = ProxyConfig(
        type: _ptype, host: _pHost.text.trim(), port: int.tryParse(_pPort.text.trim()) ?? 0, user: _pUser.text.trim(), pass: _pPass.text);
    st.speedLimitKBs = int.tryParse(_speed.text.trim()) ?? 0;
    st.userAgent = _ua.text.trim().isEmpty ? kDefaultUA : _ua.text.trim();
    final d = _dir.text.trim();
    if (d.isNotEmpty && d != st.saveDir) {
      if (await widget.services.canWrite(d)) {
        st.saveDir = d;
      } else if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(tr('در این پوشه نمی‌توان نوشت؛ «دسترسی به همه فایل‌ها» را فعال کن.'))));
        _dir.text = st.saveDir;
      }
    }
    await widget.services.manager.updateSettings(st);
    if (mounted) setState(() {});
  }

  /// Saves the settings and applies the notification settings (completion
  /// sound / vibration / lock-screen visibility) to the native channel.
  Future<void> _saveNotif() async {
    await _save();
    await widget.services.notifications?.applyNotifSettings(st);
    widget.services.winNotifications?.applySettings(st);
  }

  Future<void> _pickSound() async {
    final r = await widget.services.pickAudioFile();
    if (r == null || !mounted) return;
    st.notifSoundUri = r['uri'] ?? '';
    st.notifSoundName = r['name'] ?? '';
    _saveNotif();
  }

  Future<void> _pickTime(bool start) async {
    final w = st.window;
    final m = start ? w.startMinute : w.endMinute;
    final t = await showTimePicker(context: context, initialTime: TimeOfDay(hour: m ~/ 60, minute: m % 60));
    if (t == null) return;
    final v = t.hour * 60 + t.minute;
    st.window = TimeWindow(enabled: w.enabled, startMinute: start ? v : w.startMinute, endMinute: start ? w.endMinute : v);
    _save();
  }

  Timer? _uaTimer;
  void _uaDebounce() {
    _uaTimer?.cancel();
    _uaTimer = Timer(const Duration(milliseconds: 600), _save);
  }

  @override
  void dispose() {
    _uaTimer?.cancel();
    super.dispose();
  }

  Future<void> _setLook({AppStyle? style, String? bg, String? lang}) async {
    if (style != null) st.style = style;
    if (bg != null) st.background = bg;
    if (lang != null) st.language = lang;
    await widget.services.manager.updateSettings(st);
    if (mounted) setState(() {});
  }

  Widget _languagePicker() {
    final cur = langFromCode(st.language);
    return SizedBox(
        width: double.infinity,
        child: Wrap(spacing: 8, runSpacing: 8, children: [
      for (final l in AppLang.values)
        ChoiceChip(
          key: ValueKey('lang-${l.name}'),
          avatar: cur == l ? Icon(Icons.check_rounded, size: 18, color: context.pal.accent) : null,
          showCheckmark: false,
          label: Text(l.nativeName, style: const TextStyle(fontWeight: FontWeight.w700)),
          selected: cur == l,
          onSelected: (_) => _setLook(lang: l.name),
        ),
    ]));
  }

  Widget _stylePicker() {
    final p = context.pal;
    Widget card(AppStyle s, String title, String sub, Widget preview) {
      final on = st.style == s;
      return Expanded(
        child: InkWell(
          key: ValueKey('style-${s.name}'),
          borderRadius: BorderRadius.circular(18),
          onTap: () => _setLook(style: s),
          child: AnimatedContainer(
            duration: const Duration(milliseconds: 200),
            padding: const EdgeInsets.all(8),
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(18),
              border: Border.all(color: on ? p.accent : p.line, width: on ? 2 : 1),
              color: on ? p.accent.withValues(alpha: .08) : Colors.transparent,
            ),
            child: Column(mainAxisAlignment: MainAxisAlignment.start, children: [
              SizedBox(height: 62, child: preview),
              const SizedBox(height: 6),
              Text(title, maxLines: 1, overflow: TextOverflow.ellipsis, textAlign: TextAlign.center,
                  style: TextStyle(color: p.text, fontWeight: FontWeight.w800, fontSize: 12.5)),
              Text(sub, maxLines: 3, overflow: TextOverflow.ellipsis, textAlign: TextAlign.center,
                  style: TextStyle(color: p.muted, fontSize: 10.5, height: 1.25)),
            ]),
          ),
        ),
      );
    }

    Widget mini(List<Color> bg, Color cardC, Color accent, {double r = 8, bool glass = false}) => ClipRRect(
          borderRadius: BorderRadius.circular(12),
          child: Container(
            decoration: BoxDecoration(gradient: LinearGradient(begin: Alignment.topLeft, end: Alignment.bottomRight, colors: bg.length > 1 ? bg : [bg[0], bg[0]])),
            padding: const EdgeInsets.all(8),
            child: Column(mainAxisAlignment: MainAxisAlignment.spaceBetween, children: [
              Container(height: 14, decoration: BoxDecoration(color: cardC, borderRadius: BorderRadius.circular(r), border: glass ? Border.all(color: Colors.white54) : null)),
              Container(height: 14, decoration: BoxDecoration(color: cardC, borderRadius: BorderRadius.circular(r), border: glass ? Border.all(color: Colors.white54) : null)),
              Row(mainAxisAlignment: MainAxisAlignment.center, children: [
                Container(width: 14, height: 14, decoration: BoxDecoration(color: accent, shape: BoxShape.circle)),
              ]),
            ]),
          ),
        );

    return IntrinsicHeight(
        child: Row(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      card(AppStyle.neon, tr('نئون تیره'), tr('پوسته‌ی کلاسیک نئون دانلود'),
          mini(const [Neon.navy, Color(0xFF14204A)], Neon.card, Neon.cyan)),
      const SizedBox(width: 8),
      card(AppStyle.materialYou, 'Material You', tr('رنگ پویا از والپیپر (اندروید ۱۲+)'),
          mini(const [Color(0xFFF7F2FA), Color(0xFFEADDFF)], const Color(0xFFE8DEF8), const Color(0xFF6750A4), r: 14)),
      const SizedBox(width: 8),
      card(AppStyle.glass, tr('شیشه‌ی مایع'), tr('سطوح شیشه‌ای مات و شفاف'),
          mini(const [Color(0xFF3B1E7A), Color(0xFF0E7490), Color(0xFF10B981)], Colors.white.withValues(alpha: .22), const Color(0xFF7DF9FF), r: 10, glass: true)),
    ]));
  }

  Widget _backgroundPicker() {
    final p = context.pal;
    final cur = bgById(st.background);
    return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      Wrap(spacing: 10, runSpacing: 10, children: [
        for (final b in kBackgrounds)
          Tooltip(
            message: b.name,
            child: InkWell(
              key: ValueKey('bg-${b.id}'),
              customBorder: const CircleBorder(),
              onTap: () => _setLook(bg: b.id),
              child: AnimatedContainer(
                duration: const Duration(milliseconds: 180),
                width: 42,
                height: 42,
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  color: b.gradient ? null : b.colors.first,
                  gradient: b.id == 'auto'
                      ? const SweepGradient(colors: [Neon.cyan, Neon.purple, Neon.pink, Neon.yellow, Neon.cyan])
                      : (b.gradient ? b.paint : null),
                  border: Border.all(color: cur.id == b.id ? p.accent : p.line, width: cur.id == b.id ? 3 : 1),
                ),
                child: cur.id == b.id
                    ? Icon(Icons.check_rounded, size: 20, color: b.dark || b.id == 'auto' ? Colors.white : Colors.black87)
                    : (b.id == 'auto' ? const Icon(Icons.auto_awesome_rounded, size: 18, color: Colors.white) : null),
              ),
            ),
          ),
      ]),
      const SizedBox(height: 8),
      Text(cur.name, style: TextStyle(color: p.muted, fontSize: 12)),
    ]);
  }

  Future<void> _importTxt() async {
    final s = widget.services;
    String? text;
    try {
      text = await s.pickTextFile();
    } catch (e) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(tr('فایل خوانده نشد: {e}', {'e': e}))));
      return;
    }
    if (text == null || !mounted) return;
    final urls = linksFromTextFile(text);
    if (urls.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(tr('لینکی در فایل پیدا نشد'))));
      return;
    }
    await showLinkPicker(context, s, urls);
  }

  /// v1.8.5 backup export: tasks + settings + history as one JSON file.
  /// On Android the system save dialog chooses the location; elsewhere
  /// (and if the dialog is unavailable) the file lands in the save folder.
  Future<void> _exportBackup() async {
    final s = widget.services;
    final m = s.manager;
    final name = backupFileName(DateTime.now());
    final text = encodeBackup(tasks: m.tasks, settings: m.settings, history: m.history);
    var saved = await s.saveTextFile(name, text);
    String? fallbackPath;
    if (!saved && !s.isAndroid) {
      try {
        final f = File('${m.settings.saveDir}/$name');
        await f.parent.create(recursive: true);
        await f.writeAsString(text, flush: true);
        saved = true;
        fallbackPath = f.path;
      } catch (_) {}
    }
    if (!mounted) return;
    if (saved) {
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(
          content: Text(fallbackPath == null
              ? tr('پشتیبان ذخیره شد.')
              : tr('پشتیبان ذخیره شد: {p}', {'p': fallbackPath}))));
    }
    // Cancelled save dialog: stay silent, nothing went wrong.
  }

  /// v1.8.5 backup import: validate first (a bad file changes nothing),
  /// then ask merge vs replace, then apply.
  Future<void> _importBackup() async {
    final s = widget.services;
    String? text;
    try {
      text = await s.pickBackupFile();
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text(tr('فایل خوانده نشد: {e}', {'e': e}))));
      }
      return;
    }
    if (text == null || !mounted) return;
    final BackupData data;
    try {
      data = decodeBackup(text);
    } on FormatException catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(
          content: Text(e.message == 'format-too-new'
              ? tr('این پشتیبان با نسخه جدیدتری از برنامه ساخته شده؛ اول برنامه را به‌روز کن.')
              : tr('این فایل، پشتیبان معتبر نئون دانلود نیست.'))));
      return;
    }
    final mode = await showDialog<String>(
      context: context,
      builder: (c) => AlertDialog(
        key: const ValueKey('backup-import-dialog'),
        title: Text(tr('بازیابی پشتیبان')),
        content: Text(tr(
            'این فایل {n} دانلود دارد. «ادغام» دانلودهای فعلی را نگه می‌دارد و تازه‌ها را اضافه می‌کند؛ «جایگزینی» فهرست فعلی را با پشتیبان عوض می‌کند. تنظیمات از پشتیبان گرفته می‌شود.',
            {'n': data.tasks.length})),
        actions: [
          TextButton(onPressed: () => Navigator.pop(c), child: Text(tr('لغو'))),
          OutlinedButton(
              key: const ValueKey('backup-import-replace'),
              onPressed: () => Navigator.pop(c, 'replace'),
              child: Text(tr('جایگزینی'))),
          FilledButton(
              key: const ValueKey('backup-import-merge'),
              onPressed: () => Navigator.pop(c, 'merge'),
              child: Text(tr('ادغام'))),
        ],
      ),
    );
    if (mode == null || !mounted) return;
    final count = await s.manager.applyBackup(data, replace: mode == 'replace');
    if (!mounted) return;
    // Settings object was swapped: re-read it and the text fields.
    st = s.manager.settings;
    _dir.text = st.saveDir;
    _pHost.text = st.proxy.host;
    _pPort.text = st.proxy.port > 0 ? '${st.proxy.port}' : '';
    _pUser.text = st.proxy.user;
    _pPass.text = st.proxy.pass;
    _speed.text = st.speedLimitKBs > 0 ? '${st.speedLimitKBs}' : '';
    _ua.text = st.userAgent;
    _ptype = st.proxy.type;
    setState(() {});
    ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(tr('بازیابی انجام شد؛ {n} دانلود.', {'n': count}))));
  }

  @override
  Widget build(BuildContext context) {
    final p = context.pal;
    // Windows: no Android storage permission / battery / vibration /
    // lock-screen / per-network options; the save folder has a picker.
    final win = widget.services.isWindows;
    Widget group(List<Widget> children) => GroupCard(children);
    Widget sliderRow(String label, IconData icon, Color c, double v, double min, double max, ValueChanged<double> on) => Row(children: [
          NeonTile(icon, c, size: 36),
          const SizedBox(width: 10),
          SizedBox(width: 96, child: Text(label, style: TextStyle(color: p.text, fontSize: 13.5))),
          Expanded(child: Slider(value: v, min: min, max: max, divisions: (max - min).round(), onChanged: on, onChangeEnd: (_) => _save())),
          SizedBox(width: 26, child: Text(fa(v.round()), style: TextStyle(color: c, fontWeight: FontWeight.w800))),
        ]);
    return ListView(padding: const EdgeInsets.fromLTRB(14, 6, 14, 40), children: [
      SectionTitle(tr('زبان')),
      group([
        const SizedBox(height: 10),
        _languagePicker(),
        const SizedBox(height: 10),
      ]),
      SectionTitle(tr('ظاهر')),
      group([
        const SizedBox(height: 10),
        _stylePicker(),
        const SizedBox(height: 14),
        Align(
          alignment: AlignmentDirectional.centerStart,
          child: Text(tr('رنگ پس‌زمینه'), style: TextStyle(color: p.text, fontWeight: FontWeight.w700, fontSize: 13.5)),
        ),
        const SizedBox(height: 8),
        _backgroundPicker(),
        const SizedBox(height: 12),
      ]),
      SectionTitle(tr('وارد کردن لینک')),
      group([
        ListTile(
          key: const ValueKey('import-txt'),
          contentPadding: EdgeInsets.zero,
          leading: const NeonTile(Icons.upload_file_rounded, Neon.green, size: 36),
          title: Text(tr('وارد کردن لینک از فایل متنی')),
          subtitle: Text(tr('یک فایل txt. انتخاب کن تا همه‌ی لینک‌های http، https، ftp و magnet آن پیدا شوند'),
              style: TextStyle(color: p.muted, fontSize: 12)),
          trailing: Icon(Icons.chevron_right_rounded, color: p.muted),
          onTap: _importTxt,
        ),
      ]),
      SectionTitle(tr('دانلود')),
      group([
        SwitchListTile(
          key: const ValueKey('smart-download'),
          contentPadding: EdgeInsets.zero,
          secondary: const NeonTile(Icons.auto_awesome_rounded, Neon.cyan, size: 36),
          value: st.smartParts,
          onChanged: (v) {
            st.smartParts = v;
            _save();
          },
          title: Text(tr('دانلود هوشمند')),
          subtitle: Text(tr('تعداد بخش‌ها بر اساس حجم فایل انتخاب می‌شود (حداکثر تا عدد زیر)؛ مثلاً فایل ۲۰ مگابایتی با ۲ بخش.'),
              style: TextStyle(color: p.muted, fontSize: 12)),
        ),
        sliderRow(st.smartParts ? tr('حداکثر رشته‌ها') : tr('رشته‌ی پیش‌فرض'), Icons.call_split_rounded, Neon.cyan,
            st.defaultThreads.toDouble(), 1, 32, (v) => setState(() => st.defaultThreads = v.round())),
        sliderRow(tr('دانلود همزمان'), Icons.layers_rounded, Neon.purple, st.maxConcurrent.toDouble(), 1, 10,
            (v) => setState(() => st.maxConcurrent = v.round())),
        sliderRow(tr('تلاش مجدد'), Icons.refresh_rounded, Neon.orange, st.maxRetries.toDouble(), 0, 10, (v) => setState(() => st.maxRetries = v.round())),
        const SizedBox(height: 6),
        TextField(
          controller: _speed,
          keyboardType: TextInputType.number,
          onSubmitted: (_) => _save(),
          decoration: InputDecoration(labelText: tr('محدودیت سرعت (KB/s) — خالی = نامحدود'), prefixIcon: Icon(Icons.speed_rounded)),
        ),
        const SizedBox(height: 10),
        TextField(
          controller: _dir,
          textDirection: TextDirection.ltr,
          onSubmitted: (_) => _save(),
          decoration: InputDecoration(labelText: tr('پوشه‌ی ذخیره'), prefixIcon: Icon(Icons.folder_rounded)),
        ),
        if (win)
          Align(
            alignment: AlignmentDirectional.centerStart,
            child: TextButton.icon(
              key: const ValueKey('pick-folder'),
              onPressed: () async {
                final d = await widget.services.pickFolder(initial: st.saveDir);
                if (d == null || !mounted) return;
                _dir.text = d;
                await _save();
              },
              icon: const Icon(Icons.folder_open_rounded),
              label: Text(tr('انتخاب پوشه…')),
            ),
          ),
        if (!win)
        Align(
          alignment: AlignmentDirectional.centerStart,
          child: TextButton.icon(
            onPressed: () async {
              final ok = await widget.services.requestAllFilesAccess();
              if (context.mounted) {
                ScaffoldMessenger.of(context)
                    .showSnackBar(SnackBar(content: Text(ok ? tr('دسترسی داده شد؛ هر پوشه‌ای را می‌توانی انتخاب کنی.') : tr('دسترسی داده نشد.'))));
              }
            },
            icon: const Icon(Icons.sd_storage_rounded),
            label: Text(tr('دسترسی به همه فایل‌ها (برای پوشه‌های دلخواه)')),
          ),
        ),
        SwitchListTile(
          contentPadding: EdgeInsets.zero,
          value: st.clipboardMonitor,
          onChanged: (v) {
            st.clipboardMonitor = v;
            _save();
          },
          title: Text(tr('تشخیص خودکار لینک در کلیپ‌بورد')),
        ),
        SwitchListTile(
          contentPadding: EdgeInsets.zero,
          value: st.autoChecksum,
          onChanged: (v) {
            st.autoChecksum = v;
            _save();
          },
          title: Text(tr('محاسبه‌ی خودکار SHA-256 پس از دانلود')),
        ),
      ]),
      SectionTitle(tr('اعلان‌ها')),
      group([
        SwitchListTile(
          key: const ValueKey('notif-sound'),
          contentPadding: EdgeInsets.zero,
          secondary: const NeonTile(Icons.music_note_rounded, Neon.cyan, size: 36),
          value: st.notifSound,
          onChanged: (v) {
            st.notifSound = v;
            _saveNotif();
          },
          title: Text(tr('صدای پایان دانلود')),
          subtitle: Text(tr('پخش صدا هنگام تمام شدن دانلود'), style: TextStyle(color: p.muted, fontSize: 12)),
        ),
        if (!win)
        ListTile(
          key: const ValueKey('notif-sound-pick'),
          contentPadding: EdgeInsets.zero,
          leading: const NeonTile(Icons.library_music_rounded, Neon.purple, size: 36),
          title: Text(tr('انتخاب صدای اعلان')),
          subtitle: Text(
              st.notifSoundUri.isEmpty ? tr('صدای پیش‌فرض') : (st.notifSoundName.isEmpty ? tr('صدای شخصی') : st.notifSoundName),
              style: TextStyle(color: p.muted, fontSize: 12)),
          trailing: st.notifSoundUri.isEmpty
              ? Icon(Icons.chevron_right_rounded, color: p.muted)
              : IconButton(
                  icon: const Icon(Icons.restore_rounded),
                  tooltip: tr('صدای پیش‌فرض'),
                  onPressed: () {
                    st.notifSoundUri = '';
                    st.notifSoundName = '';
                    _saveNotif();
                  },
                ),
          enabled: st.notifSound,
          onTap: st.notifSound ? _pickSound : null,
        ),
        if (!win)
        SwitchListTile(
          key: const ValueKey('notif-vibrate'),
          contentPadding: EdgeInsets.zero,
          secondary: const NeonTile(Icons.vibration_rounded, Neon.orange, size: 36),
          value: st.notifVibrate,
          onChanged: (v) {
            st.notifVibrate = v;
            _saveNotif();
          },
          title: Text(tr('لرزش پایان دانلود')),
        ),
        if (!win)
        SwitchListTile(
          key: const ValueKey('notif-lockscreen'),
          contentPadding: EdgeInsets.zero,
          secondary: const NeonTile(Icons.lock_rounded, Neon.green, size: 36),
          value: st.notifLockScreen,
          onChanged: (v) {
            st.notifLockScreen = v;
            _saveNotif();
          },
          title: Text(tr('نمایش وضعیت دانلود در صفحه قفل')),
          subtitle: Text(tr('خاموش باشد، جزئیات دانلود (نام فایل و درصد) در صفحه‌ی قفل پنهان می‌ماند'),
              style: TextStyle(color: p.muted, fontSize: 12)),
        ),
      ]),
      SectionTitle(tr('زمان‌بند (بازه‌ی مجاز دانلود)')),
      group([
        SwitchListTile(
          contentPadding: EdgeInsets.zero,
          secondary: const NeonTile(Icons.nightlight_round, Neon.purple, size: 36),
          value: st.window.enabled,
          onChanged: (v) {
            st.window = TimeWindow(enabled: v, startMinute: st.window.startMinute, endMinute: st.window.endMinute);
            _save();
          },
          title: Text(tr('فقط در بازه‌ی زمانی دانلود کن')),
          subtitle: Text(tr('خارج از بازه دانلودها مکث می‌کنند و خودکار ادامه می‌یابند'), style: TextStyle(color: p.muted, fontSize: 12)),
        ),
        Row(children: [
          Expanded(child: OutlinedButton(onPressed: () => _pickTime(true), child: Text(tr('از {t}', {'t': fa(hhmm(st.window.startMinute))})))),
          const SizedBox(width: 10),
          Expanded(child: OutlinedButton(onPressed: () => _pickTime(false), child: Text(tr('تا {t}', {'t': fa(hhmm(st.window.endMinute))})))),
        ]),
        const SizedBox(height: 8),
      ]),
      if (!win) SectionTitle(tr('شبکه')),
      if (!win)
      group([
        const SizedBox(height: 8),
        SegmentedButton<NetworkMode>(
          showSelectedIcon: false,
          segments: [
            ButtonSegment(value: NetworkMode.any, label: Text(tr('هر شبکه‌ای'))),
            ButtonSegment(value: NetworkMode.wifiOnly, label: Text(tr('فقط وای‌فای'))),
            ButtonSegment(value: NetworkMode.mobileOnly, label: Text(tr('فقط دیتای موبایل'))),
          ],
          selected: {st.networkMode},
          onSelectionChanged: (v) {
            st.networkMode = v.first;
            _save();
          },
        ),
        const SizedBox(height: 8),
        Text(tr('دانلودها فقط با شبکه‌ی انتخاب‌شده انجام می‌شوند؛ در غیر این صورت مکث می‌کنند و با برگشتن شبکه خودکار ادامه می‌یابند.'),
            style: TextStyle(color: p.muted, fontSize: 12)),
        const SizedBox(height: 8),
      ]),
      SectionTitle(tr('پروکسی پیش‌فرض')),
      group([
        const SizedBox(height: 8),
        SegmentedButton<ProxyType>(
          showSelectedIcon: false,
          segments: [
            ButtonSegment(value: ProxyType.none, label: Text(tr('بدون پروکسی'))),
            ButtonSegment(value: ProxyType.http, label: Text('HTTP')),
            ButtonSegment(value: ProxyType.socks5, label: Text('SOCKS5')),
          ],
          selected: {_ptype},
          onSelectionChanged: (v) {
            setState(() => _ptype = v.first);
            _save();
          },
        ),
        if (_ptype != ProxyType.none) ...[
          const SizedBox(height: 10),
          Row(children: [
            Expanded(flex: 3, child: TextField(controller: _pHost, textDirection: TextDirection.ltr, onSubmitted: (_) => _save(), decoration: const InputDecoration(labelText: 'Host'))),
            const SizedBox(width: 8),
            Expanded(
                flex: 2,
                child: TextField(
                    controller: _pPort,
                    keyboardType: TextInputType.number,
                    textDirection: TextDirection.ltr,
                    onSubmitted: (_) => _save(),
                    decoration: const InputDecoration(labelText: 'Port'))),
          ]),
          const SizedBox(height: 8),
          Row(children: [
            Expanded(child: TextField(controller: _pUser, textDirection: TextDirection.ltr, onSubmitted: (_) => _save(), decoration: const InputDecoration(labelText: 'User'))),
            const SizedBox(width: 8),
            Expanded(
                child: TextField(
                    controller: _pPass, obscureText: true, textDirection: TextDirection.ltr, onSubmitted: (_) => _save(), decoration: const InputDecoration(labelText: 'Password'))),
          ]),
          Align(alignment: AlignmentDirectional.centerEnd, child: TextButton(onPressed: _save, child: Text(tr('ذخیره پروکسی')))),
        ],
        const SizedBox(height: 6),
      ]),
      SectionTitle(tr('آپدیت و پشتیبان')),
      group([
        ListTile(
          key: const ValueKey('check-update'),
          contentPadding: EdgeInsets.zero,
          leading: const NeonTile(Icons.system_update_rounded, Neon.green, size: 36),
          title: Text(tr('بررسی آپدیت')),
          subtitle: Text(tr('نسخه جدید در کانال تیم نئون منتشر می‌شود'), style: TextStyle(color: p.muted, fontSize: 12)),
          trailing: Icon(Icons.chevron_right_rounded, color: p.muted),
          onTap: () => checkForUpdates(context, widget.services, manual: true),
        ),
        ListTile(
          key: const ValueKey('backup-export'),
          contentPadding: EdgeInsets.zero,
          leading: const NeonTile(Icons.backup_rounded, Neon.cyan, size: 36),
          title: Text(tr('گرفتن پشتیبان')),
          subtitle: Text(tr('دانلودها، تنظیمات و تاریخچه در یک فایل JSON ذخیره می‌شوند'),
              style: TextStyle(color: p.muted, fontSize: 12)),
          trailing: Icon(Icons.chevron_right_rounded, color: p.muted),
          onTap: _exportBackup,
        ),
        ListTile(
          key: const ValueKey('backup-import'),
          contentPadding: EdgeInsets.zero,
          leading: const NeonTile(Icons.restore_rounded, Neon.purple, size: 36),
          title: Text(tr('بازیابی از پشتیبان')),
          subtitle: Text(tr('فایل پشتیبان را انتخاب کن؛ ادغام یا جایگزینی با انتخاب توست'),
              style: TextStyle(color: p.muted, fontSize: 12)),
          trailing: Icon(Icons.chevron_right_rounded, color: p.muted),
          onTap: _importBackup,
        ),
      ]),
      SectionTitle(tr('پیشرفته')),
      group([
        const SizedBox(height: 10),
        UaField(
          controller: _ua,
          label: tr('User-Agent پیش‌فرض'),
          onChanged: (_) => _uaDebounce(),
        ),
        const SizedBox(height: 6),
        if (!win)
        ListTile(
          contentPadding: EdgeInsets.zero,
          leading: const NeonTile(Icons.battery_saver_rounded, Neon.green, size: 36),
          title: Text(tr('غیرفعال کردن بهینه‌سازی باتری')),
          subtitle: Text(tr('برای جلوگیری از قطع دانلود در پس‌زمینه (مخصوصاً شیائومی)'), style: TextStyle(color: p.muted, fontSize: 12)),
          onTap: widget.services.requestIgnoreBattery,
        ),
        if (!win)
        ListTile(
          contentPadding: EdgeInsets.zero,
          leading: const NeonTile(Icons.rocket_launch_rounded, Neon.orange, size: 36),
          title: Text(tr('شروع خودکار (Autostart) در MIUI')),
          onTap: widget.services.openAutostart,
        ),
      ]),
    ]);
  }
}
