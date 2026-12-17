import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/material.dart';
import '../../../core/localization/ledger_text.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/money/money_format.dart';
import '../../../core/money/money_parser.dart';
import '../../../core/providers/database_provider.dart';
import '../../../firebase/firebase_runtime.dart';
import '../data/group_repository.dart';
import '../domain/group_split_calculator.dart';

class GroupsScreen extends ConsumerWidget {
  const GroupsScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    if (!FirebaseRuntime.initialized) {
      return Scaffold(
        appBar: const _GroupsAppBar(),
        body: _Message(
          title: ledgerKnownText(context, 'Shared groups are not configured'),
          message: ledgerKnownText(context, 'Configure Firebase before creating or joining shared groups. Personal finance data remains local.'),
          icon: Icons.cloud_off_outlined,
        ),
      );
    }
    final user = FirebaseAuth.instance.currentUser;
    if (user == null || !user.emailVerified) {
      return Scaffold(
        appBar: const _GroupsAppBar(),
        body: _Message(
          title: ledgerKnownText(context, 'Verified account required'),
          message: ledgerKnownText(context, 'Sign in and verify your email address to use shared groups.'),
          icon: Icons.verified_user_outlined,
        ),
      );
    }
    final repository = GroupRepository();
    return Scaffold(
      appBar: AppBar(title: Text(ledgerText(context, en: 'Shared groups', ar: 'المجموعات المشتركة')), actions: [IconButton(tooltip: ledgerText(context, en: 'Accept invitation', ar: 'قبول الدعوة'), icon: const Icon(Icons.mark_email_unread_outlined), onPressed: () => _acceptInvitation(context))]),
      body: StreamBuilder<QuerySnapshot<Map<String, dynamic>>>(
        stream: repository.watchMyGroups(),
        builder: (context, snapshot) {
          if (snapshot.hasError) {
            return _Message(
              title: ledgerKnownText(context, 'Groups unavailable'),
              message: ledgerKnownText(context, 'Access was denied or the connection is unavailable.'),
              icon: Icons.lock_outline,
            );
          }
          if (!snapshot.hasData) return const Center(child: CircularProgressIndicator());
          final groups = snapshot.data!.docs;
          if (groups.isEmpty) {
            return _Message(
              title: ledgerKnownText(context, 'No shared groups yet'),
              message: ledgerKnownText(context, 'Create a group, add people manually, or invite verified LedgerPulse accounts.'),
              icon: Icons.groups_2_outlined,
            );
          }
          return ListView.separated(
            padding: const EdgeInsets.all(16),
            itemCount: groups.length,
            separatorBuilder: (_, __) => const SizedBox(height: 8),
            itemBuilder: (context, index) {
              final doc = groups[index];
              final data = doc.data();
              final name = data['name'] as String? ?? ledgerKnownText(context, 'Shared group');
              final code = data['currencyCode'] as String? ?? 'USD';
              return Card(
                elevation: 0,
                child: ListTile(
                  leading: const CircleAvatar(child: Icon(Icons.groups_outlined)),
                  title: Text(name),
                  subtitle: Text(code + ' · ' + ledgerKnownText(context, 'Shared ledger')),
                  trailing: const Icon(Icons.chevron_right),
                  onTap: () => Navigator.of(context).push(MaterialPageRoute<void>(
                    builder: (_) => GroupDetailScreen(
                      groupId: doc.id,
                      groupName: name,
                      currencyCode: code,
                      minorUnitScale: data['minorUnitScale'] as int? ?? 2,
                    ),
                  )),
                ),
              );
            },
          );
        },
      ),
      floatingActionButton: FloatingActionButton.extended(
        onPressed: () => _createGroup(context, ref),
        icon: const Icon(Icons.add),
        label: Text(ledgerText(context, en: 'Create group', ar: 'إنشاء مجموعة')),
      ),
    );
  }
}

class _GroupsAppBar extends StatelessWidget implements PreferredSizeWidget {
  const _GroupsAppBar();
  @override
  Widget build(BuildContext context) => AppBar(title: Text(ledgerText(context, en: 'Shared groups', ar: 'المجموعات المشتركة')));
  @override
  Size get preferredSize => const Size.fromHeight(kToolbarHeight);
}

class _Message extends StatelessWidget {
  const _Message({required this.title, required this.message, required this.icon});
  final String title;
  final String message;
  final IconData icon;
  @override
  Widget build(BuildContext context) => Center(
    child: Padding(
      padding: const EdgeInsets.all(32),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icon, size: 52),
          const SizedBox(height: 16),
          Text(ledgerKnownText(context, title), style: Theme.of(context).textTheme.titleLarge, textAlign: TextAlign.center),
          const SizedBox(height: 8),
          Text(ledgerKnownText(context, message), textAlign: TextAlign.center),
        ],
      ),
    ),
  );
}

