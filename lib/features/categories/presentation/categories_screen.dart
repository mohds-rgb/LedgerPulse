import 'package:flutter/material.dart';
import '../../../core/localization/ledger_text.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/database/app_database.dart';
import '../../../core/providers/database_provider.dart';

class CategoriesScreen extends ConsumerWidget {
  const CategoriesScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final database = ref.watch(databaseProvider);
    return Scaffold(
      appBar: AppBar(title: Text(ledgerText(context, en: 'Categories', ar: 'الفئات'))),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(16, 12, 16, 100),
        children: [
          Text(
            ledgerText(context, en: 'Expense categories', ar: 'فئات المصروفات'),
            style: Theme.of(context).textTheme.titleMedium,
          ),
          const SizedBox(height: 8),
          StreamBuilder<List<FinancialCategory>>(
            stream: database.watchCategories(kind: 'expense'),
            builder: (context, snapshot) => _CategoryList(
              categories: snapshot.data ?? const [],
              isLoading: !snapshot.hasData && !snapshot.hasError,
              error: snapshot.hasError,
              onArchive: (category) =>
                  _archiveCategory(context, ref, category),
            ),
          ),
          const SizedBox(height: 24),
          Text(
            ledgerText(context, en: 'Income categories', ar: 'فئات الدخل'),
            style: Theme.of(context).textTheme.titleMedium,
          ),
          const SizedBox(height: 8),
          StreamBuilder<List<FinancialCategory>>(
            stream: database.watchCategories(kind: 'income'),
            builder: (context, snapshot) => _CategoryList(
              categories: snapshot.data ?? const [],
              isLoading: !snapshot.hasData && !snapshot.hasError,
              error: snapshot.hasError,
              onArchive: (category) =>
                  _archiveCategory(context, ref, category),
            ),
          ),
          const SizedBox(height: 16),
          Text(ledgerText(context, en: 'Built-in categories are available when recording entries. Custom categories created here are saved locally on this device.', ar: 'تتوفر الفئات المدمجة عند تسجيل القيود. تُحفظ الفئات المخصصة التي تنشئها هنا محلياً على هذا الجهاز.')),
        ],
      ),
      floatingActionButton: FloatingActionButton.extended(
        onPressed: () => _showCreateCategory(context, ref),
        icon: const Icon(Icons.add),
        label: Text(ledgerText(context, en: 'Add category', ar: 'إضافة فئة')),
      ),
    );
  }
}

class _CategoryList extends StatelessWidget {
  const _CategoryList({
    required this.categories,
    required this.isLoading,
    required this.error,
    required this.onArchive,
  });

  final List<FinancialCategory> categories;
  final bool isLoading;
  final bool error;
  final ValueChanged<FinancialCategory> onArchive;

  @override
  Widget build(BuildContext context) {
    if (error) {
      return Card(
        elevation: 0,
        child: ListTile(title: Text(ledgerText(context, en: 'Could not load categories.', ar: 'تعذر تحميل الفئات.'))),
      );
    }
    if (isLoading) {
      return const Padding(
        padding: EdgeInsets.all(16),
        child: Center(child: CircularProgressIndicator()),
      );
    }
    if (categories.isEmpty) {
      return Card(
        elevation: 0,
        child: ListTile(
          leading: const Icon(Icons.label_outline),
          title: Text(ledgerText(context, en: 'No custom categories', ar: 'لا توجد فئات مخصصة')),
        ),
      );
    }
    return Card(
      elevation: 0,
      child: Column(
        children: [
          for (var index = 0; index < categories.length; index++) ...[
            if (index > 0) const Divider(height: 1),
            ListTile(
              leading: const Icon(Icons.label_outline),
              title: Text(categories[index].name),
              subtitle: Text(
                ledgerText(context, en: categories[index].necessityType == 'essential' ? 'Essential' : categories[index].necessityType == 'discretionary' ? 'Discretionary' : 'Not applicable', ar: categories[index].necessityType == 'essential' ? 'أساسي' : categories[index].necessityType == 'discretionary' ? 'غير أساسي' : 'لا ينطبق'),
              ),
              trailing: IconButton(
                tooltip: ledgerText(context, en: 'Archive category', ar: 'أرشفة الفئة'),
                icon: const Icon(Icons.archive_outlined),
                onPressed: () => onArchive(categories[index]),
              ),
            ),
          ],
        ],
      ),
    );
  }
}

