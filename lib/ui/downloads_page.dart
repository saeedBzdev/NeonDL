import 'dart:ui' show ImageFilter;

import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'file_open.dart';

import '../core/fmt.dart';
import '../core/links.dart';
import '../core/models.dart';
import '../core/scheduler.dart';
import '../core/segments.dart';
import '../services.dart';
import 'add_sheet.dart';
import 'refresh_sheet.dart';
import 'home.dart';
import 'task_sheet.dart';
import 'theme.dart';
import '../l10n/l10n.dart';
import '../win/desktop.dart';

enum _Filter { all, active, done, failed }

/// Category filter (ADM-style, by file type). Order matches the reference:
/// All, Others, Archives, Programs, Video, Music, Images, Documents, Torrents.
enum _Cat { all, others, archives, programs, video, music, images, documents, torrents }

/// Time filter. Week/Month/Year are rolling windows (last 7 / 30 / 365 days).
enum _Time { all, today, yesterday, week, month, year }

/// Bottom list padding so the floating dock never covers the last item.
const double kDockClearance = 120;

class DownloadsPage extends StatefulWidget {
  final Services services;
  final void Function(Section) onNavigate;
  const DownloadsPage({super.key, required this.services, required this.onNavigate});

  /// Top-bar actions (AppBar, built by HomeShell): filter + search first,
  /// then the existing extractor / resume-all / pause-all. The filter and
  /// search buttons call back into this page's state via the callbacks
  /// HomeShell wires with a GlobalKey.
  static List<Widget> appBarActions(BuildContext context, Services s, void Function(Section) go,
          {required VoidCallback onFilter, required VoidCallback onSearch}) =>
      [
        IconButton(
            tooltip: tr('فیلتر'),
            onPressed: onFilter,
            icon: const Icon(Icons.filter_list_rounded)),
        IconButton(
            tooltip: tr('جستجو'),
            onPressed: onSearch,
            icon: const Icon(Icons.search_rounded)),
        IconButton(
            tooltip: tr('استخراج لینک'),
            onPressed: () => go(Section.extractor),
            icon: const Icon(Icons.travel_explore_rounded)),
        IconButton(
            tooltip: tr('شروع همه'),
            onPressed: s.manager.resumeAll,
            icon: const Icon(Icons.play_circle_outline_rounded)),
        IconButton(
            tooltip: tr('توقف همه'),
            onPressed: s.manager.pauseAll,
            icon: const Icon(Icons.pause_circle_outline_rounded)),
      ];

  @override
  State<DownloadsPage> createState() => DownloadsPageState();
}

/// Public so HomeShell can drive it from the AppBar via a GlobalKey
/// (filter panel + search toggle).
class DownloadsPageState extends State<DownloadsPage> {
  _Filter _filter = _Filter.all;
  _Cat _cat = _Cat.all;
  _Time _time = _Time.all;
  String _query = '';
  bool _searching = false;
  final _searchCtrl = TextEditingController();
  final Set<String> _sel = {};

  Services get s => widget.services;

  @override
  void initState() {
    super.initState();
    s.notificationsEnabled.addListener(_onNotifEnabled);
  }

  void _onNotifEnabled() {
    if (mounted) setState(() {});
  }

  @override
  void dispose() {
    _searchCtrl.dispose();
    s.notificationsEnabled.removeListener(_onNotifEnabled);
    super.dispose();
  }

  /// Opens the ADM-style filter panel (bottom sheet with Category + Time).
  void openFilterPanel() {
    if (!mounted) return;
    _openFilterPanel();
  }

  /// Toggles the search field under the header; closing it clears the query.
  void toggleSearch() {
    if (!mounted) return;
    setState(() {
      _searching = !_searching;
      if (!_searching) {
        _query = '';
        _searchCtrl.clear();
      }
    });
  }

  bool _match(DownloadTask t) => _statusMatch(t) && _catMatches(t, _cat) && _timeMatches(t, _time) && _queryMatches(t);

  bool get _filtersActive => _cat != _Cat.all || _time != _Time.all;

  static String _catLabel(_Cat c) => switch (c) {
        _Cat.all => tr('همه'),
        _Cat.others => tr('بقیه'),
        _Cat.archives => tr('آرشیو'),
        _Cat.programs => tr('برنامه'),
        _Cat.video => tr('ویدیو'),
        _Cat.music => tr('موزیک'),
        _Cat.images => tr('عکس'),
        _Cat.documents => tr('اسناد'),
        _Cat.torrents => tr('تورنت'),
      };

  static String _timeLabel(_Time t) => switch (t) {
        _Time.all => tr('همه'),
        _Time.today => tr('امروز'),
        _Time.yesterday => tr('دیروز'),
        _Time.week => tr('هفته'),
        _Time.month => tr('ماه'),
        _Time.year => tr('سال'),
      };

