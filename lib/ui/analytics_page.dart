import 'package:material_ui/material_ui.dart';

import '../core/analytics.dart';
import '../core/fmt.dart';
import '../services.dart';
import 'home.dart';
import 'theme.dart';
import '../l10n/l10n.dart';

class AnalyticsPage extends StatelessWidget {
  final Services services;
  const AnalyticsPage({super.key, required this.services});

  @override
  Widget build(BuildContext context) => ManagerBuilder(
        manager: services.manager,
        builder: (context) {
          final p = context.pal;
          final st = services.manager.stats();
          final recent = services.manager.history.reversed.take(30).toList();
          Widget tile(String label, String value, IconData icon, Color c) => Expanded(
                child: Container(
                  padding: const EdgeInsets.all(12),
                  decoration: BoxDecoration(color: p.card, borderRadius: BorderRadius.circular(18), border: Border.all(color: p.line)),
                  child: Row(children: [
                    NeonTile(icon, c, size: 38),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                        FittedBox(
                            fit: BoxFit.scaleDown,
                            alignment: AlignmentDirectional.centerStart,
                            child: Text(value, style: TextStyle(fontWeight: FontWeight.w800, fontSize: 16, color: p.text))),
                        Text(label, style: TextStyle(fontSize: 11.5, color: p.muted)),
                      ]),
                    ),
                  ]),
                ),
              );
          return ListView(padding: const EdgeInsets.fromLTRB(14, 6, 14, 40), children: [
            Row(children: [
              tile(tr('حجم کل دانلود'), sz(st.totalBytes), Icons.cloud_done_rounded, Neon.cyan),
              const SizedBox(width: 10),
              tile(tr('درصد موفقیت'), '${fa((st.successRate * 100).toStringAsFixed(0))}$pct', Icons.verified_rounded, Neon.green),
            ]),
            const SizedBox(height: 10),
            Row(children: [
              tile(tr('میانگین سرعت'), sp(st.avgSpeed), Icons.speed_rounded, Neon.purple),
              const SizedBox(width: 10),
              tile(tr('بیشینه‌ی سرعت'), sp(st.peakSpeed), Icons.bolt_rounded, Neon.orange),
            ]),
            const SizedBox(height: 10),
            Row(children: [
              tile(tr('تعداد دانلود'), fa(st.count), Icons.download_done_rounded, Neon.pink),
              const SizedBox(width: 10),
              tile(tr('پرکارترین ساعت'), st.count == 0 ? '-' : fa('${st.busiestHour}:00'), Icons.schedule_rounded, Neon.yellow),
            ]),
            SectionTitle(tr('نمودار ماهانه (حجم دانلود)')),
            _ChartCard(child: _BarChart(values: st.monthlyBytes, labels: [for (final m in st.months) _monthLabel(m)], color: Neon.cyan, fmt: sz)),
            SectionTitle(tr('توزیع ساعتی دانلودها')),
            _ChartCard(
                child: _BarChart(
                    values: st.hourly, labels: [for (var h = 0; h < 24; h++) h % 3 == 0 ? fa(h) : ''], color: Neon.purple, fmt: (v) => fa(v))),
            SectionTitle(tr('تاریخچه‌ی اخیر')),
            if (recent.isEmpty) Text(tr('هنوز دانلودی ثبت نشده.'), style: TextStyle(color: p.muted)),
            for (final e in recent)
              ListTile(
                contentPadding: EdgeInsets.zero,
                dense: true,
                leading: Icon(e.success ? Icons.check_circle_rounded : Icons.cancel_rounded, color: e.success ? Neon.green : Neon.red),
                title: Text(e.name, maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(color: p.text)),
                subtitle: Text(fa('${sz(e.bytes)} · ${sp(e.avgSpeed)} · ${jalaliStr(e.endedAt)}'),
                    style: TextStyle(color: p.muted, fontSize: 11.5)),
              ),
            if (recent.isNotEmpty)
              Align(
                alignment: AlignmentDirectional.centerStart,
                child: TextButton.icon(
                    onPressed: services.manager.clearHistory, icon: const Icon(Icons.delete_sweep_rounded), label: Text(tr('پاک کردن تاریخچه'))),
              ),
          ]);
        },
      );

  static String _monthLabel(DateTime m) {
    final (_, jm, _) = toJalali(DateTime(m.year, m.month, 15));
    return fa(jm);
  }
}

class _ChartCard extends StatelessWidget {
  final Widget child;
  const _ChartCard({required this.child});
  @override
  Widget build(BuildContext context) => Container(
        height: 170,
        padding: const EdgeInsets.fromLTRB(10, 14, 10, 6),
        decoration: BoxDecoration(color: context.pal.card, borderRadius: BorderRadius.circular(18), border: Border.all(color: context.pal.line)),
        child: child,
      );
}

class _BarChart extends StatelessWidget {
  final List<int> values;
  final List<String> labels;
  final Color color;
  final String Function(int) fmt;
  const _BarChart({required this.values, required this.labels, required this.color, required this.fmt});
  @override
  Widget build(BuildContext context) {
    final mx = values.fold<int>(0, (a, b) => b > a ? b : a);
    final p = context.pal;
    return Directionality(
      textDirection: TextDirection.ltr, // time flows left -> right
      child: Row(crossAxisAlignment: CrossAxisAlignment.end, children: [
        for (var i = 0; i < values.length; i++)
          Expanded(
            child: Tooltip(
              message: fmt(values[i]),
              child: Column(mainAxisAlignment: MainAxisAlignment.end, children: [
                Flexible(
                  child: FractionallySizedBox(
                    heightFactor: mx == 0 ? 0.02 : (values[i] / mx).clamp(0.02, 1.0),
                    child: Container(
                      margin: EdgeInsets.symmetric(horizontal: values.length > 12 ? 1.5 : 4),
                      decoration: BoxDecoration(
                        borderRadius: BorderRadius.circular(5),
                        gradient: LinearGradient(begin: Alignment.bottomCenter, end: Alignment.topCenter, colors: [color.withValues(alpha: .35), color]),
                        boxShadow: values[i] > 0 ? [BoxShadow(color: color.withValues(alpha: .35), blurRadius: 6)] : null,
                      ),
                    ),
                  ),
                ),
                const SizedBox(height: 4),
                SizedBox(height: 16, child: Text(labels[i], style: TextStyle(fontSize: 9.5, color: p.muted), maxLines: 1, overflow: TextOverflow.clip)),
              ]),
            ),
          ),
      ]),
    );
  }
}

// keep the analytics import used for type references in docs
typedef StatsAlias = Stats;
