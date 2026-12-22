// Windows desktop layout (wide windows, see useDesktopLayout): a permanent
// sidebar on the start side (right in RTL, left in LTR) with the drawer's
// sections, the app logo/name on top and the live "active downloads / speed"
// card at the bottom; the selected section fills the main area. The
// Downloads section draws its own desktop toolbar, table and wide glass dock
// (downloads_page.dart). Narrow windows and Android never build this.
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../core/fmt.dart';
import '../core/models.dart';
import '../core/scheduler.dart';
import '../core/version.dart';
import '../l10n/l10n.dart';
import '../services.dart';
import 'home.dart';
import 'theme.dart';

class DesktopShell extends StatelessWidget {
  const DesktopShell({
    super.key,
    required this.services,
    required this.section,
    required this.onSection,
    required this.onPaste,
    required this.child,
  });

  final Services services;
  final Section section;
  final void Function(Section) onSection;

  /// Ctrl+V outside a text field.
  final VoidCallback onPaste;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final p = context.pal;
    final info = sectionInfo[section]!;
    final Widget main;
    if (section == Section.downloads || section == Section.browser) {
      main = child;
    } else {
      main = Column(children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(24, 18, 24, 6),
          child: Row(children: [
            NeonTile(info.icon, info.color, size: 34),
            const SizedBox(width: 12),
            Flexible(
              child: Text(info.title,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(fontSize: 19, fontWeight: FontWeight.w800, color: p.text)),
            ),
          ]),
        ),
        // Form-like pages read better at a fixed width than stretched.
        Expanded(
          child: Center(
            child: ConstrainedBox(constraints: const BoxConstraints(maxWidth: 920), child: child),
          ),
        ),
      ]);
    }
    return Shortcuts(
      shortcuts: const {SingleActivator(LogicalKeyboardKey.keyV, control: true): _PasteIntent()},
      child: Actions(
        actions: {_PasteIntent: _PasteAction(onPaste)},
        child: Scaffold(
          key: const Key('desktop-shell'),
          body: GlowBackground(
            child: Row(children: [
              _Sidebar(services: services, section: section, onSection: onSection),
              Expanded(child: main),
            ]),
          ),
        ),
      ),
    );
  }
}

class _PasteIntent extends Intent {
  const _PasteIntent();
}

/// Enabled only when no text field has the focus, so Ctrl+V still pastes
/// inside fields (a disabled action lets the key through).
class _PasteAction extends Action<_PasteIntent> {
  _PasteAction(this.onPaste);
  final VoidCallback onPaste;

  @override
  bool isEnabled(_PasteIntent intent) {
    final ctx = FocusManager.instance.primaryFocus?.context;
    if (ctx == null) return true;
    if (ctx.widget is EditableText) return false;
    return ctx.findAncestorWidgetOfExactType<EditableText>() == null;
  }

  @override
  Object? invoke(_PasteIntent intent) {
    onPaste();
    return null;
  }
}

class _Sidebar extends StatelessWidget {
  const _Sidebar({required this.services, required this.section, required this.onSection});
  final Services services;
  final Section section;
  final void Function(Section) onSection;

  @override
  Widget build(BuildContext context) {
    final p = context.pal;
    Widget item(Section sec) {
      final i = sectionInfo[sec]!;
      final sel = sec == section;
      final c = sel ? p.accent : p.text.withValues(alpha: .82);
      return Padding(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 2),
        child: Material(
          color: sel ? p.accent.withValues(alpha: p.dark ? .14 : .12) : Colors.transparent,
          borderRadius: BorderRadius.circular(14),
          child: InkWell(
            key: Key('side-${sec.name}'),
            borderRadius: BorderRadius.circular(14),
            onTap: () => onSection(sec),
            child: Container(
              height: 44,
              padding: const EdgeInsetsDirectional.only(start: 4, end: 8),
              child: Row(children: [
                // Selection indicator on the outer (start) edge.
                Container(
                  width: 3,
                  height: 22,
                  decoration: BoxDecoration(color: sel ? p.accent : Colors.transparent, borderRadius: BorderRadius.circular(2)),
                ),
                const SizedBox(width: 9),
                Icon(i.icon, size: 22, color: sel ? p.accent : c),
                const SizedBox(width: 12),
                Expanded(
                  child: Text(i.title,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(fontSize: 14.5, fontWeight: sel ? FontWeight.w800 : FontWeight.w600, color: c)),
                ),
              ]),
            ),
          ),
        ),
      );
    }

