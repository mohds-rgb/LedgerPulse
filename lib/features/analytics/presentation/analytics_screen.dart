import 'package:flutter/material.dart';
import '../../../core/localization/ledger_text.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';

import '../../../core/database/app_database.dart';
import '../../../core/money/money_format.dart';
import '../../../core/providers/database_provider.dart';
import '../data/analytics_repository.dart';
import '../domain/financial_insights.dart';

class AnalyticsScreen extends ConsumerStatefulWidget {
  const AnalyticsScreen({super.key});
  @override
  ConsumerState<AnalyticsScreen> createState() => _AnalyticsScreenState();
}

class _AnalyticsScreenState extends ConsumerState<AnalyticsScreen> {
  Future<({List<CurrencyInsights> insights, List<LedgerCurrency> currencies})>? _future;
  String? _selectedCurrency;
  double _reduction = 30;

  Future<({List<CurrencyInsights> insights, List<LedgerCurrency> currencies})> _load(AppDatabase db) async {
    final insights = await AnalyticsRepository(db).load();
    final currencies = await db.listCurrencies();
    return (insights: insights, currencies: currencies);
  }

  @override
  Widget build(BuildContext context) {
    final db = ref.watch(databaseProvider);
    _future ??= _load(db);
    return Scaffold(
      appBar: AppBar(
        title: Text(ledgerText(context, en: 'Insights & Survival Mode', ar: 'الرؤى ووضع الطوارئ')),
        actions: [
          IconButton(
            tooltip: ledgerText(context, en: 'Refresh insights', ar: 'تحديث الرؤى'),
            onPressed: () => setState(() => _future = _load(db)),
            icon: const Icon(Icons.refresh_rounded),
          ),
        ],
      ),
      body: FutureBuilder<({List<CurrencyInsights> insights, List<LedgerCurrency> currencies})>(
        future: _future,
        builder: (context, snapshot) {
          if (snapshot.hasError) return Center(child: Text(ledgerText(context, en: 'Could not load financial insights. Refresh and try again.', ar: 'تعذر تحميل الرؤى المالية. حدّث الصفحة وحاول مجدداً.')));
          if (!snapshot.hasData) return const Center(child: CircularProgressIndicator());
          final data = snapshot.data!;
          if (data.insights.isEmpty) return const _EmptyInsights();
          final code = data.insights.any((x) => x.currencyCode == _selectedCurrency)
              ? _selectedCurrency! : data.insights.first.currencyCode;
          final insight = data.insights.firstWhere((x) => x.currencyCode == code);
          final matchingCurrencies = data.currencies.where((x) => x.code == code).toList();
          final scale = matchingCurrencies.isEmpty ? 2 : matchingCurrencies.first.minorUnitScale;
          return ListView(
            padding: const EdgeInsets.fromLTRB(16, 12, 16, 32),
            children: [
              if (data.insights.length > 1) ...[
                DropdownButtonFormField<String>(
                  value: code,
                  decoration: InputDecoration(labelText: ledgerText(context, en: 'Currency', ar: 'العملة')),
                  items: data.insights.map((x) => DropdownMenuItem(value: x.currencyCode, child: Text(x.currencyCode))).toList(),
                  onChanged: (value) => setState(() => _selectedCurrency = value),
                ),
                const SizedBox(height: 14),
              ],
              _BalanceCard(insight: insight, scale: scale),
              const SizedBox(height: 14),
              _Panel(
                title: ledgerText(context, en: 'This month', ar: 'هذا الشهر'),
                subtitle: DateFormat.yMMMM().format(DateTime.now()),
                child: Row(children: [
                  Expanded(child: _Metric(label: ledgerText(context, en: 'Income', ar: 'الدخل'), value: _money(insight.currentMonthIncomeMinor, code, scale), color: Colors.green.shade700)),
                  const SizedBox(width: 12),
                  Expanded(child: _Metric(label: ledgerText(context, en: 'Expenses', ar: 'المصروفات'), value: _money(insight.currentMonthExpenseMinor, code, scale), color: Theme.of(context).colorScheme.error)),
                ]),
              ),
              const SizedBox(height: 14),
              _Panel(
                title: ledgerText(context, en: 'Cash flow trend', ar: 'اتجاه التدفق النقدي'),
                subtitle: ledgerText(context, en: 'Last ${insight.lookbackMonths} calendar months · transfers excluded', ar: 'آخر ${insight.lookbackMonths} أشهر تقويمية · التحويلات مستثناة'),
                child: _MonthlyFlows(insight: insight, scale: scale),
              ),
              const SizedBox(height: 14),
              _Panel(
                title: ledgerText(context, en: 'Spending by category', ar: 'الإنفاق حسب الفئة'),
                subtitle: ledgerText(context, en: 'Current month · expenses only', ar: 'الشهر الحالي · المصروفات فقط'),
                child: _Categories(insight: insight, scale: scale),
              ),
              const SizedBox(height: 14),
              _SurvivalCard(
                insight: insight, scale: scale, reduction: _reduction.round(),
                onChanged: (value) => setState(() => _reduction = value),
              ),
              const SizedBox(height: 12),
              Text(ledgerText(context, en: 'Estimates use only transactions recorded in this ledger. Survival Mode uses the last three calendar months and assumes the same essential spending continues. It is a planning aid, not a guarantee, and does not include bills that have not been recorded.', ar: 'تعتمد التقديرات على المعاملات المسجلة في هذا السجل فقط. يستخدم وضع الطوارئ الأشهر التقويمية الثلاثة الأخيرة ويفترض استمرار الإنفاق الأساسي بالمعدل نفسه. هذه أداة للتخطيط وليست ضماناً، ولا تشمل الفواتير غير المسجلة.'), style: const TextStyle(fontSize: 12, color: Colors.black54)),
            ],
          );
        },
      ),
    );
  }
}

