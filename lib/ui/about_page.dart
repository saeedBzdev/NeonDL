// About (درباره): the app (name, version, what it does), the developer and
// the project's links (Telegram channel, GitHub repository). Tapping a link
// row opens it in the app that handles it (Telegram / browser); long-press or
// the copy button copies it.
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../core/fmt.dart';
import '../core/version.dart';
import '../l10n/l10n.dart';
import '../services.dart';
import 'brand_icons.dart';
import 'update_check_ui.dart';
import 'theme.dart';

const kTelegramUrl = 'https://t.me/neonappsupdate';
const kTelegramHandle = '@neonappsupdate';
const kGithubUrl = 'https://github.com/saeedBzdev/NeonDL';
const kDeveloperName = 'Saeed Bz';
const kDeveloperGithub = 'saeedBzdev';

typedef UrlOpener = Future<bool> Function(String url);
typedef VersionLoader = Future<(String, int)?> Function();

class AboutPage extends StatefulWidget {
  /// Opens a link; defaults to [Services.openUrl] (Android intent).
  final UrlOpener? opener;

  /// Reads the installed version; defaults to [Services.appVersion].
  final VersionLoader? versionLoader;
  const AboutPage({super.key, this.opener, this.versionLoader});

  @override
  State<AboutPage> createState() => _AboutPageState();
}

class _AboutPageState extends State<AboutPage> {
  String _version = kAppVersion;
  int _build = kAppBuild;

  @override
  void initState() {
    super.initState();
    _loadVersion();
  }

  Future<void> _loadVersion() async {
    final v = await (widget.versionLoader ?? Services.I.appVersion)();
    if (v != null && mounted) {
      setState(() {
        _version = v.$1;
        _build = v.$2;
      });
    }
  }

  void _snack(String text) {
    final m = ScaffoldMessenger.of(context);
    m.hideCurrentSnackBar();
    m.showSnackBar(SnackBar(content: Text(text)));
  }

  Future<void> _copy(String url) async {
    await Clipboard.setData(ClipboardData(text: url));
    if (mounted) _snack(tr('لینک کپی شد'));
  }

  Future<void> _open(String url) async {
    final ok = await (widget.opener ?? Services.I.openUrl)(url);
    if (!ok && mounted) {
      // Nothing could open it (no browser?): hand the link over instead.
      await Clipboard.setData(ClipboardData(text: url));
      if (mounted) _snack(tr('باز کردن لینک ممکن نشد؛ لینک کپی شد'));
    }
  }