Future<void> _acceptInvitation(BuildContext context) async {
  final groupController = TextEditingController();
  final inviteController = TextEditingController();
  final confirmed = await showDialog<bool>(
    context: context,
    builder: (dialogContext) => AlertDialog(
      title: Text(ledgerText(context, en: 'Accept group invitation', ar: 'قبول دعوة المجموعة')),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          TextField(controller: groupController, decoration: InputDecoration(labelText: ledgerText(context, en: 'Group ID', ar: 'معرّف المجموعة'))),
          TextField(controller: inviteController, decoration: InputDecoration(labelText: ledgerText(context, en: 'Invitation ID', ar: 'معرّف الدعوة'))),
        ],
      ),
      actions: [
        TextButton(onPressed: () => Navigator.pop(dialogContext, false), child: Text(ledgerText(context, en: 'Cancel', ar: 'إلغاء'))),
        FilledButton(onPressed: () => Navigator.pop(dialogContext, true), child: Text(ledgerText(context, en: 'Accept', ar: 'قبول'))),
      ],
    ),
  );
  if (confirmed == true) {
    try {
      await GroupRepository().acceptInvitation(
        groupId: groupController.text.trim(),
        invitationId: inviteController.text.trim(),
      );
      if (context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(ledgerText(context, en: 'You joined the group.', ar: 'انضممت إلى المجموعة.'))));
      }
    } catch (error) {
      _showError(context, error);
    }
  }
  groupController.dispose();
  inviteController.dispose();
}

Future<void> _createGroup(BuildContext context, WidgetRef ref) async {
  final currencies = await ref.read(databaseProvider).listCurrencies();
  if (!context.mounted || currencies.isEmpty) return;
  final name = TextEditingController();
  var selected = currencies.firstWhere((item) => item.code == 'USD', orElse: () => currencies.first);
  final confirmed = await showDialog<bool>(
    context: context,
    builder: (dialogContext) => StatefulBuilder(
      builder: (context, setState) => AlertDialog(
        title: Text(ledgerText(context, en: 'Create shared group', ar: 'إنشاء مجموعة مشتركة')),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            TextField(controller: name, autofocus: true, maxLength: 80, onChanged: (_) => setState(() {}), decoration: InputDecoration(labelText: ledgerText(context, en: 'Group name', ar: 'اسم المجموعة'))),
            DropdownButtonFormField<String>(
              value: selected.code,
              decoration: InputDecoration(labelText: ledgerText(context, en: 'Currency', ar: 'العملة')),
              items: currencies.map((item) => DropdownMenuItem(value: item.code, child: Text(item.code + ' · ' + item.localizedName))).toList(),
              onChanged: (value) {
                if (value != null) setState(() => selected = currencies.firstWhere((item) => item.code == value));
              },
            ),
          ],
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(dialogContext, false), child: Text(ledgerText(context, en: 'Cancel', ar: 'إلغاء'))),
          FilledButton(onPressed: name.text.trim().isEmpty ? null : () => Navigator.pop(dialogContext, true), child: Text(ledgerText(context, en: 'Create', ar: 'إنشاء'))),
        ],
      ),
    ),
  );
  if (confirmed == true) {
    try {
      await GroupRepository().createGroup(name: name.text, currencyCode: selected.code, minorUnitScale: selected.minorUnitScale);
    } catch (error) {
      _showError(context, error);
    }
  }
  name.dispose();
}