  /// The filter rows moved into the panel, so an active category / time
  /// filter would otherwise be invisible on the list. This strip shows each
  /// active one with an × to clear it; tapping the label reopens the panel.
  Widget _activeFiltersRow() {
    final p = context.pal;
    Widget pill(Key key, String text, VoidCallback onClear) => Padding(
          padding: const EdgeInsetsDirectional.only(end: 6),
          child: Material(
            color: Colors.transparent,
            child: InkWell(
              borderRadius: BorderRadius.circular(20),
              onTap: _openFilterPanel,
              child: Container(
                padding: const EdgeInsetsDirectional.fromSTEB(12, 4, 4, 4),
                decoration: BoxDecoration(
                  borderRadius: BorderRadius.circular(20),
                  color: p.accent.withValues(alpha: p.dark ? .22 : .16),
                  border: Border.all(color: p.accent.withValues(alpha: .6)),
                ),
                child: Row(mainAxisSize: MainAxisSize.min, children: [
                  Text(text, style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w700, color: p.accent)),
                  InkResponse(
                    key: key,
                    radius: 14,
                    onTap: onClear,
                    child: Padding(
                      padding: const EdgeInsets.all(3),
                      child: Icon(Icons.close_rounded, size: 16, color: p.accent),
                    ),
                  ),
                ]),
              ),
            ),
          ),
        );
    return Padding(
      key: const ValueKey('active-filters'),
      padding: const EdgeInsets.fromLTRB(14, 0, 14, 4),
      child: Row(children: [
        Icon(Icons.filter_list_rounded, size: 18, color: p.muted),
        const SizedBox(width: 6),
        Expanded(
          child: SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            child: Row(children: [
              if (_cat != _Cat.all)
                pill(const ValueKey('active-cat-clear'), '${tr('دسته‌بندی')}: ${_catLabel(_cat)}',
                    () => setState(() => _cat = _Cat.all)),
              if (_time != _Time.all)
                pill(const ValueKey('active-time-clear'), '${tr('زمان')}: ${_timeLabel(_time)}',
                    () => setState(() => _time = _Time.all)),
            ]),
          ),
        ),
      ]),
    );
  }

  /// Live search by file name (case-insensitive).
  bool _queryMatches(DownloadTask t) =>
      _query.isEmpty || t.fileName.toLowerCase().contains(_query.toLowerCase());

  bool _statusMatch(DownloadTask t) => switch (_filter) {
        _Filter.all => true,
        _Filter.active => t.status != TaskStatus.completed && t.status != TaskStatus.failed,
        _Filter.done => t.status == TaskStatus.completed,
        _Filter.failed => t.status == TaskStatus.failed,
      };

  /// File-type category of a task. Torrents first (magnet / .torrent file),
  /// HLS is video; the rest follow the extension classifier in links.dart.
  _Cat _categoryOf(DownloadTask t) {
    if (t.kind == TaskKind.torrent) return _Cat.torrents;
    if (t.kind == TaskKind.hls) return _Cat.video;
    return switch (classify(t.fileName)) {
      LinkType.video => _Cat.video,
      LinkType.audio => _Cat.music,
      LinkType.image => _Cat.images,
      LinkType.document => _Cat.documents,
      LinkType.archive => _Cat.archives,
      LinkType.app => _Cat.programs,
      LinkType.stream => _Cat.video,
      LinkType.torrent => _Cat.torrents,
      LinkType.other => _Cat.others,
    };
  }

  bool _catMatches(DownloadTask t, _Cat c) => c == _Cat.all || _categoryOf(t) == c;

  /// Rolling time windows. Unknown creation date (epoch sentinel, see
  /// models.dart) counts only as All / Year.
  bool _timeMatches(DownloadTask t, _Time tm) {
    if (tm == _Time.all) return true;
    final created = t.createdAt;
    if (created.millisecondsSinceEpoch <= 0) return tm == _Time.year;
    final now = DateTime.now();
    final today = DateTime(now.year, now.month, now.day);
    return switch (tm) {
      _Time.all => true,
      _Time.today => !created.isBefore(today),
      // Calendar arithmetic (not 24 h) so DST days in other zones stay correct.
      _Time.yesterday => !created.isBefore(DateTime(now.year, now.month, now.day - 1)) && created.isBefore(today),
      _Time.week => !created.isBefore(now.subtract(const Duration(days: 7))),
      _Time.month => !created.isBefore(now.subtract(const Duration(days: 30))),
      _Time.year => !created.isBefore(now.subtract(const Duration(days: 365))),
    };
  }

  /// Faceted counts: category counts are taken over the status + time +
  /// search filtered tasks, time counts over the status + category + search
  /// filtered ones.
  int _catCount(_Cat c) {
    final base = s.manager.tasks.where((t) => _statusMatch(t) && _timeMatches(t, _time) && _queryMatches(t));
    return c == _Cat.all ? base.length : base.where((t) => _categoryOf(t) == c).length;
  }

  int _timeCount(_Time tm) {
    final base = s.manager.tasks.where((t) => _statusMatch(t) && _catMatches(t, _cat) && _queryMatches(t));
    return base.where((t) => _timeMatches(t, tm)).length;
  }

  @override
  Widget build(BuildContext context) {
    return ManagerBuilder(
      manager: s.manager,
      builder: (context) {
        final m = s.manager;
        final list = m.tasks.where(_match).toList();
        // Keep only visible selections: tasks hidden by the status / category /
        // time filters must not be paused, resumed or deleted by the bar.
        final visible = {for (final t in list) t.id};
        _sel.removeWhere((id) => !visible.contains(id));
        // Windows, wide window: toolbar + table + wide glass dock.
        if (useDesktopLayout(context)) return _desktopBody(list);
        return Stack(children: [
          Column(children: [
            _header(),
            _notifWarning(),
            if (_searching) _searchRow(),
            if (_filtersActive) _activeFiltersRow(),
            if (_sel.isNotEmpty) _selectionBar(),
            Expanded(
              child: list.isEmpty
                  ? (m.tasks.isNotEmpty && (_filtersActive || _query.isNotEmpty) ? _noMatch() : _empty())
                  : ListView.separated(
                      padding: const EdgeInsets.fromLTRB(14, 6, 14, kDockClearance),
                      itemCount: list.length,
                      separatorBuilder: (_, _) => const SizedBox(height: 10),
                      itemBuilder: (c, i) {
                        final t = list[i];
                        return _swipeable(
                          context,
                          t,
                          TaskCard(
                            key: ValueKey('row-${t.id}'),
                            task: t,
                            services: s,
                            selected: _sel.contains(t.id),
                            selecting: _sel.isNotEmpty,
                        // v1.8: long-press opens the item's context menu (Select is its
                        // first entry); while selecting it keeps toggling the selection.
                        onLongPress: () => _sel.isNotEmpty
                            ? setState(() => _toggle(t.id))
                            : _contextMenu(t),
                        onTap: () => _sel.isNotEmpty ? setState(() => _toggle(t.id)) : showTaskSheet(context, s, t),
                      ),
                  );
                  },
            ),
            ),
          ]),
          PositionedDirectional(
            start: 0,
            end: 0,
            bottom: 14,
            child: Center(child: _dock()),
          ),
        ]);
      },
    );
  }

  /// v2.0: Apple-style swipe actions on a download row (mobile list):
  /// physical right → pause / resume, physical left → delete (confirm + undo).
  /// In RTL locales Dismissible directions flip, so the backgrounds and the
  /// direction checks are swapped when the text direction is RTL — the on-screen
  /// mapping stays the same either way.
  /// Deleting is done manually so the row can disappear via the manager
  /// notification instead of the Dismissible animation.
  Widget _swipeable(BuildContext context, DownloadTask t, Widget child) {
    final m = s.manager;
    final active = t.status == TaskStatus.downloading || t.status == TaskStatus.queued || t.status == TaskStatus.scheduled || t.status == TaskStatus.waiting;
    final resumable = t.status == TaskStatus.paused || t.status == TaskStatus.failed;
    final rtl = Directionality.of(context) == TextDirection.rtl;
    // Physical right = (rtl ? endToStart : startToEnd)
    final rightDir = rtl ? DismissDirection.endToStart : DismissDirection.startToEnd;
    Widget bg(IconData icon, Color color, bool left) => Container(
          alignment: left ? Alignment.centerRight : Alignment.centerLeft,
          padding: const EdgeInsets.symmetric(horizontal: 22),
          margin: const EdgeInsets.symmetric(vertical: 5),
          decoration: BoxDecoration(color: color.withValues(alpha: .18), borderRadius: BorderRadius.circular(16), border: Border.all(color: color.withValues(alpha: .5))),
          child: Icon(icon, color: color),
        );
    final deleteBg = bg(Icons.delete_outline_rounded, Neon.red, true);
    final idleBg = Container(margin: const EdgeInsets.symmetric(vertical: 5));
    return Dismissible(
      key: ValueKey('swipe-${t.id}'),
      // Finished downloads: no pause/resume side at all — only delete on left.
      direction: _sel.isNotEmpty
          ? DismissDirection.none
          : (active || resumable
              ? DismissDirection.horizontal
              : (rtl ? DismissDirection.startToEnd : DismissDirection.endToStart)),
      // Dismissible requires a non-null background when secondaryBackground is
      // set — for finished tasks we pass an invisible placeholder instead of
      // the play/pause icon. In RTL the delete-only direction flips, so the
      // delete background has to swap sides too.
      background: (active || resumable)
          ? bg(active ? Icons.pause_rounded : Icons.play_arrow_rounded, active ? Neon.orange : Neon.green, false)
          : (rtl ? deleteBg : idleBg),
      secondaryBackground: (active || resumable)
          ? deleteBg
          : (rtl ? idleBg : deleteBg),
      confirmDismiss: (dir) async {
        if (dir == rightDir) {
          if (!active && !resumable) {
            // Completed / cancelled downloads: nothing to pause or resume.
            HapticFeedback.selectionClick();
            return false;
          }
          if (active) {
            m.pause(t.id);
          } else {
            m.resume(t.id);
          }
          HapticFeedback.selectionClick();
          return false;
        }
        final withFile = await confirmDelete(context, 1);
        if (withFile == null) return false;
        final saved = t;
        await m.remove(t.id, deleteFile: withFile);
        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(SnackBar(
            duration: const Duration(seconds: 6),
            content: Text(tr('حذف شد: {name}', {'name': saved.fileName})),
            action: SnackBarAction(
              label: tr('لغو'),
              onPressed: () => m.add(saved, startNow: false),
            ),
          ));
        }
        return false;
      },
      child: child,
    );
  }

  int _count(_Filter f) {
    final old = _filter;
    _filter = f;
    final n = s.manager.tasks.where(_match).length;
    _filter = old;
    return n;
  }

  /// Floating liquid-glass dock: two filter tabs on each side of a central +.
  /// The floating filter dock. [wideWidth] (Windows desktop layout) makes it
  /// that wide and taller, with icon + label side by side and a glass +.
  Widget _dock({double? wideWidth}) {
    final p = context.pal;
    final wide = wideWidth != null;
    Widget tab(_Filter f, IconData icon, IconData sel, String label) {
      final on = _filter == f;
      final c = on ? p.accent : p.text.withValues(alpha: .78);
      final n = _count(f);
      return Expanded(
        child: Semantics(
          selected: on,
          button: true,
          child: InkWell(
            key: ValueKey('dock-${f.name}'),
            borderRadius: BorderRadius.circular(22),
            onTap: () => setState(() => _filter = f),
            child: AnimatedContainer(
              duration: const Duration(milliseconds: 220),
              height: wide ? 58 : null,
              margin: const EdgeInsets.symmetric(horizontal: 2, vertical: 6),
              decoration: BoxDecoration(
                borderRadius: BorderRadius.circular(22),
                color: on ? p.accent.withValues(alpha: p.dark ? .16 : .14) : Colors.transparent,
              ),
              child: wide
                  ? Row(mainAxisAlignment: MainAxisAlignment.center, children: [
                      Badge(
                        isLabelVisible: n > 0 && f != _Filter.all && f != _Filter.done,
                        backgroundColor: f == _Filter.failed ? Neon.red : p.accent,
                        textColor: f == _Filter.failed ? Colors.white : p.onAccent,
                        label: Text(fa(n), style: const TextStyle(fontSize: 9.5, fontWeight: FontWeight.w800)),
                        child: Icon(on ? sel : icon, color: c, size: 24),
                      ),
                      const SizedBox(width: 8),
                      Flexible(
                        child: FittedBox(
                          fit: BoxFit.scaleDown,
                          child: Text(label,
                              maxLines: 1,
                              style: TextStyle(fontSize: 13.5, height: 1.2, fontWeight: on ? FontWeight.w800 : FontWeight.w600, color: c)),
                        ),
                      ),
                    ])
                  : Column(mainAxisAlignment: MainAxisAlignment.center, children: [
                Badge(
                  isLabelVisible: n > 0 && f != _Filter.all && f != _Filter.done,
                  backgroundColor: f == _Filter.failed ? Neon.red : p.accent,
                  textColor: f == _Filter.failed ? Colors.white : p.onAccent,
                  label: Text(fa(n), style: const TextStyle(fontSize: 9.5, fontWeight: FontWeight.w800)),
                  child: Icon(on ? sel : icon, color: c, size: 23),
                ),
                const SizedBox(height: 2),
                FittedBox(
                  fit: BoxFit.scaleDown,
                  child: Text(label,
                      maxLines: 1,
                      style: TextStyle(fontSize: 11, height: 1.2, fontWeight: on ? FontWeight.w800 : FontWeight.w600, color: c)),
                ),
              ]),
            ),
          ),
        ),
      );
    }

    final plus = wide ? _glassPlus() : Padding(
      padding: const EdgeInsets.symmetric(horizontal: 6),
      child: Tooltip(
        message: tr('دانلود جدید'),
        child: GestureDetector(
          key: const ValueKey('dock-add'),
          onTap: () => showAddSheet(context, s),
          child: Container(
            width: 58,
            height: 58,
            decoration: BoxDecoration(
              shape: BoxShape.circle,
              gradient: LinearGradient(
                  begin: Alignment.topLeft,
                  end: Alignment.bottomRight,
                  colors: p.expressive ? [p.accent, Color.lerp(p.accent, Colors.black, .18)!] : [p.accent, Neon.purple]),
              border: Border.all(color: Colors.white.withValues(alpha: .35), width: 1.2),
              boxShadow: [BoxShadow(color: p.accent.withValues(alpha: .45), blurRadius: 18, offset: const Offset(0, 4))],
            ),
            child: Icon(Icons.add_rounded, size: 32, color: p.expressive ? p.onAccent : const Color(0xFF041018)),
          ),
        ),
      ),
    );
    return ConstrainedBox(
      constraints: BoxConstraints(maxWidth: wide ? wideWidth : 460),
      child: Padding(
        padding: EdgeInsets.symmetric(horizontal: wide ? 0 : 14),
        child: Container(
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(36),
            boxShadow: [BoxShadow(color: Colors.black.withValues(alpha: p.dark ? .35 : .12), blurRadius: 24, offset: const Offset(0, 8))],
          ),
          child: Glass(
            forceGlass: true,
            blur: 22,
            radius: BorderRadius.circular(36),
            tint: p.dark ? const Color(0xFF1B2140).withValues(alpha: p.glass ? .30 : .55) : Colors.white.withValues(alpha: .62),
            padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 3),
            child: SizedBox(
              height: wide ? 76 : 66,
              child: Material(
                type: MaterialType.transparency,
                child: Row(children: [
                  tab(_Filter.all, Icons.apps_outlined, Icons.apps_rounded, tr('همه')),
                  tab(_Filter.active, Icons.downloading_outlined, Icons.downloading_rounded, tr('در جریان')),
                  plus,
                  tab(_Filter.done, Icons.task_alt_outlined, Icons.task_alt_rounded, tr('کامل‌شده')),
                  tab(_Filter.failed, Icons.error_outline_rounded, Icons.error_rounded, tr('ناموفق')),
                ]),
              ),
            ),
          ),
        ),
      ),
    );
  }

  // ------------------------------------------------------------ Windows desktop
  /// Desktop layout of the Downloads section (Windows, wide window): toolbar
  /// (search, filter, Resume all / Pause all), a column table of downloads
  /// and the wide liquid-glass dock floating over the bottom of the list.
  Widget _desktopBody(List<DownloadTask> list) {
    return LayoutBuilder(builder: (context, box) {
      final dockW = (box.maxWidth * .6).clamp(560.0, 820.0).clamp(0.0, box.maxWidth - 32).toDouble();
      return Stack(children: [
        Column(children: [
          _desktopToolbar(),
          _notifWarning(),
          if (_filtersActive) _activeFiltersRow(),
          if (_sel.isNotEmpty) _selectionBar(),
          if (list.isNotEmpty) _tableHeader(),
          Expanded(
            child: list.isEmpty
                ? (s.manager.tasks.isNotEmpty && (_filtersActive || _query.isNotEmpty) ? _noMatch() : _empty())
                : ListView.builder(
                    key: const ValueKey('desktop-list'),
                    padding: const EdgeInsets.fromLTRB(16, 2, 16, kDockClearance),
                    itemCount: list.length,
                    itemBuilder: (c, i) {
                      final t = list[i];
                      return DesktopTaskRow(
                        key: ValueKey('row-${t.id}'),
                        task: t,
                        services: s,
                        selected: _sel.contains(t.id),
                        selecting: _sel.isNotEmpty,
                        onTap: () => _sel.isNotEmpty ? setState(() => _toggle(t.id)) : showTaskSheet(context, s, t),
                        onDoubleTap: () {
                          if (_sel.isNotEmpty) return;
                          if (t.status == TaskStatus.completed) {
                            openTaskFile(context, s, t);
                          } else {
                            showTaskSheet(context, s, t);
                          }
                        },
                        onLongPress: () => _sel.isNotEmpty ? setState(() => _toggle(t.id)) : _contextMenu(t),
                        onSecondary: (pos) => _contextMenu(t, at: pos),
                      );
                    },
                  ),
          ),
        ]),
        PositionedDirectional(
          start: 0,
          end: 0,
          bottom: 16,
          child: Center(child: _dock(wideWidth: dockW)),
        ),
      ]);
    });
  }

  Widget _desktopToolbar() {
    final p = context.pal;
    final m = s.manager;
    OutlineInputBorder border(Color c) => OutlineInputBorder(borderRadius: BorderRadius.circular(14), borderSide: BorderSide(color: c));
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 16, 16, 10),
      child: Row(children: [
        Expanded(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 460),
            child: SizedBox(
              height: 44,
              child: TextField(
                key: const ValueKey('desktop-search'),
                controller: _searchCtrl,
                textInputAction: TextInputAction.search,
                onChanged: (v) => setState(() => _query = v.trim()),
                style: const TextStyle(fontSize: 13.5),
                decoration: InputDecoration(
                  hintText: tr('جستجو در دانلودها…'),
                  prefixIcon: const Icon(Icons.search_rounded, size: 20),
                  suffixIcon: _query.isEmpty
                      ? null
                      : IconButton(
                          icon: const Icon(Icons.close_rounded, size: 18),
                          onPressed: () => setState(() {
                            _searchCtrl.clear();
                            _query = '';
                          }),
                        ),
                  filled: true,
                  fillColor: p.card,
                  isDense: true,
                  border: border(p.line),
                  enabledBorder: border(p.line),
                  focusedBorder: border(p.accent),
                  contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
                ),
              ),
            ),
          ),
        ),
        const SizedBox(width: 6),
        IconButton(
            key: const ValueKey('desktop-filter'),
            tooltip: tr('فیلتر'),
            onPressed: _openFilterPanel,
            icon: Icon(Icons.filter_list_rounded, color: _filtersActive ? p.accent : null)),
        IconButton(
            tooltip: tr('استخراج لینک'),
            onPressed: () => widget.onNavigate(Section.extractor),
            icon: const Icon(Icons.travel_explore_rounded)),
        const Spacer(),
        OutlinedButton.icon(
          key: const ValueKey('desktop-resume-all'),
          onPressed: m.resumeAll,
          icon: const Icon(Icons.play_arrow_rounded, size: 19),
          label: Text(tr('ادامه همه')),
          style: OutlinedButton.styleFrom(minimumSize: const Size(0, 42), shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12))),
        ),
        const SizedBox(width: 8),
        OutlinedButton.icon(
          key: const ValueKey('desktop-pause-all'),
          onPressed: m.pauseAll,
          icon: const Icon(Icons.pause_rounded, size: 19),
          label: Text(tr('توقف همه')),
          style: OutlinedButton.styleFrom(minimumSize: const Size(0, 42), shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12))),
        ),
      ]),
    );
  }

  Widget _tableHeader() {
    final p = context.pal;
    final st = TextStyle(fontSize: 12, fontWeight: FontWeight.w700, color: p.muted);
    return Container(
      margin: const EdgeInsets.fromLTRB(16, 0, 16, 4),
      padding: const EdgeInsets.fromLTRB(12, 8, 12, 8),
      decoration: BoxDecoration(border: Border(bottom: BorderSide(color: p.line))),
      child: Row(children: [
        const SizedBox(width: kRowLead),
        Expanded(child: Text(tr('نام فایل'), style: st)),
        SizedBox(width: kColSize, child: Text(tr('حجم'), style: st)),
        SizedBox(width: kColSpeed, child: Text(tr('سرعت'), style: st)),
        SizedBox(width: kColEta, child: Text(tr('زمان باقی'), style: st)),
        SizedBox(width: kColStatus, child: Text(tr('وضعیت'), style: st)),
      ]),
    );
  }

  /// Centre + of the wide dock: a liquid-glass circle (frosted, translucent,
  /// top highlight + light rim) instead of the solid accent fill.
  Widget _glassPlus() {
    final p = context.pal;
    final dark = p.dark;
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 10),
      child: Tooltip(
        message: tr('دانلود جدید'),
        child: GestureDetector(
          key: const ValueKey('dock-add'),
          onTap: () => showAddSheet(context, s),
          child: MouseRegion(
            cursor: SystemMouseCursors.click,
            child: Container(
              width: 64,
              height: 64,
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                boxShadow: [
                  BoxShadow(color: p.accent.withValues(alpha: .35), blurRadius: 22, offset: const Offset(0, 4)),
                  BoxShadow(color: Colors.black.withValues(alpha: dark ? .30 : .10), blurRadius: 12, offset: const Offset(0, 6)),
                ],
              ),
              child: ClipOval(
                child: BackdropFilter(
                  filter: ImageFilter.blur(sigmaX: 16, sigmaY: 16),
                  child: Container(
                    decoration: BoxDecoration(
                      shape: BoxShape.circle,
                      // Translucent body with a faint accent tint.
                      color: Color.lerp(Colors.white, p.accent, .25)!.withValues(alpha: dark ? .14 : .40),
                      border: Border.all(color: Colors.white.withValues(alpha: dark ? .45 : .85), width: 1.4),
                      gradient: LinearGradient(
                        begin: Alignment.topCenter,
                        end: Alignment.bottomCenter,
                        colors: [
                          Colors.white.withValues(alpha: dark ? .32 : .70),
                          Colors.white.withValues(alpha: dark ? .06 : .18),
                          p.accent.withValues(alpha: dark ? .16 : .14),
                        ],
                        stops: const [0, .5, 1],
                      ),
                    ),
                    child: Stack(alignment: Alignment.center, children: [
                      // Specular highlight near the top rim.
                      Positioned(
                        top: 5,
                        child: Container(
                          width: 38,
                          height: 18,
                          decoration: BoxDecoration(
                            borderRadius: const BorderRadius.all(Radius.elliptical(19, 9)),
                            gradient: LinearGradient(
                              begin: Alignment.topCenter,
                              end: Alignment.bottomCenter,
                              colors: [Colors.white.withValues(alpha: dark ? .30 : .65), Colors.white.withValues(alpha: 0)],
                            ),
                          ),
                        ),
                      ),
                      Icon(Icons.add_rounded, size: 34, color: dark ? Colors.white : p.accent),
                    ]),
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  void _toggle(String id) => _sel.contains(id) ? _sel.remove(id) : _sel.add(id);

  Widget _header() {
    final m = s.manager;
    final p = context.pal;
    final active = m.tasks.where((t) => t.isActive).length;
    final w = m.settings.window;
    final inW = inWindow(w, DateTime.now());
    return Padding(
      padding: const EdgeInsets.fromLTRB(14, 4, 14, 6),
      child: Column(children: [
        Glass(
          radius: BorderRadius.circular(p.radius + 2),
          tint: p.glass ? null : Colors.transparent,
          child: Container(
          padding: const EdgeInsets.all(14),
          decoration: p.glass
              ? null
              : BoxDecoration(
                  borderRadius: BorderRadius.circular(p.radius + 2),
                  gradient: LinearGradient(colors: [p.accent.withValues(alpha: .14), Neon.purple.withValues(alpha: .10)]),
                ),
          child: Row(children: [
            const NeonTile(Icons.speed_rounded, Neon.cyan, size: 44),
            const SizedBox(width: 12),
            Expanded(
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text(active > 0 ? tr('{n} دانلود فعال', {'n': fa(active)}) : tr('آماده'), style: TextStyle(fontWeight: FontWeight.w800, fontSize: 16, color: p.text)),
                Text(
                    w.enabled
                        ? (inW ? tr('بازه‌ی زمانی فعال: {a} تا {b}', {'a': fa(hhmm(w.startMinute)), 'b': fa(hhmm(w.endMinute))}) : tr('خارج از بازه‌ی زمانی — شروع {a}', {'a': fa(hhmm(w.startMinute))}))
                        : tr('{q} در صف · حداکثر {c} همزمان', {'q': fa(m.tasks.where((t) => t.status == TaskStatus.queued).length), 'c': fa(m.settings.maxConcurrent)}),
                    style: TextStyle(fontSize: 12.5, color: p.muted)),
              ]),
            ),
            Text(sp(m.totalSpeed), style: TextStyle(fontWeight: FontWeight.w800, color: p.accent, fontSize: 15)),
          ]),
        ),
        ),
      ]),
    );
  }

  /// "Notifications are off" banner. Shown only when the system check
  /// positively says notifications are disabled and a download exists
  /// that could show one. The button opens the app's system Settings page.
  Widget _notifWarning() {
    if (s.notificationsEnabled.value != false) return const SizedBox.shrink();
    if (!s.manager.tasks.any((t) => t.status != TaskStatus.completed)) return const SizedBox.shrink();
    final p = context.pal;
    return Padding(
      padding: const EdgeInsets.fromLTRB(14, 2, 14, 6),
      child: Glass(
        radius: BorderRadius.circular(p.radius),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
          child: Row(children: [
            const Icon(Icons.notifications_off_rounded, color: Neon.orange, size: 22),
            const SizedBox(width: 10),
            Expanded(
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text(tr('اعلان‌ها خاموش‌اند'),
                    style: TextStyle(fontWeight: FontWeight.w800, fontSize: 13.5, color: p.text)),
                const SizedBox(height: 2),
                Text(tr('پیشرفت دانلود در نوار اعلان دیده نمی‌شود.'),
                    style: TextStyle(fontSize: 12, color: p.muted)),
              ]),
            ),
            TextButton(onPressed: () => s.openNotificationSettings(), child: Text(tr('روشن کردن'))),
          ]),
        ),
      ),
    );
  }

  /// Live search field (toggled by the AppBar magnifier). Filters by file
  /// name; closing it clears the query.
  Widget _searchRow() {
    final p = context.pal;
    return Padding(
      padding: const EdgeInsets.fromLTRB(14, 2, 14, 6),
      child: TextField(
        controller: _searchCtrl,
        autofocus: true,
        textInputAction: TextInputAction.search,
        onChanged: (v) => setState(() => _query = v.trim()),
        decoration: InputDecoration(
          hintText: tr('جستجو در دانلودها…'),
          prefixIcon: const Icon(Icons.search_rounded),
          suffixIcon: IconButton(
            icon: const Icon(Icons.close_rounded),
            onPressed: () => setState(() {
              _searchCtrl.clear();
              _query = '';
              _searching = false;
            }),
          ),
          filled: true,
          fillColor: p.card,
          border: OutlineInputBorder(borderRadius: BorderRadius.circular(16), borderSide: BorderSide(color: p.line)),
          enabledBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(16), borderSide: BorderSide(color: p.line)),
          focusedBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(16), borderSide: BorderSide(color: p.accent)),
          contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
        ),
      ),
    );
  }

  /// ADM-style filter panel (bottom sheet): Category section above, Time
  /// section below, each chip with its faceted count. Tapping the active
  /// chip returns it to All. The sheet rebuilds live as chips are tapped.
  void _openFilterPanel() {
    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      builder: (c) => StatefulBuilder(
        builder: (c, setSheet) {
          void pickCat(_Cat v) {
            setState(() => _cat = _cat == v && v != _Cat.all ? _Cat.all : v);
            setSheet(() {});
          }

          void pickTime(_Time v) {
            setState(() => _time = _time == v && v != _Time.all ? _Time.all : v);
            setSheet(() {});
          }

          Widget sectionLabel(String label) => Padding(
                padding: const EdgeInsets.only(top: 14, bottom: 8),
                child: Text(label, style: TextStyle(fontSize: 14, fontWeight: FontWeight.w800, color: context.pal.text)),
              );
          Widget chip(_Cat? cat, _Time? tm, String label) {
            final selected = cat != null ? _cat == cat : _time == tm;
            return _chip(
              key: ValueKey(cat != null ? 'cat-${cat.name}' : 'time-${tm!.name}'),
              label: label,
              count: cat != null ? _catCount(cat) : _timeCount(tm!),
              selected: selected,
              onTap: () => cat != null ? pickCat(cat) : pickTime(tm!),
            );
          }

          final p = context.pal;
          return Padding(
            padding: EdgeInsets.only(bottom: MediaQuery.of(c).viewInsets.bottom),
            child: SingleChildScrollView(
              padding: const EdgeInsets.fromLTRB(18, 10, 18, 24),
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Center(
                  child: Container(
                    width: 40,
                    height: 4,
                    decoration: BoxDecoration(color: p.line, borderRadius: BorderRadius.circular(2)),
                  ),
                ),
                const SizedBox(height: 12),
                Row(children: [
                  Text(tr('فیلتر'), style: TextStyle(fontSize: 18, fontWeight: FontWeight.w800, color: p.text)),
                  const Spacer(),
                  TextButton(
                    key: const ValueKey('panel-clear'),
                    onPressed: () {
                      setState(() {
                        _cat = _Cat.all;
                        _time = _Time.all;
                      });
                      setSheet(() {});
                    },
                    child: Text(tr('پاک کردن فیلترها')),
                  ),
                ]),
                sectionLabel(tr('دسته‌بندی')),
                Wrap(spacing: 0, runSpacing: 8, children: [
                  chip(_Cat.all, null, tr('همه')),
                  chip(_Cat.others, null, tr('بقیه')),
                  chip(_Cat.archives, null, tr('آرشیو')),
                  chip(_Cat.programs, null, tr('برنامه')),
                  chip(_Cat.video, null, tr('ویدیو')),
                  chip(_Cat.music, null, tr('موزیک')),
                  chip(_Cat.images, null, tr('عکس')),
                  chip(_Cat.documents, null, tr('اسناد')),
                  chip(_Cat.torrents, null, tr('تورنت')),
                ]),
                sectionLabel(tr('زمان')),
                Wrap(spacing: 0, runSpacing: 8, children: [
                  chip(null, _Time.all, tr('همه')),
                  chip(null, _Time.today, tr('امروز')),
                  chip(null, _Time.yesterday, tr('دیروز')),
                  chip(null, _Time.week, tr('هفته')),
                  chip(null, _Time.month, tr('ماه')),
                  chip(null, _Time.year, tr('سال')),
                ]),
              ]),
            ),
          );
        },
      ),
    );
  }

  Widget _chip({required Key key, required String label, required int count, required bool selected, required VoidCallback onTap}) {
    final p = context.pal;
    return Padding(
      padding: const EdgeInsetsDirectional.only(end: 6),
      child: Material(
        color: Colors.transparent,
        child: InkWell(
          key: key,
          borderRadius: BorderRadius.circular(20),
          onTap: onTap,
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 7),
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(20),
              color: selected ? p.accent.withValues(alpha: p.dark ? .22 : .16) : p.card,
              border: Border.all(color: selected ? p.accent.withValues(alpha: .6) : p.line),
            ),
            child: Row(mainAxisSize: MainAxisSize.min, children: [
              Text(label,
                  style: TextStyle(
                      fontSize: 13,
                      fontWeight: selected ? FontWeight.w800 : FontWeight.w600,
                      color: selected ? p.accent : p.text)),
              const SizedBox(width: 5),
              Text(fa(count),
                  style: TextStyle(fontSize: 12, fontWeight: FontWeight.w700, color: selected ? p.accent : p.muted)),
            ]),
          ),
        ),
      ),
    );
  }

  /// Long-press menu of a download (v1.8): Select, Refresh link (unfinished),
  /// Pause / Resume, Details, Copy link, Delete.
  /// Entries of the item menu: (id, icon, label, colour).
  List<(String, IconData, String, Color?)> _ctxEntries(DownloadTask t) => [
        ('select', Icons.check_circle_outline_rounded, tr('انتخاب'), null),
        if (t.status != TaskStatus.completed) ('refresh', Icons.link_rounded, tr('تازه‌سازی لینک'), t.linkExpired ? Neon.yellow : null),
        if (t.isActive || t.status == TaskStatus.queued || t.status == TaskStatus.waiting || t.status == TaskStatus.scheduled)
          ('pause', Icons.pause_rounded, tr('مکث'), null),
        if (t.status == TaskStatus.paused) ('resume', Icons.play_arrow_rounded, tr('ادامه'), null),
        if (t.status == TaskStatus.failed) ('retry', Icons.refresh_rounded, tr('تلاش دوباره'), null),
        // Windows: open the file / show it in Explorer.
        if (s.isWindows && t.status == TaskStatus.completed) ('open', Icons.open_in_new_rounded, tr('باز کردن'), null),
        if (s.isWindows && t.status == TaskStatus.completed) ('folder', Icons.folder_open_rounded, tr('نمایش در پوشه'), null),
        ('details', Icons.info_outline_rounded, tr('جزئیات'), null),
        ('copy', Icons.copy_rounded, tr('کپی لینک'), null),
        ('delete', Icons.delete_outline_rounded, tr('حذف'), Neon.red),
      ];

  /// Item menu. [at] (global position) shows it as a desktop popup menu at
  /// the pointer (right-click on Windows); otherwise the Android bottom sheet.
  Future<void> _contextMenu(DownloadTask t, {Offset? at}) async {
    final m = s.manager;
    final String? act;
    if (at != null) {
      final overlay = Overlay.of(context).context.findRenderObject() as RenderBox;
      act = await showMenu<String>(
        context: context,
        position: RelativeRect.fromRect(at & const Size(1, 1), Offset.zero & overlay.size),
        items: [
          for (final (id, icon, label, color) in _ctxEntries(t))
            PopupMenuItem<String>(
              key: ValueKey('ctx-$id'),
              value: id,
              height: 40,
              child: Row(children: [
                Icon(icon, size: 19, color: color),
                const SizedBox(width: 12),
                Text(label, style: TextStyle(color: color)),
              ]),
            ),
        ],
      );
    } else {
      act = await showModalBottomSheet<String>(
      context: context,
      useSafeArea: true,
      builder: (c) {
        Widget item(String id, IconData i, String label, {Color? color}) => ListTile(
              key: ValueKey('ctx-$id'),
              leading: Icon(i, color: color),
              title: Text(label, style: TextStyle(color: color)),
              onTap: () => Navigator.pop(c, id),
            );
        return ListView(shrinkWrap: true, padding: const EdgeInsets.only(bottom: 12), children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(20, 4, 20, 8),
            child: Text(t.fileName, maxLines: 2, overflow: TextOverflow.ellipsis, style: const TextStyle(fontWeight: FontWeight.w800)),
          ),
          for (final (id, icon, label, color) in _ctxEntries(t)) item(id, icon, label, color: color),
        ]);
      },
    );
    }
    if (!mounted || act == null) return;
    switch (act) {
      case 'open':
        await openTaskFile(context, s, t);
      case 'folder':
        await s.showInFolder(taskFilePath(t));
      case 'select':
        setState(() => _toggle(t.id));
      case 'refresh':
        await showRefreshLinkSheet(context, s, t);
      case 'pause':
        m.pause(t.id);
      case 'resume':
        m.resume(t.id);
      case 'retry':
        m.retry(t.id);
      case 'details':
        await showTaskSheet(context, s, t);
      case 'copy':
        await Clipboard.setData(ClipboardData(text: t.magnet ?? t.url));
        if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(tr('لینک کپی شد'))));
      case 'delete':
        final withFile = await confirmDelete(context, 1);
        if (withFile == null) return;
        await m.remove(t.id, deleteFile: withFile);
    }
  }

  Widget _selectionBar() => Container(
        margin: const EdgeInsets.symmetric(horizontal: 14, vertical: 4),
        padding: const EdgeInsets.symmetric(horizontal: 8),
        decoration: BoxDecoration(color: context.pal.card, borderRadius: BorderRadius.circular(14), border: Border.all(color: context.pal.line)),
        child: Row(children: [
          IconButton(onPressed: () => setState(_sel.clear), icon: const Icon(Icons.close_rounded)),
          Text(tr('{n} انتخاب شده', {'n': fa(_sel.length)}), style: const TextStyle(fontWeight: FontWeight.w700)),
          const Spacer(),
          IconButton(
              tooltip: tr('انتخاب همه'),
              onPressed: () => setState(() => _sel.addAll(s.manager.tasks.where(_match).map((t) => t.id))),
              icon: const Icon(Icons.select_all_rounded)),
          IconButton(
              tooltip: tr('ادامه'),
              onPressed: () {
                for (final id in _sel) {
                  s.manager.resume(id, now: false);
                }
                setState(_sel.clear);
              },
              icon: const Icon(Icons.play_arrow_rounded, color: Neon.green)),
          IconButton(
              tooltip: tr('توقف'),
              onPressed: () {
                for (final id in _sel) {
                  s.manager.pause(id);
                }
                setState(_sel.clear);
              },
              icon: const Icon(Icons.pause_rounded, color: Neon.orange)),
          IconButton(
              tooltip: tr('حذف'),
              onPressed: () async {
                final withFile = await confirmDelete(context, _sel.length);
                if (withFile == null) return;
                for (final id in _sel.toList()) {
                  await s.manager.remove(id, deleteFile: withFile);
                }
                setState(_sel.clear);
              },
              icon: const Icon(Icons.delete_outline_rounded, color: Neon.red)),
        ]),
      );

  /// Shown when downloads exist but the category / time filters hide them all.
  Widget _noMatch() => Center(
        child: Padding(
          padding: const EdgeInsets.all(30),
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            const NeonTile(Icons.filter_alt_off_rounded, Neon.cyan, size: 64),
            const SizedBox(height: 14),
            Text(tr('دانلودی با این فیلترها پیدا نشد'),
                textAlign: TextAlign.center,
                style: TextStyle(fontSize: 16, fontWeight: FontWeight.w800, color: context.pal.text)),
            const SizedBox(height: 8),
            TextButton(
              key: const ValueKey('clear-filters'),
              onPressed: () => setState(() {
                _cat = _Cat.all;
                _time = _Time.all;
                _query = '';
                _searchCtrl.clear();
                _searching = false;
              }),
              child: Text(tr('پاک کردن فیلترها')),
            ),
          ]),
        ),
      );

  Widget _empty() => Center(
        child: Padding(
          padding: const EdgeInsets.all(30),
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            const NeonTile(Icons.cloud_download_rounded, Neon.cyan, size: 76),
            const SizedBox(height: 18),
            Text(tr('هنوز دانلودی نداری'), style: TextStyle(fontSize: 17, fontWeight: FontWeight.w800, color: context.pal.text)),
            const SizedBox(height: 6),
            Text(tr('روی + بزن یا لینکی را کپی کن تا خودکار شناسایی شود.'),
                textAlign: TextAlign.center, style: TextStyle(color: context.pal.muted)),
          ]),
        ),
      );
}

