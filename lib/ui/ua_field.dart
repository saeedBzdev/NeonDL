import 'package:material_ui/material_ui.dart';

import '../core/models.dart';
import '../l10n/l10n.dart';
import 'theme.dart';

/// User-Agent input with a preset picker (Chrome / Safari / Firefox / Edge /
/// Opera / Samsung Internet / NeonDL default) and free text for a custom UA.
/// Used in Settings (default UA) and in the add sheet's Advanced Options.
class UaField extends StatefulWidget {
  final TextEditingController controller;
  final String label;
  final ValueChanged<String>? onChanged;
  const UaField({super.key, required this.controller, required this.label, this.onChanged});
  @override
  State<UaField> createState() => _UaFieldState();
}

class _UaFieldState extends State<UaField> {
  TextEditingController get c => widget.controller;

  void _set(String v) {
    setState(() => c.text = v);
    widget.onChanged?.call(v);
  }

  @override
  Widget build(BuildContext context) {
    final p = context.pal;
    final preset = uaPresetName(c.text);
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      PopupMenuButton<String>(
        key: const ValueKey('ua-presets'),
        tooltip: tr('پیش‌تنظیم‌های User-Agent'),
        position: PopupMenuPosition.under,
        constraints: const BoxConstraints(minWidth: 260, maxHeight: 460),
        onSelected: (v) {
          if (v == '__custom__') {
            if (preset != null) _set('');
          } else {
            _set(v);
          }
        },
        itemBuilder: (_) => [
          for (final e in kUaPresets.entries)
            CheckedPopupMenuItem(
              value: e.value,
              checked: e.value == c.text.trim(),
              child: Text(e.key == 'NeonDL (default)' ? tr('NeonDL (پیش‌فرض)') : e.key,
                  textDirection: TextDirection.ltr, style: const TextStyle(fontSize: 13.5)),
            ),
          const PopupMenuDivider(),
          CheckedPopupMenuItem(value: '__custom__', checked: preset == null, child: Text(tr('سفارشی…'))),
        ],
        child: InputDecorator(
          decoration: InputDecoration(labelText: widget.label, prefixIcon: const Icon(Icons.badge_rounded), suffixIcon: const Icon(Icons.arrow_drop_down_rounded)),
          child: Text(
            preset == null ? tr('سفارشی') : (preset == 'NeonDL (default)' ? tr('NeonDL (پیش‌فرض)') : preset),
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(color: p.text, fontWeight: FontWeight.w600),
          ),
        ),
      ),
      const SizedBox(height: 8),
      TextField(
        controller: c,
        textDirection: TextDirection.ltr,
        minLines: 1,
        maxLines: 3,
        style: const TextStyle(fontSize: 12.5),
        onChanged: (v) {
          setState(() {});
          widget.onChanged?.call(v);
        },
        decoration: InputDecoration(hintText: tr('رشته‌ی User-Agent سفارشی'), isDense: true),
      ),
    ]);
  }
}