    return Container(
      width: 248,
      decoration: BoxDecoration(
        color: p.dark ? Colors.black.withValues(alpha: .18) : Colors.white.withValues(alpha: .35),
        border: BorderDirectional(end: BorderSide(color: p.line)),
      ),
      child: Column(children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(18, 22, 18, 16),
          child: Row(children: [
            Container(
              width: 44,
              height: 44,
              decoration: BoxDecoration(
                borderRadius: BorderRadius.circular(14),
                color: p.card,
                border: Border.all(color: p.line),
                boxShadow: [BoxShadow(color: p.accent.withValues(alpha: .25), blurRadius: 14)],
              ),
              padding: const EdgeInsets.all(4),
              child: Image.asset(
                'assets/icons/app-icon-glass-arrow.png',
                fit: BoxFit.contain,
                filterQuality: FilterQuality.medium,
                excludeFromSemantics: true,
                errorBuilder: (_, _, _) => Icon(Icons.download_rounded, color: p.accent, size: 26),
              ),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text(tr('نئون دانلود'),
                    maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 18, fontWeight: FontWeight.w800, color: p.text)),
                Text('NeonDL · v$kAppVersion', style: TextStyle(fontSize: 11.5, color: p.muted)),
              ]),
            ),
          ]),
        ),
        Expanded(
          child: ListView(padding: const EdgeInsets.only(bottom: 8), children: [
            item(Section.downloads),
            item(Section.browser),
            item(Section.torrent),
            item(Section.remote),
            item(Section.analytics),
            item(Section.settings),
            item(Section.help),
            Padding(
                padding: const EdgeInsets.fromLTRB(26, 12, 26, 4),
                child: Text(tr('ابزارها'), style: TextStyle(color: p.muted, fontSize: 12))),
            item(Section.extractor),
            item(Section.archive),
            Padding(padding: const EdgeInsets.fromLTRB(26, 8, 26, 6), child: Divider(height: 1, color: p.line)),
            item(Section.about),
          ]),
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(12, 4, 12, 14),
          child: ManagerBuilder(manager: services.manager, builder: (context) => _StatusCard(services: services)),
        ),
      ]),
    );
  }
}

/// Active downloads + total speed (the Android header card, in the sidebar).
class _StatusCard extends StatelessWidget {
  const _StatusCard({required this.services});
  final Services services;

  @override
  Widget build(BuildContext context) {
    final p = context.pal;
    final m = services.manager;
    final active = m.tasks.where((t) => t.isActive).length;
    final w = m.settings.window;
    final inW = inWindow(w, DateTime.now());
    final sub = w.enabled
        ? (inW
            ? tr('بازه‌ی زمانی فعال: {a} تا {b}', {'a': fa(hhmm(w.startMinute)), 'b': fa(hhmm(w.endMinute))})
            : tr('خارج از بازه‌ی زمانی — شروع {a}', {'a': fa(hhmm(w.startMinute))}))
        : tr('{q} در صف · حداکثر {c} همزمان',
            {'q': fa(m.tasks.where((t) => t.status == TaskStatus.queued).length), 'c': fa(m.settings.maxConcurrent)});
    return Glass(
      key: const Key('side-status'),
      radius: BorderRadius.circular(18),
      tint: p.accent.withValues(alpha: p.dark ? .10 : .08),
      padding: const EdgeInsets.fromLTRB(14, 12, 14, 12),
      child: SizedBox(
        width: double.infinity,
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text(active > 0 ? tr('{n} دانلود فعال', {'n': fa(active)}) : tr('آماده'),
              style: TextStyle(fontWeight: FontWeight.w800, fontSize: 15, color: p.text)),
          const SizedBox(height: 4),
          Text(sub, maxLines: 2, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 11.5, color: p.muted)),
          const SizedBox(height: 8),
          Align(
            alignment: AlignmentDirectional.centerEnd,
            child: Text(sp(m.totalSpeed), style: TextStyle(fontWeight: FontWeight.w800, color: p.accent, fontSize: 20)),
          ),
        ]),
      ),
    );
  }
}