/// Returns null = cancel, false = remove from list only, true = also delete the file.
Future<bool?> confirmDelete(BuildContext context, int n) {
  var withFile = false;
  return showDialog<bool>(
    context: context,
    builder: (c) => StatefulBuilder(
      builder: (c, set) => AlertDialog(
        title: Text(n == 1 ? tr('حذف دانلود') : tr('حذف {n} دانلود', {'n': fa(n)})),
        content: CheckboxListTile(
          contentPadding: EdgeInsets.zero,
          value: withFile,
          onChanged: (v) => set(() => withFile = v!),
          title: Text(tr('فایل هم از حافظه پاک شود')),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(c), child: Text(tr('لغو'))),
          FilledButton(
              style: FilledButton.styleFrom(backgroundColor: Neon.red),
              onPressed: () => Navigator.pop(c, withFile),
              child: Text(tr('حذف'))),
        ],
      ),
    ),
  );
}

IconData iconForTask(DownloadTask t) {
  if (t.kind == TaskKind.torrent) return Icons.share_rounded;
  if (t.kind == TaskKind.hls) return Icons.live_tv_rounded;
  if (t.kind == TaskKind.ftp) return Icons.cloud_download_rounded;
  return switch (classify(t.fileName)) {
    LinkType.video => Icons.movie_rounded,
    LinkType.audio => Icons.music_note_rounded,
    LinkType.document => Icons.description_rounded,
    LinkType.archive => Icons.folder_zip_rounded,
    LinkType.image => Icons.image_rounded,
    LinkType.app => Icons.android_rounded,
    _ => Icons.insert_drive_file_rounded,
  };
}