class GroupDetailScreen extends ConsumerWidget {
  const GroupDetailScreen({
    required this.groupId,
    required this.groupName,
    required this.currencyCode,
    required this.minorUnitScale,
    super.key,
  });
  final String groupId;
  final String groupName;
  final String currencyCode;
  final int minorUnitScale;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final repository = GroupRepository();
    final uid = FirebaseAuth.instance.currentUser!.uid;
    return Scaffold(
      appBar: AppBar(title: Text(groupName)),
      body: StreamBuilder<QuerySnapshot<Map<String, dynamic>>>(
        stream: repository.watchMembers(groupId),
        builder: (context, memberSnapshot) {
          if (memberSnapshot.hasError) return Center(child: Text(ledgerText(context, en: 'Group members are unavailable.', ar: 'أعضاء المجموعة غير متاحين.')));
          if (!memberSnapshot.hasData) return const Center(child: CircularProgressIndicator());
          final members = memberSnapshot.data!.docs;
          final memberMap = <String, Map<String, dynamic>>{};
          for (final doc in members) {
            memberMap[doc.id] = doc.data();
            final linkedId = doc.data()['linkedMemberId'];
            if (linkedId is String) memberMap[linkedId] = doc.data();
          }
          final myRole = memberMap[uid]?['role'];
          final isManager = myRole == 'owner' || myRole == 'admin';
          return ListView(
            padding: const EdgeInsets.all(16),
            children: [
              Card(
                color: Theme.of(context).colorScheme.errorContainer,
                child: Padding(
                  padding: const EdgeInsets.all(14),
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Icon(
                        Icons.warning_amber_rounded,
                        color: Theme.of(context).colorScheme.onErrorContainer,
                      ),
                      const SizedBox(width: 10),
                      Expanded(
                        child: Text(
                          ledgerText(
                            context,
                            en: 'Informational use only: group balances and settlements are currently calculated by app clients and are not independently verified by a trusted financial service. Do not use these figures as proof of debt, payment, or money owed.',
                            ar: 'للاستخدام المعلوماتي فقط: تُحسب أرصدة المجموعات وتسوياتها حالياً بواسطة التطبيق، ولا تتحقق منها خدمة مالية موثوقة بشكل مستقل. لا تستخدم هذه الأرقام دليلاً على دين أو دفع أو مبلغ مستحق.',
                          ),
                          style: TextStyle(
                            color: Theme.of(context).colorScheme.onErrorContainer,
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
              const SizedBox(height: 12),
              _SectionTitle(ledgerText(context, en: 'Members (' + members.length.toString() + ')', ar: 'الأعضاء (' + members.length.toString() + ')')),
              ...members.map((doc) {
                final data = doc.data();
                final manual = data['memberKind'] == 'manual';
                return ListTile(
                  contentPadding: EdgeInsets.zero,
                  leading: CircleAvatar(child: Icon(manual ? Icons.person_outline : Icons.verified_user_outlined)),
                  title: Text(data['displayName'] as String? ?? ledgerKnownText(context, 'Member')),
                  subtitle: Text((manual ? ledgerText(context, en: 'Manual member', ar: 'عضو يدوي') : ledgerText(context, en: 'LedgerPulse account', ar: 'حساب LedgerPulse')) + ' · ' + ledgerKnownText(context, (data['role'] as String? ?? 'member'))),
                  trailing: isManager && data['role'] != 'owner'
                      ? PopupMenuButton<String>(
                          onSelected: (action) {
                            if (action == 'link') {
                              _invite(context, repository, groupId, targetManualMemberId: doc.id);
                            } else {
                              _manageMember(
                                context,
                                repository,
                                groupId,
                                doc.id,
                                data['role'] as String? ?? 'member',
                                action,
                                myRole == 'owner',
                              );
                            }
                          },
                          itemBuilder: (context) => [
                            if (manual)
                              PopupMenuItem(value: 'link', child: Text(ledgerText(context, en: 'Link to verified account', ar: 'ربط بحساب موثّق'))),
                            if (!manual && myRole == 'owner' && data['role'] != 'admin')
                              PopupMenuItem(value: 'promote', child: Text(ledgerText(context, en: 'Make admin', ar: 'تعيين مسؤول'))),
                            if (!manual && myRole == 'owner' && data['role'] == 'admin')
                              PopupMenuItem(value: 'demote', child: Text(ledgerText(context, en: 'Make member', ar: 'تعيين عضواً'))),
                            PopupMenuItem(value: 'remove', child: Text(ledgerText(context, en: 'Remove from group', ar: 'إزالة من المجموعة'))),
                          ],
                        )
                      : null,
                );
              }),
              if (isManager)
                Wrap(
                  spacing: 8,
                  children: [
                    OutlinedButton.icon(
                      onPressed: () => _addManual(context, repository, groupId),
                      icon: const Icon(Icons.person_add_alt_1),
                      label: Text(ledgerText(context, en: 'Add manual member', ar: 'إضافة عضو يدوي')),
                    ),
                    OutlinedButton.icon(
                      onPressed: () => _invite(context, repository, groupId),
                      icon: const Icon(Icons.mail_outline),
                      label: Text(ledgerText(context, en: 'Invite account', ar: 'دعوة حساب')),
                    ),
                    OutlinedButton.icon(
                      onPressed: () => _cleanupInvites(context, repository, groupId),
                      icon: const Icon(Icons.cleaning_services_outlined),
                      label: Text(ledgerText(context, en: 'Clean expired invites', ar: 'تنظيف الدعوات المنتهية')),
                    ),
                  ],
                ),
              const Divider(height: 32),
              _SectionTitle(ledgerText(context, en: 'Pending requests', ar: 'الطلبات المعلقة')),
              StreamBuilder<QuerySnapshot<Map<String, dynamic>>>(
                stream: repository.watchProposals(groupId),
                builder: (context, snapshot) {
                  if (snapshot.hasError) return Text(ledgerText(context, en: 'Could not load requests.', ar: 'تعذر تحميل الطلبات.'));
                  if (!snapshot.hasData) return const LinearProgressIndicator();
                  if (snapshot.data!.docs.isEmpty) return Text(ledgerText(context, en: 'No pending requests.', ar: 'لا توجد طلبات معلقة.'));
                  return Column(
                    children: snapshot.data!.docs.map((doc) {
                      final data = doc.data();
                      final amount = data['amountMinor'] as int? ?? 0;
                      return Card(
                        elevation: 0,
                        child: Padding(
                          padding: const EdgeInsets.all(12),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(data['description'] as String? ?? ledgerKnownText(context, 'Request'), style: const TextStyle(fontWeight: FontWeight.w600)),
                              Text((data['type'] == 'settlement' ? ledgerText(context, en: 'Settlement · ', ar: 'تسوية · ') : ledgerText(context, en: 'Expense · ', ar: 'مصروف · ')) + formatMinorAmount(amount, currencyCode: currencyCode, decimalDigits: minorUnitScale)),
                              if (data['type'] == 'expense')
                                Text(ledgerKnownText(context, 'Paid by: ') + (memberMap[data['paidByMemberId']]?['displayName'] as String? ?? 'Unknown member')),
                              if (data['type'] == 'expense' && data['splitAmounts'] is Map)
                                Text(ledgerKnownText(context, 'Shares: ') + (data['splitAmounts'] as Map).entries.map((item) {
                                  final memberId = item.key.toString();
                                  final memberName = memberMap[memberId]?['displayName'] as String? ?? 'Unknown member';
                                  final share = item.value is int ? item.value as int : 0;
                                  return memberName + ': ' + formatMinorAmount(share, currencyCode: currencyCode, decimalDigits: minorUnitScale);
                                }).join(' · ')),
                              if (data['type'] == 'settlement')
                                Text(ledgerKnownText(context, 'From ') + (memberMap[data['fromMemberId']]?['displayName'] as String? ?? 'Unknown') + ledgerText(context, en: ' to ', ar: ' إلى ') + (memberMap[data['toMemberId']]?['displayName'] as String? ?? ledgerKnownText(context, 'Unknown'))),
                              if (isManager)
                                Row(
                                  children: [
                                    TextButton(onPressed: () => _decide(context, repository, groupId, doc.id, false), child: Text(ledgerText(context, en: 'Reject', ar: 'رفض'))),
                                    const Spacer(),
                                    FilledButton(onPressed: () => _decide(context, repository, groupId, doc.id, true), child: Text(ledgerText(context, en: 'Approve', ar: 'موافقة'))),
                                  ],
                                )
                              else
                                Text(ledgerText(context, en: 'Waiting for a manager to review.', ar: 'بانتظار مراجعة المسؤول.')),
                            ],
                          ),
                        ),
                      );
                    }).toList(),
                  );
                },
              ),
              const Divider(height: 32),
              _SectionTitle(ledgerText(context, en: 'Balances', ar: 'الأرصدة')),
              StreamBuilder<QuerySnapshot<Map<String, dynamic>>>(
                stream: repository.watchBalances(groupId),
                builder: (context, snapshot) {
                  if (snapshot.hasError) return Text(ledgerText(context, en: 'Could not calculate balances.', ar: 'تعذر حساب الأرصدة.'));
                  if (!snapshot.hasData) return const LinearProgressIndicator();
                  final balances = <String, int>{};
                  for (final document in snapshot.data!.docs) {
                    final data = document.data();
                    final memberId = data['memberId'];
                    final amount = data['balanceMinor'];
                    if (memberId is! String || memberId != document.id ||
                        amount is! int || amount < -GroupSplitCalculator.maxSafeMinor || amount > GroupSplitCalculator.maxSafeMinor) {
                      return Text(ledgerText(context, en: 'Balance data needs review before it can be displayed.', ar: 'تحتاج بيانات الرصيد إلى مراجعة قبل عرضها.'));
                    }
                    balances[memberId] = amount;
                  }
                  if (balances.isEmpty) return Text(ledgerText(context, en: 'No group balances yet.', ar: 'لا توجد أرصدة للمجموعة بعد.'));
                  return Column(
                    children: balances.entries.map((entry) {
                      final name = memberMap[entry.key]?['displayName'] as String? ?? 'Former member';
                      return ListTile(
                        contentPadding: EdgeInsets.zero,
                        title: Text(name),
                        subtitle: Text(ledgerKnownText(context, entry.value < 0 ? 'Owes the group' : entry.value > 0 ? 'Is owed by the group' : 'Settled')),
                        trailing: Text(
                          formatMinorAmount(entry.value, currencyCode: currencyCode, decimalDigits: minorUnitScale),
                          style: TextStyle(fontWeight: FontWeight.w700, color: entry.value < 0 ? Theme.of(context).colorScheme.error : Theme.of(context).colorScheme.primary),
                        ),
                      );
                    }).toList(),
                  );
                },
              ),
              const Divider(height: 32),
              _SectionTitle(ledgerText(context, en: 'Approved activity', ar: 'النشاط المعتمد')),
              StreamBuilder<QuerySnapshot<Map<String, dynamic>>>(
                stream: repository.watchRecentEntries(groupId),
                builder: (context, snapshot) {
                  if (snapshot.hasError) return Text(ledgerText(context, en: 'Could not load approved activity.', ar: 'تعذر تحميل النشاط المعتمد.'));
                  if (!snapshot.hasData) return const LinearProgressIndicator();
                  if (snapshot.data!.docs.isEmpty) return Text(ledgerText(context, en: 'No approved activity yet.', ar: 'لا يوجد نشاط معتمد بعد.'));
                  return Column(
                    children: snapshot.data!.docs.map((doc) {
                      final data = doc.data();
                      final settlement = data['type'] == 'settlement';
                      return ListTile(
                        contentPadding: EdgeInsets.zero,
                        leading: Icon(settlement ? Icons.swap_horiz : Icons.receipt_long_outlined),
                        title: Text(data['description'] as String? ?? ledgerKnownText(context, settlement ? 'Settlement' : 'Expense')),
                        subtitle: Text(ledgerKnownText(context, settlement ? 'Approved settlement' : 'Approved expense')),
                        trailing: Text(formatMinorAmount(data['amountMinor'] as int? ?? 0, currencyCode: currencyCode, decimalDigits: minorUnitScale)),
                      );
                    }).toList(),
                  );
                },
              ),
              const SizedBox(height: 20),
              FilledButton.icon(
                onPressed: myRole == null ? null : () => _submitExpense(context, repository, groupId, members, uid, currencyCode, minorUnitScale, isManager),
                icon: const Icon(Icons.add_card),
                label: Text(ledgerText(context, en: 'Submit expense for approval', ar: 'إرسال مصروف للموافقة')),
              ),
              const SizedBox(height: 8),
              OutlinedButton.icon(
                onPressed: myRole == null || members.length < 2 ? null : () => _submitSettlement(context, repository, groupId, members, uid, currencyCode, minorUnitScale, isManager),
                icon: const Icon(Icons.payments_outlined),
                label: Text(ledgerText(context, en: 'Submit settlement for approval', ar: 'إرسال تسوية للموافقة')),
              ),
              const SizedBox(height: 12),
              Text(ledgerKnownText(context, 'Submitted requests do not change balances. Only an owner or admin can approve them. Approved records are immutable; corrections must be recorded as new entries.'), style: TextStyle(fontSize: 12)),
            ],
          );
        },
      ),
    );
  }
}

String _ledgerMemberId(QueryDocumentSnapshot<Map<String, dynamic>> member) =>
    member.data()['linkedMemberId'] as String? ?? member.id;

class _SectionTitle extends StatelessWidget {
  const _SectionTitle(this.value);
  final String value;
  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.only(bottom: 8),
    child: Text(ledgerKnownText(context, value), style: Theme.of(context).textTheme.titleMedium),
  );
}

Future<void> _manageMember(
  BuildContext context,
  GroupRepository repository,
  String groupId,
  String memberId,
  String currentRole,
  String action,
  bool isOwner,
) async {
  try {
    if (action == 'remove') {
      await repository.updateMember(
        groupId: groupId,
        memberId: memberId,
        role: currentRole == 'admin' ? 'admin' : 'member',
        status: 'removed',
      );
    } else if (isOwner) {
      await repository.updateMember(
        groupId: groupId,
        memberId: memberId,
        role: action == 'promote' ? 'admin' : 'member',
        status: 'active',
      );
    }
  } catch (error) {
    _showError(context, error);
  }
}

Future<void> _addManual(BuildContext context, GroupRepository repository, String groupId) async {
  final controller = TextEditingController();
  final value = await showDialog<String>(
    context: context,
    builder: (dialogContext) => AlertDialog(
      title: Text(ledgerText(context, en: 'Add manual member', ar: 'إضافة عضو يدوي')),
      content: TextField(controller: controller, autofocus: true, maxLength: 80, decoration: InputDecoration(labelText: ledgerText(context, en: 'Display name', ar: 'الاسم الظاهر'))),
      actions: [
        TextButton(onPressed: () => Navigator.pop(dialogContext), child: Text(ledgerText(context, en: 'Cancel', ar: 'إلغاء'))),
        FilledButton(onPressed: () => Navigator.pop(dialogContext, controller.text), child: Text(ledgerText(context, en: 'Add', ar: 'إضافة'))),
      ],
    ),
  );
  if (value != null) {
    try { await repository.addManualMember(groupId: groupId, displayName: value); } catch (error) { _showError(context, error); }
  }
  controller.dispose();
}

Future<void> _cleanupInvites(BuildContext context, GroupRepository repository, String groupId) async {
  try {
    final count = await repository.cleanupExpiredInvitations(groupId);
    if (context.mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(ledgerKnownText(context, 'Removed ') + count.toString() + ledgerKnownText(context, ' expired invitations.'))),
      );
    }
  } catch (error) {
    _showError(context, error);
  }
}

