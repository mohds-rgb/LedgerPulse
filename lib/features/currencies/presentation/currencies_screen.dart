import 'package:flutter/material.dart';
import '../../../core/localization/ledger_text.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/database/app_database.dart';
import '../../../core/providers/database_provider.dart';

class CurrenciesScreen extends ConsumerWidget {
  const CurrenciesScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final database = ref.watch(databaseProvider);
    return Scaffold(
      appBar: AppBar(
        title: Text(ledgerText(context, en: 'Currencies & exchange rates', ar: 'العملات وأسعار الصرف')),
        actions: [
          IconButton(
            tooltip: ledgerText(context, en: 'Add manual exchange rate', ar: 'إضافة سعر صرف يدوي'),
            onPressed: () => _addRate(context, ref),
            icon: const Icon(Icons.add_chart),
          ),
        ],
      ),
      body: FutureBuilder<List<LedgerCurrency>>(
        future: database.listCurrencies(activeOnly: false),
        builder: (context, currencySnapshot) {
          if (currencySnapshot.hasError) {
            return Center(child: Text(ledgerText(context, en: 'Could not load currencies.', ar: 'تعذر تحميل العملات.')));
          }
          if (!currencySnapshot.hasData) {
            return const Center(child: CircularProgressIndicator());
          }
          final currencies = currencySnapshot.data!;
          return ListView(
            padding: const EdgeInsets.all(16),
            children: [
              Text(ledgerText(context, en: 'Available currencies', ar: 'العملات المتاحة'),
                  style: Theme.of(context).textTheme.titleMedium),
              const SizedBox(height: 8),
              ...currencies.map((currency) => Card(
                elevation: 0,
                child: ListTile(
                  leading: CircleAvatar(
                    child: Text(currency.code.substring(0, 1)),
                  ),
                  title: Text('${currency.code} · ${currency.localizedName}'),
                  subtitle: Text(
                    '${currency.name} · ' + ledgerText(context, en: 'Symbol: ', ar: 'الرمز: ') + '${currency.symbol} · ' +
                    ledgerText(context, en: '${currency.minorUnitScale} decimal places', ar: '${currency.minorUnitScale} منازل عشرية'),
                  ),
                  trailing: Text(ledgerKnownText(context, currency.isActive ? 'Active' : 'Inactive')),
                ),
              )),
              const SizedBox(height: 20),
              Text(ledgerText(context, en: 'Manual exchange-rate history', ar: 'سجل أسعار الصرف اليدوية'),
                  style: Theme.of(context).textTheme.titleMedium),
              const SizedBox(height: 8),
              FutureBuilder<List<ManualExchangeRate>>(
                future: database.listManualExchangeRates(),
                builder: (context, rateSnapshot) {
                  if (rateSnapshot.hasError) {
                    return Text(ledgerText(context, en: 'Could not load exchange rates.', ar: 'تعذر تحميل أسعار الصرف.'));
                  }
                  if (!rateSnapshot.hasData) {
                    return const LinearProgressIndicator();
                  }
                  final rates = rateSnapshot.data!;
                  if (rates.isEmpty) {
                    return Card(
                      elevation: 0,
                      child: Padding(
                        padding: const EdgeInsets.all(18),
                        child: Text(
                          ledgerText(context, en: 'No rates have been entered. Add a manual rate with its source and effective date. No current rate is assumed.', ar: 'لم تُدخل أي أسعار بعد. أضف سعراً يدوياً مع مصدره وتاريخ سريانه. لا يفترض التطبيق وجود سعر حالي.'),
                        ),
                      ),
                    );
                  }
                  return Column(
                    children: rates.map((rate) => Card(
                      elevation: 0,
                      child: ListTile(
                        leading: const Icon(Icons.currency_exchange),
                        title: Text(
                          '1 ${rate.baseCurrencyCode} = '
                          '${rate.numerator}/${rate.denominator} ${rate.quoteCurrencyCode}',
                        ),
                        subtitle: Text(
                          ledgerText(context, en: 'Source: ', ar: 'المصدر: ') + '${rate.source}\n' +
                          ledgerText(context, en: 'Effective: ', ar: 'ساري من: ') + DateTime.fromMillisecondsSinceEpoch(rate.effectiveAt).toLocal().toString(),
                        ),
                        isThreeLine: true,
                      ),
                    )).toList(),
                  );
                },
              ),
              const SizedBox(height: 16),
              Text(ledgerText(context, en: 'Rates are entered manually and kept as exact fractions. Adding a rate does not change existing transactions or balances.', ar: 'تُدخل الأسعار يدوياً وتُحفظ ككسور دقيقة. إضافة سعر جديد لا تغيّر المعاملات أو الأرصدة الموجودة.'), style: const TextStyle(fontSize: 12)),
            ],
          );
        },
      ),
      floatingActionButton: FloatingActionButton.extended(
        onPressed: () => _addRate(context, ref),
        icon: const Icon(Icons.add),
        label: Text(ledgerText(context, en: 'Add rate', ar: 'إضافة سعر')),
      ),
    );
  }
}