Color colorForTask(DownloadTask t) => switch (t.status) {
      TaskStatus.completed => t.hashOk == false ? Neon.red : Neon.green,
      TaskStatus.failed => Neon.red,
      TaskStatus.paused => Neon.orange,
      TaskStatus.scheduled || TaskStatus.waiting => Neon.purple,
      TaskStatus.queued => Neon.muted,
      _ => Neon.cyan,
    };

String statusFa(DownloadTask t, {bool networkBlocked = false}) => switch (t.status) {
      TaskStatus.queued => tr('در صف'),
      TaskStatus.downloading => tr('در حال دانلود'),
      TaskStatus.paused => tr('متوقف'),
      TaskStatus.completed => tr('کامل شد'),
      TaskStatus.failed => t.linkExpired ? tr('لینک منقضی شده') : tr('ناموفق'),
      TaskStatus.scheduled => t.scheduledAt != null ? tr('زمان‌بندی: {date}', {'date': jalaliStr(t.scheduledAt!)}) : tr('زمان‌بندی‌شده'),
      TaskStatus.waiting => networkBlocked ? tr('منتظر شبکه‌ی مجاز') : tr('منتظر بازه‌ی زمانی'),
      TaskStatus.merging => tr('ادغام قطعات…'),
      TaskStatus.verifying => tr('بررسی صحت…'),
    };