Future<void> _invite(
  BuildContext context,
  GroupRepository repository,
  String groupId, {
  String? targetManualMemberId,
}) async {
  final controller = TextEditingController();
  final email = await showDialog<String>(
    context: context,
    builder: (dialogContext) => AlertDialog(
      title: Text(ledgerText(context, en: targetManualMemberId == null ? 'Invite LedgerPulse account' : 'Link manual participant', ar: targetManualMemberId == null ? 'دعوة حساب LedgerPulse' : 'ربط مشارك يدوي')),
      content: TextField(
        controller: controller,
        autofocus: true,
        keyboardType: TextInputType.emailAddress,
        decoration: InputDecoration(labelText: ledgerText(context, en: 'Verified account email', ar: 'بريد الحساب الموثّق')),
      ),
      actions: [
        TextButton(onPressed: () => Navigator.pop(dialogContext), child: Text(ledgerText(context, en: 'Cancel', ar: 'إلغاء'))),
        FilledButton(onPressed: () => Navigator.pop(dialogContext, controller.text), child: Text(ledgerKnownText(context, 'Create invitation'))),
      ],
    ),
  );
  if (email != null) {
    try {
      final inviteId = await repository.createInvitation(
        groupId: groupId,
        inviteeEmail: email,
        targetManualMemberId: targetManualMemberId,
      );
      if (context.mounted) {
        await showDialog<void>(
          context: context,
          builder: (dialogContext) => AlertDialog(
            title: Text(ledgerKnownText(context, 'Invitation created')),
            content: SelectableText(
              ledgerText(
                context,
                en: (targetManualMemberId == null ? 'Invite the account to join' : 'Link the existing manual participant to the account') +
                    '. Share privately:\nGroup ID: ' + groupId +
                    '\nInvitation ID: ' + inviteId +
                    '\nThe invitation is restricted to the specified verified email and expires in 7 days.',
                ar: (targetManualMemberId == null ? 'ادعُ الحساب للانضمام' : 'اربط المشارك اليدوي الحالي بالحساب') +
                    '. شارك هذه البيانات بشكل خاص:\nمعرّف المجموعة: ' + groupId +
                    '\nمعرّف الدعوة: ' + inviteId +
                    '\nالدعوة مقيّدة بعنوان البريد الإلكتروني الموثّق المحدد وتنتهي صلاحيتها خلال 7 أيام.',
              ),
            ),
            actions: [TextButton(onPressed: () => Navigator.pop(dialogContext), child: Text(ledgerKnownText(context, 'Close')))],
          ),
        );
      }
    } catch (error) {
      _showError(context, error);
    }
  }
  controller.dispose();
}