String _money(int amount, String code, int scale) =>
    formatMinorAmount(amount, currencyCode: code, decimalDigits: scale);

int _percentOf(int value, int maximum) {
  if (maximum <= 0 || value <= 0) return 0;
  return (BigInt.from(value) * BigInt.from(100) ~/ BigInt.from(maximum))
      .clamp(0, 100)
      .toInt();
}

class _BalanceCard extends StatelessWidget {
  const _BalanceCard({required this.insight, required this.scale});
  final CurrencyInsights insight;
  final int scale;
  @override
  Widget build(BuildContext context) {
    final level = insight.resilienceLevel;
    final label = switch (level) {
      'critical' => ledgerText(context, en: 'Below one month of essential spending', ar: 'أقل من شهر واحد من الإنفاق الأساسي'),
      'caution' => ledgerText(context, en: 'Less than three months of essential spending', ar: 'أقل من ثلاثة أشهر من الإنفاق الأساسي'),
      'stable' => ledgerText(context, en: 'At least three months of essential spending', ar: 'ثلاثة أشهر على الأقل من الإنفاق الأساسي'),
      _ => ledgerText(context, en: 'Not enough essential-spending history yet', ar: 'لا تتوفر بيانات كافية عن الإنفاق الأساسي بعد'),
    };
    final color = switch (level) {
      'critical' => Theme.of(context).colorScheme.error,
      'caution' => Colors.orange.shade800,
      'stable' => Colors.green.shade700,
      _ => Theme.of(context).colorScheme.onSurfaceVariant,
    };
    return Card(
      elevation: 0,
      child: Padding(
        padding: const EdgeInsets.all(18),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text(ledgerText(context, en: 'Available account balance', ar: 'الرصيد المتاح في الحسابات')),
          const SizedBox(height: 6),
          Text(_money(insight.availableBalanceMinor, insight.currencyCode, scale),
            style: Theme.of(context).textTheme.headlineMedium?.copyWith(fontWeight: FontWeight.w800)),
          const SizedBox(height: 12),
          Row(children: [
            Icon(Icons.shield_outlined, color: color, size: 19),
            const SizedBox(width: 8),
            Expanded(child: Text(label, style: TextStyle(color: color, fontWeight: FontWeight.w600))),
          ]),
        ]),
      ),
    );
  }
}

class _Panel extends StatelessWidget {
  const _Panel({required this.title, required this.subtitle, required this.child});
  final String title;
  final String subtitle;
  final Widget child;
  @override
  Widget build(BuildContext context) => Card(
    elevation: 0,
    child: Padding(
      padding: const EdgeInsets.all(16),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Text(title, style: Theme.of(context).textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w700)),
        const SizedBox(height: 3),
        Text(subtitle, style: Theme.of(context).textTheme.bodySmall),
        const SizedBox(height: 16),
        child,
      ]),
    ),
  );
}

class _Metric extends StatelessWidget {
  const _Metric({required this.label, required this.value, required this.color});
  final String label;
  final String value;
  final Color color;
  @override
  Widget build(BuildContext context) => Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
    Row(children: [Icon(Icons.circle, size: 9, color: color), const SizedBox(width: 7), Text(label, style: Theme.of(context).textTheme.bodySmall)]),
    const SizedBox(height: 5),
    Text(value, style: const TextStyle(fontWeight: FontWeight.w700)),
  ]);
}