class TaskCard extends StatelessWidget {
  final DownloadTask task;
  final Services services;
  final bool selected, selecting;
  final VoidCallback onTap, onLongPress;
  const TaskCard(
      {super.key,
      required this.task,
      required this.services,
      required this.selected,
      required this.selecting,
      required this.onTap,
      required this.onLongPress});

  @override
  Widget build(BuildContext context) {
    final t = task;
    final p = context.pal;
    final c0 = colorForTask(t);
    // Neon cyan is the "active" colour; follow the theme accent (contrast on light themes).
    final c = c0 == Neon.cyan ? p.accent : (c0 == Neon.muted ? p.muted : c0);
    final m = services.manager;
    final sizeLine = t.totalBytes > 0 ? '${sz(t.downloadedBytes)} / ${sz(t.totalBytes)}' : sz(t.downloadedBytes);
    final extra = <String>[
      if (t.kind == TaskKind.hls && t.hlsTotal > 0) tr('قطعه {a}/{b}', {'a': t.hlsDone, 'b': t.hlsTotal}),
      if (t.status == TaskStatus.downloading && t.speed > 0) sp(t.speed),
      if (t.status == TaskStatus.downloading && t.eta >= 0) du(t.eta),
      if (t.kind == TaskKind.torrent && m.torrentRunner(t.id) != null) tr('{n} peer', {'n': m.torrentRunner(t.id)!.peers}),
    ];
    final br = BorderRadius.circular(p.radius);
    return Glass(
      radius: br,
      selected: selected,
      blur: 14,
      child: Material(
        type: MaterialType.transparency,
        child: InkWell(
        borderRadius: br,
        onTap: onTap,
        onLongPress: onLongPress,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(12, 12, 6, 12),
          child: Row(children: [
            selecting
                ? SizedBox(width: 46, child: Icon(selected ? Icons.check_circle_rounded : Icons.radio_button_unchecked_rounded, color: selected ? Neon.cyan : p.muted))
                : NeonTile(iconForTask(t), c, size: 46),
            const SizedBox(width: 12),
            Expanded(
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text(t.fileName, maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(fontWeight: FontWeight.w700, fontSize: 14.5, color: p.text)),
                const SizedBox(height: 7),
                TaskProgressBar(t.progress,
                    // One segment per connection while a multi-part download is unfinished.
                    parts: t.status == TaskStatus.completed ? null : partProgress(t, live: m.livePositions(t.id)),
                    color: c,
                    active: t.status == TaskStatus.downloading,
                    indeterminate: t.status == TaskStatus.downloading && t.totalBytes <= 0 || t.status == TaskStatus.merging),
                const SizedBox(height: 6),
                Text('${fa(sizeLine)}${extra.isEmpty ? '' : '  ·  ${fa(extra.join('  ·  '))}'}',
                    maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 12, color: p.muted)),
                const SizedBox(height: 2),
                Row(children: [
                  Flexible(
                      child: Text(statusFa(t, networkBlocked: services.manager.networkBlocked),
                          maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 12, color: c, fontWeight: FontWeight.w600))),
                  if (t.totalBytes > 0 && t.status != TaskStatus.completed)
                    Text('  ${fa((t.progress * 100).toStringAsFixed(0))}$pct', style: TextStyle(fontSize: 12, color: c)),
                  if (t.hashOk == true) const Padding(padding: EdgeInsets.only(right: 6), child: Icon(Icons.verified_rounded, size: 15, color: Neon.green)),
                  if (t.error != null && t.status != TaskStatus.downloading)
                    Expanded(
                        child: Text('  ${t.error}',
                            maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 11, color: p.muted))),
                ]),
              ]),
            ),
            if (!selecting) _action(context),
          ]),
        ),
      ),
      ),
    );
  }

  Widget _action(BuildContext context) {
    final t = task;
    final m = services.manager;
    switch (t.status) {
      case TaskStatus.downloading:
      case TaskStatus.queued:
      case TaskStatus.waiting:
      case TaskStatus.scheduled:
        return IconButton(onPressed: () => m.pause(t.id), icon: const Icon(Icons.pause_rounded, color: Neon.orange));
      case TaskStatus.paused:
        return IconButton(onPressed: () => m.resume(t.id), icon: const Icon(Icons.play_arrow_rounded, color: Neon.green));
      case TaskStatus.failed:
        // v1.8: an expired link gets "Refresh link" instead of a plain retry.
        if (t.linkExpired) {
          return IconButton(
              key: ValueKey('refresh-${t.id}'),
              tooltip: tr('تازه‌سازی لینک'),
              onPressed: () => showRefreshLinkSheet(context, services, t),
              icon: const Icon(Icons.link_rounded, color: Neon.yellow));
        }
        return IconButton(onPressed: () => m.retry(t.id), icon: const Icon(Icons.refresh_rounded, color: Neon.cyan));
      case TaskStatus.completed:
        // Opens the file itself (same logic as "Open" in the details sheet).
        return IconButton(
            key: ValueKey('open-${t.id}'),
            tooltip: tr('باز کردن'),
            onPressed: () => openTaskFile(context, services, t),
            icon: const Icon(Icons.open_in_new_rounded, color: Neon.green));
      default:
        return const SizedBox(width: 48, child: Center(child: SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2))));
    }
  }
}