Future<void> _submitExpense(BuildContext context, GroupRepository repository, String groupId, List<QueryDocumentSnapshot<Map<String, dynamic>>> members, String uid, String currencyCode, int scale, bool isManager) async {
  final currentMember = members.firstWhere((member) => member.data()['uid'] == uid);
  final ledgerIds = members.map(_ledgerMemberId).toList();
  var payerId = _ledgerMemberId(currentMember);
  final amountController = TextEditingController();
  final descriptionController = TextEditingController();
  final splitControllers = <String, TextEditingController>{
    for (final member in members) _ledgerMemberId(member): TextEditingController(text: '0'),
  };
  var equalSplit = true;
  final confirmed = await showDialog<bool>(
    context: context,
    builder: (dialogContext) => StatefulBuilder(
      builder: (context, setState) => AlertDialog(
        title: Text(ledgerKnownText(context, 'Submit expense')),
        content: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              TextField(controller: amountController, keyboardType: const TextInputType.numberWithOptions(decimal: true), decoration: InputDecoration(
                labelText: ledgerText(context, en: 'Amount (' + currencyCode + ')', ar: 'المبلغ (' + currencyCode + ')'),
                helperText: ledgerText(context, en: 'Up to ' + scale.toString() + ' decimal places.', ar: 'حتى ' + scale.toString() + ' منازل عشرية.'),
              )),
              TextField(controller: descriptionController, maxLength: 160, decoration: InputDecoration(labelText: ledgerText(context, en: 'Description', ar: 'الوصف'))),
              if (isManager)
                DropdownButtonFormField<String>(
                  value: payerId,
                  decoration: InputDecoration(labelText: ledgerText(context, en: 'Paid by', ar: 'دفع بواسطة')),
                  items: members.map((member) => DropdownMenuItem(
                    value: _ledgerMemberId(member),
                    child: Text(member.data()['displayName'] as String? ?? ledgerKnownText(context, 'Member')),
                  )).toList(),
                  onChanged: (value) { if (value != null) setState(() => payerId = value); },
                ),
              const SizedBox(height: 8),
              DropdownButtonFormField<bool>(
                value: equalSplit,
                decoration: InputDecoration(labelText: ledgerText(context, en: 'Split method', ar: 'طريقة التقسيم')),
                items: [
                  DropdownMenuItem(value: true, child: Text(ledgerKnownText(context, 'Split equally'))),
                  DropdownMenuItem(value: false, child: Text(ledgerKnownText(context, 'Enter exact shares'))),
                ],
                onChanged: (value) => setState(() => equalSplit = value ?? true),
              ),
              if (!equalSplit) ...[
                const SizedBox(height: 8),
                Text(ledgerKnownText(context, 'Enter each member share. The total must equal the expense exactly.')),
                ...members.map((member) => TextField(
                  controller: splitControllers[_ledgerMemberId(member)],
                  keyboardType: const TextInputType.numberWithOptions(decimal: true),
                  decoration: InputDecoration(
                    labelText: (member.data()['displayName'] as String? ?? ledgerKnownText(context, 'Member')) + ' (' + currencyCode + ')',
                    helperText: ledgerText(context, en: 'Up to ' + scale.toString() + ' decimal places.', ar: 'حتى ' + scale.toString() + ' منازل عشرية.'),
                  ),
                )),
              ] else
                Padding(
                  padding: const EdgeInsets.only(top: 8),
                  child: Text(ledgerKnownText(context, 'The amount is split across all active members. Any remainder is allocated deterministically in member-ID order.')),
                ),
              const SizedBox(height: 8),
              Text(ledgerKnownText(context, 'A manager must approve the request before it affects balances.')),
            ],
          ),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(dialogContext, false), child: Text(ledgerText(context, en: 'Cancel', ar: 'إلغاء'))),
          FilledButton(onPressed: () => Navigator.pop(dialogContext, true), child: Text(ledgerKnownText(context, 'Submit'))),
        ],
      ),
    ),
  );
  if (confirmed == true) {
    try {
      final amount = parseAmountToMinor(amountController.text, decimalDigits: scale);
      if (amount == null || amount <= 0) throw ArgumentError('Enter a valid positive amount.');
      Map<String, int> splits;
      if (equalSplit) {
        splits = GroupSplitCalculator.equal(amountMinor: amount, memberIds: ledgerIds);
      } else {
        final exactShares = <String, int>{};
        for (final member in members) {
          final id = _ledgerMemberId(member);
          final share = parseAmountToMinor(splitControllers[id]!.text, decimalDigits: scale);
          if (share == null) throw ArgumentError('Enter a valid share for every member.');
          exactShares[id] = share;
        }
        splits = exactShares;
        GroupSplitCalculator.validateExact(amountMinor: amount, allocations: splits);
      }
      if (!splits.containsKey(payerId)) throw ArgumentError('The payer must be included in the split.');
      await repository.submitExpenseProposal(
        groupId: groupId,
        amountMinor: amount,
        currencyCode: currencyCode,
        description: descriptionController.text,
        participantIds: ledgerIds,
        exactSplitAmounts: splits,
        payerMemberId: payerId,
      );
    } catch (error) {
      _showError(context, error);
    }
  }
  amountController.dispose();
  descriptionController.dispose();
  for (final controller in splitControllers.values) {
    controller.dispose();
  }
}

