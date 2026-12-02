import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:qr_flutter/qr_flutter.dart';

import '../services.dart';
import 'theme.dart';
import '../l10n/l10n.dart';

class RemotePage extends StatefulWidget {
  final Services services;
  const RemotePage({super.key, required this.services});
  @override
  State<RemotePage> createState() => _RemotePageState();
}

class _RemotePageState extends State<RemotePage> {
  bool _busy = false;
  String? _err;

  Services get s => widget.services;

  Future<void> _toggle(bool on) async {
    setState(() {
      _busy = true;
      _err = null;
    });
    try {
      if (on) {
        await s.startRemote();
      } else {
        await s.stopRemote();
      }
    } catch (e) {
      _err = '$e';
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final p = context.pal;
    final addr = s.remoteAddress;
    final on = s.remote.running;
    return ListView(padding: const EdgeInsets.fromLTRB(14, 8, 14, 40), children: [
      Card(
        child: SwitchListTile(
          contentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 6),
          secondary: const NeonTile(Icons.wifi_rounded, Neon.green, size: 44),
          title: Text(tr('سرور دانلود ریموت'), style: TextStyle(fontWeight: FontWeight.w800)),
          subtitle: Text(on ? tr('روشن — منتظر لینک از کامپیوتر') : tr('خاموش'), style: TextStyle(color: on ? Neon.green : p.muted)),
          value: on,
          onChanged: _busy ? null : _toggle,
        ),
      ),
      if (_err != null) Padding(padding: const EdgeInsets.all(8), child: Text(_err!, style: const TextStyle(color: Neon.red))),
      if (on && addr != null) ...[
        const SizedBox(height: 18),
        Center(
          child: Container(
            padding: const EdgeInsets.all(12),
            decoration: BoxDecoration(color: Colors.white, borderRadius: BorderRadius.circular(18)),
            child: QrImageView(data: addr, size: 190, backgroundColor: Colors.white),
          ),
        ),
        const SizedBox(height: 14),
        Center(
          child: SelectableText(addr,
              textDirection: TextDirection.ltr, style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w800, color: Neon.cyan)),
        ),
        const SizedBox(height: 8),
        Center(
          child: OutlinedButton.icon(
            onPressed: () {
              Clipboard.setData(ClipboardData(text: addr));
              ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(tr('آدرس کپی شد'))));
            },
            icon: const Icon(Icons.copy_rounded),
            label: Text(tr('کپی آدرس')),
          ),
        ),
        if (addr.contains('127.0.0.1'))
          Padding(
            padding: EdgeInsets.all(10),
            child: Text(tr('آدرس وای‌فای پیدا نشد؛ مطمئن شو گوشی به وای‌فای (یا هات‌اسپات) وصل است.'), style: TextStyle(color: Neon.orange)),
          ),
      ],
      SectionTitle(tr('چطور کار می‌کند؟')),
      for (final (i, t) in [
        tr('گوشی و کامپیوتر را به یک شبکه‌ی وای‌فای وصل کن.'),
        tr('سرور را روشن کن و آدرس نمایش‌داده‌شده را (همراه با کد k) در مرورگر کامپیوتر باز کن.'),
        tr('لینک‌ها را در صفحه بچسبان و «شروع» یا «افزودن به صف» را بزن؛ دانلود مستقیم روی گوشی انجام می‌شود.'),
        tr('برای امنیت، هر بار روشن کردن سرور یک کد دسترسی تازه می‌سازد.'),
      ].indexed)
        Padding(
          padding: const EdgeInsets.only(bottom: 10),
          child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
            CircleAvatar(radius: 12, backgroundColor: Neon.green.withValues(alpha: .15), child: Text('${i + 1}', style: const TextStyle(fontSize: 12, color: Neon.green))),
            const SizedBox(width: 10),
            Expanded(child: Text(t, style: TextStyle(color: p.text, height: 1.6))),
          ]),
        ),
    ]);
  }
}