class _MonthlyFlows extends StatelessWidget {
  const _MonthlyFlows({required this.insight, required this.scale});
  final CurrencyInsights insight;
  final int scale;
  @override
  Widget build(BuildContext context) {
    final maxValue = insight.monthlyFlows.fold<int>(0, (max, row) {
      final value = row.incomeMinor > row.expenseMinor ? row.incomeMinor : row.expenseMinor;
      return value > max ? value : max;
    });
    if (maxValue == 0) return Text(ledgerText(context, en: 'No income or expense records in this period.', ar: 'لا توجد سجلات دخل أو مصروفات خلال هذه الفترة.'));
    return Column(children: insight.monthlyFlows.map((row) => Padding(
      padding: const EdgeInsets.only(bottom: 12),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Row(children: [
          SizedBox(width: 44, child: Text(DateFormat.MMM().format(row.month))),
          Expanded(child: Column(children: [
            LinearProgressIndicator(
              value: (row.incomeMinor / maxValue).clamp(0, 1).toDouble(),
              minHeight: 6,
              color: Colors.green.shade700,
              semanticsLabel: ledgerText(context, en: 'Income for ${DateFormat.yMMMM().format(row.month)} relative to the period maximum', ar: 'دخل ${DateFormat.yMMMM().format(row.month)} مقارنة بأعلى قيمة في الفترة'),
              semanticsValue: '${_percentOf(row.incomeMinor, maxValue)}%',
            ),
            const SizedBox(height: 4),
            LinearProgressIndicator(
              value: (row.expenseMinor / maxValue).clamp(0, 1).toDouble(),
              minHeight: 6,
              color: Theme.of(context).colorScheme.error,
              semanticsLabel: ledgerText(context, en: 'Expenses for ${DateFormat.yMMMM().format(row.month)} relative to the period maximum', ar: 'مصروفات ${DateFormat.yMMMM().format(row.month)} مقارنة بأعلى قيمة في الفترة'),
              semanticsValue: '${_percentOf(row.expenseMinor, maxValue)}%',
            ),
          ])),
        ]),
        const SizedBox(height: 4),
        Padding(
          padding: const EdgeInsetsDirectional.only(start: 44),
          child: Text(ledgerText(context, en: 'In ', ar: 'داخل: ') + _money(row.incomeMinor, insight.currencyCode, scale) + ledgerText(context, en: ' · Out ', ar: ' · خارج: ') + _money(row.expenseMinor, insight.currencyCode, scale),
            style: Theme.of(context).textTheme.bodySmall),
        ),
      ]),
    )).toList());
  }
}

class _Categories extends StatelessWidget {
  const _Categories({required this.insight, required this.scale});
  final CurrencyInsights insight;
  final int scale;
  @override
  Widget build(BuildContext context) {
    final rows = insight.currentMonthCategories.take(6).toList();
    if (rows.isEmpty) return Text(ledgerText(context, en: 'No expense records this month.', ar: 'لا توجد سجلات مصروفات هذا الشهر.'));
    final maximum = rows.first.amountMinor;
    return Column(children: rows.map((row) => Padding(
      padding: const EdgeInsets.only(bottom: 12),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Row(children: [
          Expanded(child: Text(row.category, maxLines: 1, overflow: TextOverflow.ellipsis)),
          Text(_money(row.amountMinor, insight.currencyCode, scale), style: const TextStyle(fontWeight: FontWeight.w600)),
        ]),
        const SizedBox(height: 5),
        LinearProgressIndicator(
          value: (row.amountMinor / maximum).clamp(0, 1).toDouble(),
          minHeight: 6,
          semanticsLabel: ledgerText(context, en: 'Spending share for ${row.category}', ar: 'نسبة الإنفاق لفئة ${row.category}'),
          semanticsValue: '${_percentOf(row.amountMinor, maximum)}%',
        ),
      ]),
    )).toList());
  }
}