Future<void> _submitSettlement(BuildContext context, GroupRepository repository, String groupId, List<QueryDocumentSnapshot<Map<String, dynamic>>> members, String uid, String currencyCode, int scale, bool isManager) async {
  final currentMember = members.firstWhere((member) => member.data()['uid'] == uid);
  var fromMemberId = _ledgerMemberId(currentMember);
  var recipient = members.map(_ledgerMemberId).firstWhere((id) => id != fromMemberId);
  final amountController = TextEditingController();
  final descriptionController = TextEditingController();
  final confirmed = await showDialog<bool>(
    context: context,
    builder: (dialogContext) => StatefulBuilder(
      builder: (context, setState) => AlertDialog(
        title: Text(ledgerKnownText(context, 'Submit settlement')),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (isManager)
              DropdownButtonFormField<String>(
                value: fromMemberId,
                decoration: InputDecoration(labelText: ledgerText(context, en: 'Paid by', ar: 'دفع بواسطة')),
                items: members.map((member) => DropdownMenuItem(
                  value: _ledgerMemberId(member),
                  child: Text(member.data()['displayName'] as String? ?? ledgerKnownText(context, 'Member')),
                )).toList(),
                onChanged: (value) {
                  if (value != null) setState(() {
                    fromMemberId = value;
                    if (recipient == fromMemberId) {
                      recipient = members.map(_ledgerMemberId).firstWhere((id) => id != fromMemberId);
                    }
                  });
                },
              ),
            DropdownButtonFormField<String>(
              value: recipient,
              decoration: InputDecoration(labelText: ledgerText(context, en: 'Paid to', ar: 'دُفع إلى')),
              items: members.where((member) => _ledgerMemberId(member) != fromMemberId).map((member) => DropdownMenuItem(
                value: _ledgerMemberId(member),
                child: Text(member.data()['displayName'] as String? ?? ledgerKnownText(context, 'Member')),
              )).toList(),
              onChanged: (value) { if (value != null) setState(() => recipient = value); },
            ),
            TextField(controller: amountController, keyboardType: const TextInputType.numberWithOptions(decimal: true), decoration: InputDecoration(
                labelText: ledgerText(context, en: 'Amount (' + currencyCode + ')', ar: 'المبلغ (' + currencyCode + ')'),
                helperText: ledgerText(context, en: 'Up to ' + scale.toString() + ' decimal places.', ar: 'حتى ' + scale.toString() + ' منازل عشرية.'),
              )),
            TextField(controller: descriptionController, maxLength: 160, decoration: InputDecoration(labelText: ledgerText(context, en: 'Description', ar: 'الوصف'))),
          ],
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(dialogContext, false), child: Text(ledgerText(context, en: 'Cancel', ar: 'إلغاء'))),
          FilledButton(onPressed: () => Navigator.pop(dialogContext, true), child: Text(ledgerKnownText(context, 'Submit'))),
        ],
      ),
    ),
  );
  if (confirmed == true) {
    try {
      final amount = parseAmountToMinor(amountController.text, decimalDigits: scale);
      if (amount == null || amount <= 0) throw ArgumentError('Enter a valid positive amount.');
      await repository.submitSettlementProposal(
        groupId: groupId,
        amountMinor: amount,
        currencyCode: currencyCode,
        fromMemberId: fromMemberId,
        toMemberId: recipient,
        description: descriptionController.text,
      );
    } catch (error) { _showError(context, error); }
  }
  amountController.dispose();
  descriptionController.dispose();
}

Future<void> _decide(BuildContext context, GroupRepository repository, String groupId, String proposalId, bool approve) async {
  try { await repository.decideProposal(groupId: groupId, proposalId: proposalId, approve: approve); } catch (error) { _showError(context, error); }
}

void _showError(BuildContext context, Object error) {
  if (!context.mounted) return;
  final message = ledgerText(
    context,
    en: 'The request could not be completed. Check your connection and permissions, then try again.',
    ar: 'تعذر إكمال الطلب. تحقق من الاتصال والصلاحيات ثم حاول مجدداً.',
  );
  ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(message)));
}