// ------------------------------------------------------------ Windows desktop rows
/// Column widths of the desktop download table.
const double kRowLead = 48, kColSize = 150, kColSpeed = 110, kColEta = 96, kColStatus = 150;

/// One download as a desktop table row: action button, name + progress bar,
/// size, speed, time left, status. Hover highlights it; right-click opens the
/// item menu at the pointer; double-click opens a finished file.
class DesktopTaskRow extends StatefulWidget {
  final DownloadTask task;
  final Services services;
  final bool selected, selecting;
  final VoidCallback onTap, onDoubleTap, onLongPress;
  final void Function(Offset globalPosition) onSecondary;
  const DesktopTaskRow({
    super.key,
    required this.task,
    required this.services,
    required this.selected,
    required this.selecting,
    required this.onTap,
    required this.onDoubleTap,
    required this.onLongPress,
    required this.onSecondary,
  });

  @override
  State<DesktopTaskRow> createState() => _DesktopTaskRowState();
}

class _DesktopTaskRowState extends State<DesktopTaskRow> {
  bool _hover = false;

  @override
  Widget build(BuildContext context) {
    final t = widget.task;
    final p = context.pal;
    final m = widget.services.manager;
    final c0 = colorForTask(t);
    final c = c0 == Neon.cyan ? p.accent : (c0 == Neon.muted ? p.muted : c0);
    final running = t.status == TaskStatus.downloading;
    final size = t.totalBytes > 0
        ? (t.status == TaskStatus.completed ? sz(t.totalBytes) : '${sz(t.downloadedBytes)} / ${sz(t.totalBytes)}')
        : (t.downloadedBytes > 0 ? sz(t.downloadedBytes) : '—');
    final speed = running && t.speed > 0 ? sp(t.speed) : '—';
    final eta = running && t.eta >= 0 ? du(t.eta) : '—';
    var status = statusFa(t, networkBlocked: m.networkBlocked);
    if (t.totalBytes > 0 && t.status != TaskStatus.completed) status = '$status ${fa((t.progress * 100).toStringAsFixed(0))}$pct';
    final cell = TextStyle(fontSize: 12.5, color: p.text.withValues(alpha: .85));
    final bg = widget.selected
        ? p.accent.withValues(alpha: p.dark ? .16 : .12)
        : (_hover ? p.text.withValues(alpha: p.dark ? .06 : .05) : Colors.transparent);
    return MouseRegion(
      onEnter: (_) => setState(() => _hover = true),
      onExit: (_) => setState(() => _hover = false),
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onSecondaryTapUp: (d) => widget.onSecondary(d.globalPosition),
        onDoubleTap: widget.onDoubleTap,
        child: Material(
          type: MaterialType.transparency,
          child: InkWell(
            borderRadius: BorderRadius.circular(14),
            onTap: widget.onTap,
            onLongPress: widget.onLongPress,
            child: AnimatedContainer(
              duration: const Duration(milliseconds: 120),
              margin: const EdgeInsets.symmetric(vertical: 2),
              padding: const EdgeInsets.fromLTRB(12, 10, 12, 10),
              decoration: BoxDecoration(
                color: bg,
                borderRadius: BorderRadius.circular(14),
                border: Border.all(color: widget.selected ? p.accent.withValues(alpha: .5) : Colors.transparent),
              ),
              child: Row(children: [
                SizedBox(
                  width: kRowLead,
                  child: widget.selecting
                      ? Icon(widget.selected ? Icons.check_circle_rounded : Icons.radio_button_unchecked_rounded,
                          color: widget.selected ? Neon.cyan : p.muted)
                      : _action(context, c),
                ),
                Expanded(
                  child: Padding(
                    padding: const EdgeInsetsDirectional.only(end: 16),
                    child: Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
                      Row(children: [
                        Flexible(
                          child: Text(t.fileName,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(fontWeight: FontWeight.w700, fontSize: 13.5, color: p.text)),
                        ),
                        if (t.hashOk == true)
                          const Padding(
                              padding: EdgeInsetsDirectional.only(start: 6), child: Icon(Icons.verified_rounded, size: 14, color: Neon.green)),
                      ]),
                      const SizedBox(height: 7),
                      TaskProgressBar(t.progress,
                          parts: t.status == TaskStatus.completed ? null : partProgress(t, live: m.livePositions(t.id)),
                          color: c,
                          active: t.status == TaskStatus.downloading,
                          indeterminate: running && t.totalBytes <= 0 || t.status == TaskStatus.merging),
                    ]),
                  ),
                ),
                // Numbers read left-to-right even in RTL ("3.5 / 5.7 GB").
                SizedBox(width: kColSize, child: _ltrCell(fa(size), cell)),
                SizedBox(width: kColSpeed, child: _ltrCell(speed, cell)),
                SizedBox(width: kColEta, child: _ltrCell(eta, cell)),
                SizedBox(
                  width: kColStatus,
                  child: Tooltip(
                    message: t.error ?? '',
                    child: Text(status,
                        maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 12.5, color: c, fontWeight: FontWeight.w600)),
                  ),
                ),
              ]),
            ),
          ),
        ),
      ),
    );
  }

  static Widget _ltrCell(String text, TextStyle style) => Align(
        alignment: AlignmentDirectional.centerStart,
        child: Text(text,
            textDirection: TextDirection.ltr, maxLines: 1, overflow: TextOverflow.ellipsis, style: style),
      );

  Widget _action(BuildContext context, Color c) {
    final t = widget.task;
    final s = widget.services;
    final m = s.manager;
    Widget btn(IconData icon, Color color, VoidCallback onTap, String tip, [Key? key]) => Tooltip(
          message: tip,
          child: InkWell(
            key: key,
            borderRadius: BorderRadius.circular(10),
            onTap: onTap,
            child: Container(
              width: 34,
              height: 34,
              decoration: BoxDecoration(
                color: color.withValues(alpha: .14),
                borderRadius: BorderRadius.circular(10),
                border: Border.all(color: color.withValues(alpha: .35)),
              ),
              child: Icon(icon, size: 19, color: color),
            ),
          ),
        );
    switch (t.status) {
      case TaskStatus.downloading:
      case TaskStatus.queued:
      case TaskStatus.waiting:
      case TaskStatus.scheduled:
        return Align(alignment: AlignmentDirectional.centerStart, child: btn(Icons.pause_rounded, Neon.orange, () => m.pause(t.id), tr('مکث')));
      case TaskStatus.paused:
        return Align(alignment: AlignmentDirectional.centerStart, child: btn(Icons.play_arrow_rounded, Neon.green, () => m.resume(t.id), tr('ادامه')));
      case TaskStatus.failed:
        if (t.linkExpired) {
          return Align(
              alignment: AlignmentDirectional.centerStart,
              child: btn(Icons.link_rounded, Neon.yellow, () => showRefreshLinkSheet(context, s, t), tr('تازه‌سازی لینک'), ValueKey('refresh-${t.id}')));
        }
        return Align(alignment: AlignmentDirectional.centerStart, child: btn(Icons.refresh_rounded, Neon.cyan, () => m.retry(t.id), tr('تلاش دوباره')));
      case TaskStatus.completed:
        return Align(
            alignment: AlignmentDirectional.centerStart,
            child: btn(Icons.open_in_new_rounded, Neon.green, () => openTaskFile(context, s, t), tr('باز کردن'), ValueKey('open-${t.id}')));
      default:
        return const Align(
            alignment: AlignmentDirectional.centerStart,
            child: SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2)));
    }
  }
}