class _SurvivalCard extends StatelessWidget {
  const _SurvivalCard({required this.insight, required this.scale, required this.reduction, required this.onChanged});
  final CurrencyInsights insight;
  final int scale;
  final int reduction;
  final ValueChanged<double> onChanged;
  String _runway(BuildContext context, double? months) {
    if (months == null) return ledgerText(context, en: 'Not available', ar: 'غير متاح');
    if (months >= 120) return ledgerText(context, en: 'More than 120 months', ar: 'أكثر من 120 شهراً');
    return ledgerText(context, en: '${months.toStringAsFixed(1)} months', ar: '${months.toStringAsFixed(1)} أشهر');
  }
  @override
  Widget build(BuildContext context) {
    final essentialRunway = insight.essentialOnlyRunwayMonths;
    final scenarioRunway = insight.runwayMonths(discretionaryReductionPercent: reduction);
    final reducedDiscretionary =
        (BigInt.from(insight.averageDiscretionaryMonthlyMinor) *
                BigInt.from(100 - reduction) ~/ BigInt.from(100))
            .toInt();
    final projectedSpend = insight.averageEssentialMonthlyMinor + reducedDiscretionary;
    return Card(
      elevation: 0,
      color: Theme.of(context).colorScheme.secondaryContainer.withValues(alpha: .45),
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Row(children: [const Icon(Icons.health_and_safety_outlined), const SizedBox(width: 8), Text(ledgerText(context, en: 'Survival Mode', ar: 'وضع الطوارئ'), style: Theme.of(context).textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w700))]),
          const SizedBox(height: 8),
          Text(ledgerText(context, en: 'Explore how long your available funds may last under a reduced-spending scenario.', ar: 'استكشف المدة المحتملة لصمود أموالك المتاحة عند خفض الإنفاق.')),
          const SizedBox(height: 14),
          _RunwayRow(label: ledgerText(context, en: 'Essential spending / month', ar: 'الإنفاق الأساسي / شهرياً'), value: _money(insight.averageEssentialMonthlyMinor, insight.currencyCode, scale)),
          _RunwayRow(label: ledgerText(context, en: 'Discretionary / month', ar: 'الإنفاق غير الأساسي / شهرياً'), value: _money(insight.averageDiscretionaryMonthlyMinor, insight.currencyCode, scale)),
          _RunwayRow(label: ledgerText(context, en: 'Essential-only runway', ar: 'مدة الصمود بالإنفاق الأساسي فقط'), value: _runway(context, essentialRunway)),
          const Divider(height: 24),
          Text(ledgerText(context, en: 'Reduce discretionary spending by $reduction%', ar: 'خفض الإنفاق غير الأساسي بنسبة $reduction%')),
          Slider(
            value: reduction.toDouble(),
            min: 0,
            max: 100,
            divisions: 20,
            label: '$reduction%',
            semanticFormatterCallback: (value) => ledgerText(
              context,
              en: 'Reduce discretionary spending by ${value.round()} percent',
              ar: 'خفض الإنفاق غير الأساسي بنسبة ${value.round()} بالمئة',
            ),
            onChanged: onChanged,
          ),
          _RunwayRow(label: ledgerText(context, en: 'Projected monthly spending', ar: 'الإنفاق الشهري المتوقع'), value: _money(projectedSpend, insight.currencyCode, scale)),
          _RunwayRow(label: ledgerText(context, en: 'Estimated runway at this setting', ar: 'مدة الصمود المقدّرة وفق هذا الإعداد'), value: _runway(context, scenarioRunway), emphasize: true),
          const SizedBox(height: 8),
          Text(ledgerText(context, en: 'This scenario does not change transactions, account balances, or budgets.', ar: 'هذا السيناريو لا يغيّر المعاملات أو أرصدة الحسابات أو الميزانيات.'), style: Theme.of(context).textTheme.bodySmall),
        ]),
      ),
    );
  }
}

class _RunwayRow extends StatelessWidget {
  const _RunwayRow({required this.label, required this.value, this.emphasize = false});
  final String label;
  final String value;
  final bool emphasize;
  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.symmetric(vertical: 4),
    child: Row(children: [
      Expanded(child: Text(label, style: TextStyle(fontWeight: emphasize ? FontWeight.w700 : FontWeight.normal))),
      const SizedBox(width: 8),
      Text(value, textAlign: TextAlign.end, style: TextStyle(fontWeight: emphasize ? FontWeight.w800 : FontWeight.w600)),
    ]),
  );
}

class _EmptyInsights extends StatelessWidget {
  const _EmptyInsights();
  @override
  Widget build(BuildContext context) => Center(
    child: Padding(
      padding: const EdgeInsets.all(32),
      child: Column(mainAxisSize: MainAxisSize.min, children: [
        const Icon(Icons.query_stats_rounded, size: 56),
        const SizedBox(height: 16),
        Text(ledgerText(context, en: 'Your insights will appear here', ar: 'ستظهر رؤاك المالية هنا'), style: Theme.of(context).textTheme.titleLarge),
        const SizedBox(height: 8),
        Text(ledgerText(context, en: 'Add an account and record income or expenses to see cash flow, spending patterns, and a Survival Mode estimate.', ar: 'أضف حساباً وسجّل الدخل أو المصروفات للاطلاع على التدفق النقدي وأنماط الإنفاق وتقدير وضع الطوارئ.'), textAlign: TextAlign.center),
      ]),
    ),
  );
}