Future<void> _showCreateCategory(BuildContext context, WidgetRef ref) async {
  final nameController = TextEditingController();
  final formKey = GlobalKey<FormState>();
  var kind = 'expense';
  var necessityType = 'essential';

  final created = await showDialog<bool>(
    context: context,
    builder: (dialogContext) => StatefulBuilder(
      builder: (context, setDialogState) => AlertDialog(
        title: Text(ledgerText(context, en: 'Create category', ar: 'إنشاء فئة')),
        content: Form(
          key: formKey,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              TextFormField(
                controller: nameController,
                maxLength: 80,
                autofocus: true,
                decoration: InputDecoration(labelText: ledgerText(context, en: 'Category name', ar: 'اسم الفئة')),
                validator: (value) => value == null || value.trim().isEmpty
                    ? ledgerText(context, en: 'Category name is required.', ar: 'اسم الفئة مطلوب.')
                    : null,
              ),
              const SizedBox(height: 12),
              DropdownButtonFormField<String>(
                value: kind,
                decoration: InputDecoration(labelText: ledgerText(context, en: 'Category type', ar: 'نوع الفئة')),
                items: [
                  DropdownMenuItem(
                    value: 'expense',
                    child: Text(ledgerText(context, en: 'Expense', ar: 'مصروف')),
                  ),
                  DropdownMenuItem(
                    value: 'income',
                    child: Text(ledgerText(context, en: 'Income', ar: 'دخل')),
                  ),
                ],
                onChanged: (value) {
                  if (value != null) {
                    setDialogState(() {
                      kind = value;
                      necessityType =
                          value == 'income' ? 'not_applicable' : 'essential';
                    });
                  }
                },
              ),
              if (kind == 'expense') ...[
                const SizedBox(height: 12),
                DropdownButtonFormField<String>(
                  value: necessityType,
                  decoration:
                      InputDecoration(labelText: ledgerText(context, en: 'Spending classification', ar: 'تصنيف الإنفاق')),
                  items: [
                    DropdownMenuItem(
                      value: 'essential',
                      child: Text(ledgerText(context, en: 'Essential', ar: 'أساسي')),
                    ),
                    DropdownMenuItem(
                      value: 'discretionary',
                      child: Text(ledgerText(context, en: 'Discretionary', ar: 'غير أساسي')),
                    ),
                  ],
                  onChanged: (value) {
                    if (value != null) {
                      setDialogState(() => necessityType = value);
                    }
                  },
                ),
              ],
            ],
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext, false),
            child: Text(ledgerText(context, en: 'Cancel', ar: 'إلغاء')),
          ),
          FilledButton(
            onPressed: () {
              if (formKey.currentState!.validate()) {
                Navigator.pop(dialogContext, true);
              }
            },
            child: Text(ledgerText(context, en: 'Create', ar: 'إنشاء')),
          ),
        ],
      ),
    ),
  );

  if (created == true) {
    try {
      await ref.read(databaseProvider).createCategory(
            name: nameController.text,
            kind: kind,
            necessityType:
                kind == 'income' ? 'not_applicable' : necessityType,
          );
      if (context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(ledgerText(context, en: 'Category created.', ar: 'تم إنشاء الفئة.'))),
        );
      }
    } catch (error) {
      if (context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(ledgerText(context, en: 'The operation could not be completed. Please try again.', ar: 'تعذر إنشاء الفئة. حاول مجدداً.'))),
        );
      }
    }
  }
  nameController.dispose();
}

Future<void> _archiveCategory(
  BuildContext context,
  WidgetRef ref,
  FinancialCategory category,
) async {
  final confirmed = await showDialog<bool>(
    context: context,
    builder: (dialogContext) => AlertDialog(
      title: Text(ledgerText(context, en: 'Archive category?', ar: 'هل تريد أرشفة الفئة؟')),
      content: Text(
        ledgerText(context, en: '“${category.name}” will no longer appear when recording new entries. Existing transaction history will remain unchanged.', ar: 'لن تظهر الفئة “${category.name}” عند تسجيل قيود جديدة. سيبقى سجل المعاملات الحالية دون تغيير.'),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(dialogContext, false),
          child: Text(ledgerText(context, en: 'Cancel', ar: 'إلغاء')),
        ),
        FilledButton(
          onPressed: () => Navigator.pop(dialogContext, true),
          child: Text(ledgerText(context, en: 'Archive', ar: 'أرشفة')),
        ),
      ],
    ),
  );
  if (confirmed != true) return;
  try {
    await ref.read(databaseProvider).archiveCategory(category.id);
    if (context.mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(ledgerText(context, en: 'Category archived.', ar: 'تمت أرشفة الفئة.'))),
      );
    }
  } catch (error) {
    if (context.mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(ledgerText(context, en: 'The operation could not be completed. Please try again.', ar: 'تعذرت أرشفة الفئة. حاول مجدداً.'))),
      );
    }
  }
}