Future<void> _addRate(BuildContext context, WidgetRef ref) async {
  final database = ref.read(databaseProvider);
  final currencies = await database.listCurrencies();
  if (currencies.length < 2 || !context.mounted) return;
  final numerator = TextEditingController(text: '1');
  final denominator = TextEditingController(text: '1');
  final source = TextEditingController();
  final formKey = GlobalKey<FormState>();
  var baseCode = currencies.first.code;
  var quoteCode = currencies.firstWhere(
    (c) => c.code != baseCode,
  ).code;
  var effectiveAt = DateTime.now();

  final saved = await showDialog<bool>(
    context: context,
    builder: (dialogContext) => StatefulBuilder(
      builder: (context, setState) => AlertDialog(
        title: Text(ledgerText(context, en: 'Add manual exchange rate', ar: 'إضافة سعر صرف يدوي')),
        content: Form(
          key: formKey,
          child: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                DropdownButtonFormField<String>(
                  value: baseCode,
                  decoration: InputDecoration(labelText: ledgerText(context, en: 'Base currency', ar: 'عملة الأساس')),
                  items: currencies.map((c) => DropdownMenuItem(
                    value: c.code, child: Text('${c.code} · ${c.localizedName}'),
                  )).toList(),
                  onChanged: (value) {
                    if (value != null) setState(() {
                      baseCode = value;
                      if (quoteCode == baseCode) {
                        quoteCode = currencies.firstWhere((c) => c.code != baseCode).code;
                      }
                    });
                  },
                ),
                const SizedBox(height: 8),
                DropdownButtonFormField<String>(
                  value: quoteCode,
                  decoration: InputDecoration(labelText: ledgerText(context, en: 'Quote currency', ar: 'عملة المقابلة')),
                  items: currencies.where((c) => c.code != baseCode).map((c) =>
                    DropdownMenuItem(value: c.code, child: Text('${c.code} · ${c.localizedName}'))
                  ).toList(),
                  onChanged: (value) {
                    if (value != null) setState(() => quoteCode = value);
                  },
                ),
                const SizedBox(height: 8),
                Row(children: [
                  Expanded(child: TextFormField(
                    controller: numerator,
                    keyboardType: TextInputType.number,
                    decoration: InputDecoration(labelText: ledgerText(context, en: 'Numerator', ar: 'البسط')),
                    validator: (value) => _positiveIntegerValidator(context, value),
                  )),
                  const Padding(
                    padding: EdgeInsets.symmetric(horizontal: 8),
                    child: Text('/'),
                  ),
                  Expanded(child: TextFormField(
                    controller: denominator,
                    keyboardType: TextInputType.number,
                    decoration: InputDecoration(labelText: ledgerText(context, en: 'Denominator', ar: 'المقام')),
                    validator: (value) => _positiveIntegerValidator(context, value),
                  )),
                ]),
                const SizedBox(height: 8),
                TextFormField(
                  controller: source,
                  maxLength: 120,
                  decoration: InputDecoration(
                    labelText: ledgerText(context, en: 'Rate source', ar: 'مصدر السعر'),
                    hintText: ledgerText(context, en: 'e.g. Manually provided reference', ar: 'مثال: مرجع تم توفيره يدوياً'),
                  ),
                  validator: (value) => value == null || value.trim().isEmpty
                      ? ledgerText(context, en: 'Source is required.', ar: 'مصدر السعر مطلوب.') : null,
                ),
                Align(
                  alignment: AlignmentDirectional.centerStart,
                  child: TextButton.icon(
                    onPressed: () async {
                      final picked = await showDatePicker(
                        context: context,
                        initialDate: effectiveAt,
                        firstDate: DateTime(2000),
                        lastDate: DateTime(2100),
                      );
                      if (picked != null) setState(() => effectiveAt = picked);
                    },
                    icon: const Icon(Icons.calendar_today),
                    label: Text(ledgerText(context, en: 'Effective date', ar: 'تاريخ السريان') + ': ${effectiveAt.year}-'
                      '${effectiveAt.month.toString().padLeft(2, '0')}-'
                      '${effectiveAt.day.toString().padLeft(2, '0')}'),
                  ),
                ),
                Text(ledgerText(context, en: 'Meaning: 1 base currency = numerator ÷ denominator quote currency.', ar: 'المعنى: وحدة واحدة من عملة الأساس = البسط ÷ المقام من عملة المقابلة.'), style: const TextStyle(fontSize: 12)),
              ],
            ),
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext, false),
            child: Text(ledgerText(context, en: 'Cancel', ar: 'إلغاء')),
          ),
          FilledButton(
            onPressed: () {
              if (formKey.currentState!.validate()) Navigator.pop(dialogContext, true);
            },
            child: Text(ledgerText(context, en: 'Save rate', ar: 'حفظ السعر')),
          ),
        ],
      ),
    ),
  );

  if (saved == true) {
    try {
      await database.addManualExchangeRate(
        baseCurrencyCode: baseCode,
        quoteCurrencyCode: quoteCode,
        numerator: int.parse(numerator.text),
        denominator: int.parse(denominator.text),
        source: source.text,
        effectiveAt: effectiveAt,
      );
      if (context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(ledgerText(context, en: 'Exchange rate saved.', ar: 'تم حفظ سعر الصرف.'))),
        );
        Navigator.of(context).pushReplacement(
          MaterialPageRoute<void>(
            builder: (_) => const CurrenciesScreen(),
          ),
        );
      }
    } catch (error) {
      if (context.mounted) ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(ledgerText(context, en: 'The operation could not be completed. Please try again.', ar: 'تعذر حفظ سعر الصرف. تحقق من القيم وحاول مجدداً.'))),
      );
    }
  }
  numerator.dispose();
  denominator.dispose();
  source.dispose();
}

String? _positiveIntegerValidator(BuildContext context, String? value) {
  final parsed = int.tryParse(value ?? '');
  return parsed == null || parsed <= 0
      ? ledgerText(context, en: 'Enter a positive integer.', ar: 'أدخل عدداً صحيحاً موجباً.')
      : null;
}
