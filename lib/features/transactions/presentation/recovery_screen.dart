import 'package:flutter/material.dart';
import '../../../core/localization/ledger_text.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';

import '../../../core/database/app_database.dart';
import '../../../core/money/money_format.dart';
import '../../../core/providers/database_provider.dart';

class RecoveryScreen extends ConsumerWidget {
  const RecoveryScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final database = ref.watch(databaseProvider);
    return Scaffold(
      appBar: AppBar(title: Text(ledgerText(context, en: 'Deleted records', ar: 'السجلات المحذوفة'))),
      body: StreamBuilder<List<LedgerTransaction>>(
        stream: database.watchDeletedTransactions(),
        builder: (context, snapshot) {
          if (snapshot.hasError) {
            return Center(child: Text(ledgerText(context, en: 'Could not load deleted records.', ar: 'تعذر تحميل السجلات المحذوفة.')));
          }
          if (!snapshot.hasData) {
            return const Center(child: CircularProgressIndicator());
          }

          final rows = snapshot.data!;
          final visibleRows = <LedgerTransaction>[];
          final seenTransfers = <String>{};
          for (final row in rows) {
            final transferId = row.transferId;
            if (transferId != null && !seenTransfers.add(transferId)) continue;
            visibleRows.add(row);
          }

          if (visibleRows.isEmpty) {
            return Center(
              child: Padding(
                padding: EdgeInsets.all(32),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(Icons.delete_sweep_outlined, size: 52),
                    SizedBox(height: 12),
                    Text(
                      ledgerText(context, en: 'No deleted records', ar: 'لا توجد سجلات محذوفة'),
                      style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w600),
                    ),
                    SizedBox(height: 8),
                    Text(
                      ledgerText(context, en: 'Transactions you delete are kept here and can be restored.', ar: 'تُحتفظ بالمعاملات التي تحذفها هنا ويمكنك استعادتها.'),
                      textAlign: TextAlign.center,
                    ),
                  ],
                ),
              ),
            );
          }

          return ListView.separated(
            padding: const EdgeInsets.all(16),
            itemCount: visibleRows.length,
            separatorBuilder: (_, __) => const SizedBox(height: 8),
            itemBuilder: (context, index) =>
                _DeletedRecordCard(item: visibleRows[index]),
          );
        },
      ),
    );
  }
}

class _DeletedRecordCard extends ConsumerWidget {
  const _DeletedRecordCard({required this.item});

  final LedgerTransaction item;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final isTransfer = item.transferId != null;
    final date = DateTime.fromMillisecondsSinceEpoch(item.occurredAt);
    return Card(
      elevation: 0,
      child: ListTile(
        leading: CircleAvatar(
          child: Icon(isTransfer ? Icons.swap_horiz_rounded : Icons.restore),
        ),
        title: Text(isTransfer ? ledgerText(context, en: 'Deleted transfer pair', ar: 'طرفا تحويل محذوفان') : item.category),
        subtitle: Text(
          '${DateFormat.yMMMd().format(date)} · ' +
          ledgerText(context, en: isTransfer ? 'Both transfer sides will be restored' : 'Deleted transaction', ar: isTransfer ? 'ستتم استعادة طرفي التحويل' : 'معاملة محذوفة'),
        ),
        trailing: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          crossAxisAlignment: CrossAxisAlignment.end,
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(
              formatMinorAmount(
                item.amountMinor,
                currencyCode: item.currencyCode,
              ),
              style: const TextStyle(fontWeight: FontWeight.w700),
            ),
            TextButton(
              onPressed: () => _restore(context, ref),
              child: Text(ledgerText(context, en: 'Restore', ar: 'استعادة')),
            ),
          ],
        ),
      ),
    );
  }

  Future<void> _restore(BuildContext context, WidgetRef ref) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: Text(ledgerText(context, en: 'Restore record?', ar: 'هل تريد استعادة السجل؟')),
        content: Text(
          item.transferId == null
              ? ledgerText(context, en: 'This transaction will return to the active ledger.', ar: 'ستعود هذه المعاملة إلى السجل النشط.')
              : ledgerText(context, en: 'Both sides of this transfer will return to their accounts.', ar: 'سيعود طرفا هذا التحويل إلى حسابيهما.'),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext, false),
            child: Text(ledgerText(context, en: 'Cancel', ar: 'إلغاء')),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(dialogContext, true),
            child: Text(ledgerText(context, en: 'Restore', ar: 'استعادة')),
          ),
        ],
      ),
    );
    if (confirmed != true || !context.mounted) return;
    try {
      await ref.read(databaseProvider).restoreDeletedTransaction(item.id);
      if (context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(ledgerText(context, en: 'Record restored.', ar: 'تمت استعادة السجل.'))),
        );
      }
    } catch (error) {
      if (context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(ledgerText(context, en: 'The operation could not be completed. Please try again.', ar: 'تعذرت استعادة السجل. حاول مجدداً.'))),
        );
      }
    }
  }
}