  @override
  Widget build(BuildContext context) {
    final p = context.pal;
    Widget section(String t) => Padding(
          padding: const EdgeInsetsDirectional.fromSTEB(6, 22, 6, 10),
          child: Text(t, style: TextStyle(color: p.muted, fontSize: 13, fontWeight: FontWeight.w600)),
        );

    final features = <(IconData, Color, String)>[
      (Icons.speed_rounded, Neon.cyan, tr('دانلود چندبخشی HTTP/HTTPS و FTP با قابلیت ادامه')),
      (Icons.live_tv_rounded, Neon.green, tr('دانلود ویدیوی استریم HLS')),
      (Icons.share_rounded, Neon.orange, tr('تورنت و لینک مگنت')),
      (Icons.language_rounded, Neon.purple, tr('مرورگر داخلی چندتب با تشخیص فایل')),
      (Icons.wifi_rounded, Neon.green, tr('سرور ریموت برای ارسال لینک از کامپیوتر')),
      (Icons.schedule_rounded, Neon.yellow, tr('زمان‌بندی، صف و محدودیت سرعت')),
      (Icons.travel_explore_rounded, Neon.pink, tr('استخراج لینک و آرشیو وب')),
    ];

    return ListView(key: const Key('about-page'), padding: const EdgeInsets.fromLTRB(16, 8, 16, 40), children: [
      // App card
      Glass(
        padding: const EdgeInsets.all(18),
        child: Column(children: [
          Container(
            width: 76,
            height: 76,
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(22),
              color: p.card,
              border: Border.all(color: p.line),
              boxShadow: [BoxShadow(color: p.accent.withValues(alpha: .25), blurRadius: 20)],
            ),
            padding: const EdgeInsets.all(8),
            child: Image.asset('assets/icons/app-icon-glass-arrow.png',
                fit: BoxFit.contain,
                excludeFromSemantics: true,
                errorBuilder: (_, _, _) => Icon(Icons.download_rounded, color: p.accent, size: 40)),
          ),
          const SizedBox(height: 12),
          Text(tr('نئون دانلود'), textAlign: TextAlign.center, style: TextStyle(fontSize: 24, fontWeight: FontWeight.w800, color: p.text)),
          // Latin name under the localized one (skipped where they are the same).
          if (tr('نئون دانلود') != 'NeonDL') ...[
            const SizedBox(height: 2),
            Text('NeonDL', textAlign: TextAlign.center, style: TextStyle(fontSize: 14, color: p.muted, fontWeight: FontWeight.w600)),
          ],
          const SizedBox(height: 10),
          Container(
            key: const Key('about-version'),
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 5),
            decoration: BoxDecoration(color: p.accent.withValues(alpha: .12), borderRadius: BorderRadius.circular(30)),
            child: Text(tr('نسخه {v} (بیلد {b})', {'v': ltr(fa(_version)), 'b': fa(_build)}),
                style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w700, color: p.dark ? p.accent : Color.lerp(p.accent, Colors.black, .3))),
          ),
          const SizedBox(height: 14),
          Text(
            tr('نئون دانلود یک مدیر دانلود کامل و سریع برای اندروید است: فایل‌ها را چندبخشی و با قابلیت ادامه دانلود می‌کند، ویدیوهای استریم و تورنت را می‌گیرد و با مرورگر داخلی، زمان‌بندی و ارسال لینک از کامپیوتر کار را ساده می‌کند.'),
            textAlign: TextAlign.center,
            style: TextStyle(fontSize: 14, height: 1.75, color: p.muted),
          ),
        ]),
      ),
      section(tr('سازنده')),
      Glass(
        padding: const EdgeInsets.all(14),
        child: Row(key: const Key('about-developer'), children: [
          Container(
            width: 46,
            height: 46,
            alignment: Alignment.center,
            decoration: BoxDecoration(shape: BoxShape.circle, color: Neon.purple.withValues(alpha: .16), border: Border.all(color: Neon.purple.withValues(alpha: .25))),
            child: Text('SB',
                textDirection: TextDirection.ltr,
                style: TextStyle(fontWeight: FontWeight.w800, fontSize: 16, color: p.dark ? Neon.purple : Color.lerp(Neon.purple, Colors.black, .3))),
          ),
          const SizedBox(width: 14),
          Expanded(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(kDeveloperName, textDirection: TextDirection.ltr, style: TextStyle(fontSize: 16.5, fontWeight: FontWeight.w800, color: p.text)),
              const SizedBox(height: 2),
              Text(tr('طراحی و توسعه'), style: TextStyle(fontSize: 12.5, color: p.muted)),
            ]),
          ),
          Text('@$kDeveloperGithub', textDirection: TextDirection.ltr, style: TextStyle(fontSize: 12.5, color: p.muted)),
        ]),
      ),
      section(tr('ارتباط با ما')),
      _LinkRow(
        key: const Key('about-telegram'),
        mark: const BrandMark(Brand.telegram, size: 30),
        tint: kTelegramBlue,
        title: tr('کانال تلگرام'),
        subtitle: kTelegramHandle,
        hint: tr('خبرها و نسخه‌های جدید'),
        onTap: () => _open(kTelegramUrl),
        onCopy: () => _copy(kTelegramUrl),
      ),
      const SizedBox(height: 10),
      _LinkRow(
        key: const Key('about-github'),
        mark: BrandMark(Brand.github, size: 26, color: p.text),
        tint: p.text,
        title: tr('مخزن گیت‌هاب'),
        subtitle: 'github.com/saeedBzdev/NeonDL',
        hint: tr('کد منبع و گزارش مشکل'),
        onTap: () => _open(kGithubUrl),
        onCopy: () => _copy(kGithubUrl),
      ),
      const SizedBox(height: 10),
      Glass(
        // ListTile ink must paint on a Material inside the Glass box
        // (same as GroupCard), otherwise the tile asserts in debug.
        child: Material(
          type: MaterialType.transparency,
          child: ListTile(
            key: const Key('about-check-update'),
            leading: const NeonTile(Icons.system_update_rounded, Neon.green, size: 36),
            title: Text(tr('بررسی آپدیت')),
            subtitle: Text(tr('نسخه جدید در کانال تیم نئون منتشر می‌شود'), style: TextStyle(color: p.muted, fontSize: 12)),
            trailing: Icon(Icons.chevron_right_rounded, color: p.muted),
            onTap: () => checkForUpdates(context, Services.I, manual: true),
          ),
        ),
      ),
      section(tr('امکانات اصلی')),
      Glass(
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 6),
        child: Column(children: [
          for (final f in features)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 6),
              child: Row(children: [
                NeonTile(f.$1, f.$2, size: 34),
                const SizedBox(width: 12),
                Expanded(child: Text(f.$3, style: TextStyle(fontSize: 14, color: p.text, height: 1.5))),
              ]),
            ),
        ]),
      ),
    ]);
  }
}

class _LinkRow extends StatelessWidget {
  final Widget mark;
  final Color tint;
  final String title, subtitle, hint;
  final VoidCallback onTap, onCopy;
  const _LinkRow(
      {super.key, required this.mark, required this.tint, required this.title, required this.subtitle, required this.hint, required this.onTap, required this.onCopy});

  @override
  Widget build(BuildContext context) {
    final p = context.pal;
    return Glass(
      child: Material(
        color: Colors.transparent,
        child: InkWell(
          borderRadius: BorderRadius.circular(p.radius),
          onTap: onTap,
          onLongPress: onCopy,
          child: Padding(
            padding: const EdgeInsetsDirectional.fromSTEB(12, 12, 4, 12),
            child: Row(children: [
              // Pastel tile like the other tiles in the app, brand mark inside.
              Container(
                width: 46,
                height: 46,
                alignment: Alignment.center,
                decoration: BoxDecoration(
                  color: tint.withValues(alpha: .12),
                  borderRadius: BorderRadius.circular(46 * (p.expressive ? .42 : .3)),
                  border: Border.all(color: tint.withValues(alpha: .18)),
                ),
                child: mark,
              ),
              const SizedBox(width: 14),
              Expanded(
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Text(title, maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 15.5, fontWeight: FontWeight.w700, color: p.text)),
                  const SizedBox(height: 2),
                  Text(subtitle,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      textDirection: TextDirection.ltr,
                      style: TextStyle(fontSize: 13, color: p.dark ? p.accent : Color.lerp(p.accent, Colors.black, .3), fontWeight: FontWeight.w600)),
                  Text(hint, maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 12, color: p.muted)),
                ]),
              ),
              IconButton(
                tooltip: tr('کپی لینک'),
                onPressed: onCopy,
                icon: Icon(Icons.copy_rounded, size: 20, color: p.muted),
              ),
              Icon(Icons.open_in_new_rounded, size: 18, color: p.muted.withValues(alpha: .7)),
              const SizedBox(width: 8),
            ]),
          ),
        ),
      ),
    );
  }
}
