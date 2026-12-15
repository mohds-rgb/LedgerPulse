import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:uuid/uuid.dart';

import '../domain/group_balance_calculator.dart';
import '../domain/group_split_calculator.dart';

class GroupRepository {
  GroupRepository({
    FirebaseFirestore? firestore,
    FirebaseAuth? auth,
  })  : _firestore = firestore ?? FirebaseFirestore.instance,
        _auth = auth ?? FirebaseAuth.instance;

  final FirebaseFirestore _firestore;
  final FirebaseAuth _auth;
  static const _uuid = Uuid();

  User _verifiedUser() {
    final user = _auth.currentUser;
    if (user == null || !user.emailVerified) {
      throw StateError('Sign in with a verified email address to use shared groups.');
    }
    return user;
  }

  CollectionReference<Map<String, dynamic>> _groups() =>
      _firestore.collection('groups');

  Stream<QuerySnapshot<Map<String, dynamic>>> watchMyGroups() {
    final user = _verifiedUser();
    return _groups()
        .where('memberUids', arrayContains: user.uid)
        .where('status', isEqualTo: 'active')
        .orderBy('createdAt', descending: true)
        .limit(50)
        .snapshots();
  }

  Future<DocumentSnapshot<Map<String, dynamic>>> _currentMemberDocument(
    String groupId,
    String uid,
  ) async {
    final member = await _groups().doc(groupId).collection('members').doc(uid).get();
    if (!member.exists || member.data()?['uid'] != uid || member.data()?['status'] != 'active') {
      throw StateError('Your active group membership could not be verified.');
    }
    return member;
  }

  Future<String> createGroup({
    required String name,
    required String currencyCode,
    required int minorUnitScale,
  }) async {
    final user = _verifiedUser();
    final normalizedName = name.trim();
    final code = currencyCode.trim().toUpperCase();
    if (!_isSafeDisplayName(normalizedName) ||
        !RegExp(r'^[A-Z]{3}$').hasMatch(code) ||
        minorUnitScale < 0 || minorUnitScale > 6) {
      throw ArgumentError('Group name or currency settings are invalid.');
    }
    final groupId = _uuid.v4();
    final batch = _firestore.batch();
    final group = _groups().doc(groupId);
    batch.set(group, {
      'ownerUid': user.uid,
      'memberUids': [user.uid],
      'activeMemberCount': 1,
      'name': normalizedName,
      'currencyCode': code,
      'minorUnitScale': minorUnitScale,
      'status': 'active',
      'createdAt': FieldValue.serverTimestamp(),
      'updatedAt': FieldValue.serverTimestamp(),
    });
    batch.set(group.collection('members').doc(user.uid), {
      'uid': user.uid,
      'displayName': _displayName(user),
      'memberKind': 'account',
      'role': 'owner',
      'status': 'active',
      'createdBy': user.uid,
      'createdAt': FieldValue.serverTimestamp(),
    });
    batch.set(group.collection('balances').doc(user.uid), {
      'memberId': user.uid,
      'balanceMinor': 0,
      'updatedAt': FieldValue.serverTimestamp(),
    });
    await batch.commit();
    return groupId;
  }

  Stream<QuerySnapshot<Map<String, dynamic>>> watchMembers(String groupId) =>
      _groups().doc(groupId).collection('members')
          .where('status', isEqualTo: 'active')
          .orderBy('createdAt')
          .limit(50)
          .snapshots();

  Stream<QuerySnapshot<Map<String, dynamic>>> watchBalances(String groupId) =>
      _groups().doc(groupId).collection('balances')
          .orderBy('updatedAt', descending: true)
          .snapshots();

  Stream<QuerySnapshot<Map<String, dynamic>>> watchRecentEntries(String groupId) =>
      _groups().doc(groupId).collection('approvedEntries')
          .orderBy('createdAt', descending: true)
          .limit(200)
          .snapshots();

  Stream<QuerySnapshot<Map<String, dynamic>>> watchProposals(String groupId) =>
      _groups().doc(groupId).collection('proposals')
          .where('status', isEqualTo: 'pending')
          .orderBy('createdAt', descending: true)
          .limit(100)
          .snapshots();

  Future<String> addManualMember({
    required String groupId,
    required String displayName,
  }) async {
    final user = _verifiedUser();
    final name = displayName.trim();
    if (!_isSafeDisplayName(name)) {
      throw ArgumentError('Use a display name only; do not enter an email address or phone number.');
    }
    final id = _uuid.v4();
    final groupRef = _groups().doc(groupId);
    final batch = _firestore.batch();
    batch.set(groupRef.collection('members').doc(id), {
      'uid': null,
      'displayName': name,
      'memberKind': 'manual',
      'role': 'member',
      'status': 'active',
      'createdBy': user.uid,
      'createdAt': FieldValue.serverTimestamp(),
    });
    batch.set(groupRef.collection('balances').doc(id), {
      'memberId': id,
      'balanceMinor': 0,
      'updatedAt': FieldValue.serverTimestamp(),
    });
    batch.update(groupRef, {
      'activeMemberCount': FieldValue.increment(1),
      'lastMemberChangeId': id,
      'lastMemberChangeBy': user.uid,
      'updatedAt': FieldValue.serverTimestamp(),
    });
    await batch.commit();
    return id;
  }

  Future<String> createInvitation({
    required String groupId,
    required String inviteeEmail,
    String? targetManualMemberId,
  }) async {
    final user = _verifiedUser();
    final email = inviteeEmail.trim().toLowerCase();
    if (email.length > 254 ||
        !RegExp(r'^[^\s@]+@[^\s@]+\.[^\s@]+$').hasMatch(email)) {
      throw ArgumentError('Enter a valid invitation email address.');
    }
    final groupRef = _groups().doc(groupId);
    final groupSnapshot = await groupRef.get();
    if (!groupSnapshot.exists) throw StateError('Group does not exist.');
    final activeCount = groupSnapshot.data()?['activeMemberCount'] as int? ?? 50;
    if (targetManualMemberId == null && activeCount >= 50) {
      throw StateError('This group has reached its 50-member limit.');
    }
    if (targetManualMemberId != null) {
      final target = await groupRef.collection('members').doc(targetManualMemberId).get();
      final targetData = target.data();
      if (!target.exists || targetData?['memberKind'] != 'manual' ||
          targetData?['status'] != 'active' || targetData?['uid'] != null) {
        throw StateError('Only an active manual participant can be linked to an account.');
      }
    }
    final id = _uuid.v4();
    await groupRef.collection('invitations').doc(id).set({
      'inviteeEmail': email,
      'targetManualMemberId': targetManualMemberId,
      'role': 'member',
      'status': 'pending',
      'createdBy': user.uid,
      'createdAt': FieldValue.serverTimestamp(),
      'expiresAt': Timestamp.fromDate(DateTime.now().toUtc().add(const Duration(days: 7))),
    });
    return id;
  }

  Future<void> acceptInvitation({
    required String groupId,
    required String invitationId,
  }) async {
    final user = _verifiedUser();
    final groupRef = _groups().doc(groupId);
    final invitationRef = groupRef.collection('invitations').doc(invitationId);
    final memberRef = groupRef.collection('members').doc(user.uid);
    await _firestore.runTransaction((transaction) async {
      final invitation = await transaction.get(invitationRef);
      final data = invitation.data();
      if (!invitation.exists || data == null ||
          data['status'] != 'pending' ||
          data['inviteeEmail'] != user.email?.trim().toLowerCase() ||
          data['expiresAt'] is! Timestamp ||
          (data['expiresAt'] as Timestamp).toDate().isBefore(DateTime.now())) {
        throw StateError('This invitation is invalid, expired, already used, or belongs to another account.');
      }
      final targetManualMemberId = data['targetManualMemberId'];
      if (targetManualMemberId != null && targetManualMemberId is! String) {
        throw StateError('The invitation contains an invalid participant link.');
      }
      transaction.update(invitationRef, {
        'status': 'accepted',
        'acceptedBy': user.uid,
        'acceptedAt': FieldValue.serverTimestamp(),
        'inviteeEmail': FieldValue.delete(),
      });
      if (targetManualMemberId is String) {
        final manualMemberRef = groupRef.collection('members').doc(targetManualMemberId);
        transaction.update(manualMemberRef, {
          'status': 'linked',
          'linkedAccountUid': user.uid,
          'linkedAt': FieldValue.serverTimestamp(),
          'linkInvitationId': invitationId,
        });
        transaction.set(memberRef, {
          'uid': user.uid,
          'displayName': _displayName(user),
          'invitationId': invitationId,
          'linkedMemberId': targetManualMemberId,
          'memberKind': 'account',
          'role': 'member',
          'status': 'active',
          'createdBy': user.uid,
          'createdAt': FieldValue.serverTimestamp(),
        });
        transaction.update(groupRef, {
          'memberUids': FieldValue.arrayUnion([user.uid]),
          'lastMemberChangeId': user.uid,
          'lastMemberChangeBy': user.uid,
          'updatedAt': FieldValue.serverTimestamp(),
        });
      } else {
        transaction.set(memberRef, {
          'uid': user.uid,
          'displayName': _displayName(user),
          'invitationId': invitationId,
          'memberKind': 'account',
          'role': 'member',
          'status': 'active',
          'createdBy': user.uid,
          'createdAt': FieldValue.serverTimestamp(),
        });
        transaction.set(groupRef.collection('balances').doc(user.uid), {
          'memberId': user.uid,
          'balanceMinor': 0,
          'updatedAt': FieldValue.serverTimestamp(),
        });
        transaction.update(groupRef, {
          'memberUids': FieldValue.arrayUnion([user.uid]),
          'activeMemberCount': FieldValue.increment(1),
          'lastMemberChangeId': user.uid,
          'lastMemberChangeBy': user.uid,
          'updatedAt': FieldValue.serverTimestamp(),
        });
      }
    });
  }


  Future<String> submitExpenseProposal({
    required String groupId,
    required int amountMinor,
    required String currencyCode,
    required String description,
    required List<String> participantIds,
    Map<String, int>? exactSplitAmounts,
    String? payerMemberId,
  }) async {
    final user = _verifiedUser();
    final actor = await _currentMemberDocument(groupId, user.uid);
    final actorLedgerId = actor.data()?['linkedMemberId'] as String? ?? user.uid;
    final payer = payerMemberId ?? actorLedgerId;
    if (!participantIds.contains(payer)) {
      throw ArgumentError('The payer must be an active group participant.');
    }
    if (payer != actorLedgerId && !{'owner', 'admin'}.contains(actor.data()?['role'])) {
      throw StateError('Only a group owner or admin can record an expense for another member.');
    }
    final splits = exactSplitAmounts ?? GroupSplitCalculator.equal(
      amountMinor: amountMinor,
      memberIds: participantIds,
    );
    GroupSplitCalculator.validateExact(amountMinor: amountMinor, allocations: splits);
    if (!splits.containsKey(payer)) {
      throw StateError('The payer must have an explicit split allocation.');
    }
    final id = _uuid.v4();
    await _groups().doc(groupId).collection('proposals').doc(id).set({
      'type': 'expense',
      'createdBy': user.uid,
      'amountMinor': amountMinor,
      'currencyCode': currencyCode,
      'description': _boundedText(description, 160),
      'paidByMemberId': payer,
      'splitAmounts': splits,
      'status': 'pending',
      'createdAt': FieldValue.serverTimestamp(),
    });
    return id;
  }

  Future<String> submitSettlementProposal({
    required String groupId,
    required int amountMinor,
    required String currencyCode,
    required String fromMemberId,
    required String toMemberId,
    required String description,
  }) async {
    final user = _verifiedUser();
    final actor = await _currentMemberDocument(groupId, user.uid);
    final actorLedgerId = actor.data()?['linkedMemberId'] as String? ?? user.uid;
    if (fromMemberId != actorLedgerId &&
        !{'owner', 'admin'}.contains(actor.data()?['role'])) {
      throw StateError('Only a group owner or admin can record a settlement for another member.');
    }
    if (fromMemberId == toMemberId) {
      throw StateError('Settlement sender and recipient must be different.');
    }
    GroupSplitCalculator.validateExact(
      amountMinor: amountMinor,
      allocations: {'settlement': amountMinor},
    );
    final id = _uuid.v4();
    await _groups().doc(groupId).collection('proposals').doc(id).set({
      'type': 'settlement',
      'createdBy': user.uid,
      'amountMinor': amountMinor,
      'currencyCode': currencyCode,
      'description': _boundedText(description, 160),
      'fromMemberId': fromMemberId,
      'toMemberId': toMemberId,
      'status': 'pending',
      'createdAt': FieldValue.serverTimestamp(),
    });
    return id;
  }

  Future<void> _requireActiveLedgerMember(
    Transaction transaction,
    DocumentReference<Map<String, dynamic>> groupRef,
    String ledgerMemberId,
  ) async {
    final member = await transaction.get(groupRef.collection('members').doc(ledgerMemberId));
    final data = member.data();
    if (!member.exists || data == null) {
      throw StateError('A financial participant no longer exists in this group.');
    }
    if (data['status'] == 'active') {
      if (data['linkedMemberId'] is String) {
        throw StateError('Use the original linked participant identity for this ledger entry.');
      }
      return;
    }
    final linkedUid = data['linkedAccountUid'];
    if (data['status'] == 'linked' && linkedUid is String) {
      final account = await transaction.get(groupRef.collection('members').doc(linkedUid));
      final accountData = account.data();
      if (account.exists &&
          accountData?['status'] == 'active' &&
          accountData?['uid'] == linkedUid &&
          accountData?['linkedMemberId'] == ledgerMemberId) {
        return;
      }
    }
    throw StateError('A financial participant is no longer an active group member.');
  }

  Future<void> decideProposal({
    required String groupId,
    required String proposalId,
    required bool approve,
  }) async {
    final user = _verifiedUser();
    final groupRef = _groups().doc(groupId);
    final proposalRef = groupRef.collection('proposals').doc(proposalId);
    await _firestore.runTransaction((transaction) async {
      final proposal = await transaction.get(proposalRef);
      final data = proposal.data();
      if (!proposal.exists || data == null || data['status'] != 'pending') {
        throw StateError('This proposal has already been processed.');
      }
      if (!approve) {
        transaction.update(proposalRef, {
          'status': 'rejected',
          'decidedBy': user.uid,
          'decidedAt': FieldValue.serverTimestamp(),
        });
        return;
      }

      final amount = data['amountMinor'];
      if (amount is! int || amount <= 0 || amount > GroupSplitCalculator.maxSafeMinor) {
        throw StateError('The proposal amount is outside the safe integer range.');
      }
      final entryRef = groupRef.collection('approvedEntries').doc(_uuid.v4());
      final balanceDeltas = <String, BigInt>{};
      final balanceSnapshots = <String, DocumentSnapshot<Map<String, dynamic>>>{};
      void addDelta(String memberId, BigInt delta) {
        balanceDeltas[memberId] = (balanceDeltas[memberId] ?? BigInt.zero) + delta;
      }

      if (data['type'] == 'expense') {
        final payerId = data['paidByMemberId'];
        final rawSplits = data['splitAmounts'];
        if (payerId is! String || rawSplits is! Map) {
          throw StateError('Expense proposal payer or split data is invalid.');
        }
        final splits = <String, int>{};
        for (final item in rawSplits.entries) {
          if (item.key is! String || item.value is! int || (item.value as int) < 0) {
            throw StateError('Expense split contains an invalid member or amount.');
          }
          splits[item.key as String] = item.value as int;
        }
        GroupSplitCalculator.validateExact(amountMinor: amount, allocations: splits);
        if (!splits.containsKey(payerId)) {
          throw StateError('The payer must have an explicit split allocation.');
        }
        final participantIds = <String>{payerId, ...splits.keys}.toList()..sort();
        for (final id in participantIds) {
          await _requireActiveLedgerMember(transaction, groupRef, id);
        }
        addDelta(payerId, BigInt.from(amount));
        for (final split in splits.entries) {
          addDelta(split.key, -BigInt.from(split.value));
        }
      } else if (data['type'] == 'settlement') {
        final fromId = data['fromMemberId'];
        final toId = data['toMemberId'];
        if (fromId is! String || toId is! String || fromId == toId) {
          throw StateError('Settlement participants are invalid.');
        }
        for (final id in [fromId, toId]) {
          await _requireActiveLedgerMember(transaction, groupRef, id);
        }
        final fromBalanceRef = groupRef.collection('balances').doc(fromId);
        final toBalanceRef = groupRef.collection('balances').doc(toId);
        final fromBalanceDoc = await transaction.get(fromBalanceRef);
        final toBalanceDoc = await transaction.get(toBalanceRef);
        balanceSnapshots[fromId] = fromBalanceDoc;
        balanceSnapshots[toId] = toBalanceDoc;
        final fromRaw = fromBalanceDoc.data()?['balanceMinor'] ?? 0;
        final toRaw = toBalanceDoc.data()?['balanceMinor'] ?? 0;
        if (fromRaw is! int || toRaw is! int) {
          throw StateError('A participant balance is invalid and requires review.');
        }
        GroupBalanceCalculator.validateSettlement(
          amountMinor: amount,
          fromBalanceMinor: fromRaw,
          toBalanceMinor: toRaw,
        );
        addDelta(fromId, BigInt.from(amount));
        addDelta(toId, -BigInt.from(amount));
      } else {
        throw StateError('Unsupported proposal type.');
      }

      for (final id in balanceDeltas.keys) {
        if (!balanceSnapshots.containsKey(id)) {
          balanceSnapshots[id] = await transaction.get(groupRef.collection('balances').doc(id));
        }
      }
      for (final item in balanceDeltas.entries) {
        final snapshot = balanceSnapshots[item.key]!;
        final rawBalance = snapshot.data()?['balanceMinor'] ?? 0;
        if (rawBalance is! int) {
          throw StateError('A participant balance is invalid and requires review.');
        }
        final next = BigInt.from(rawBalance) + item.value;
        final max = BigInt.from(GroupSplitCalculator.maxSafeMinor);
        if (next > max || next < -max) {
          throw StateError('The resulting balance exceeds the safe integer range.');
        }
        transaction.set(groupRef.collection('balances').doc(item.key), {
          'memberId': item.key,
          'balanceMinor': next.toInt(),
          'updatedAt': FieldValue.serverTimestamp(),
          'lastEntryId': entryRef.id,
        });
      }

      final entry = <String, dynamic>{
        'type': data['type'],
        'amountMinor': amount,
        'currencyCode': data['currencyCode'],
        'description': data['description'],
        'createdBy': user.uid,
        'proposalId': proposalId,
        'createdAt': FieldValue.serverTimestamp(),
      };
      if (data['type'] == 'expense') {
        entry['paidByMemberId'] = data['paidByMemberId'];
        entry['splitAmounts'] = data['splitAmounts'];
      } else {
        entry['fromMemberId'] = data['fromMemberId'];
        entry['toMemberId'] = data['toMemberId'];
      }
      transaction.set(entryRef, entry);
      transaction.update(proposalRef, {
        'status': 'approved',
        'decidedBy': user.uid,
        'decidedAt': FieldValue.serverTimestamp(),
        'approvedEntryId': entryRef.id,
      });
    });
  }

  Future<int> cleanupExpiredInvitations(String groupId) async {
    _verifiedUser();
    final collection = _groups().doc(groupId).collection('invitations');
    final expired = await collection
        .where('expiresAt', isLessThanOrEqualTo: Timestamp.now())
        .limit(100)
        .get();
    if (expired.docs.isEmpty) return 0;
    final batch = _firestore.batch();
    for (final invitation in expired.docs) {
      batch.delete(invitation.reference);
    }
    await batch.commit();
    return expired.docs.length;
  }

  Future<void> updateMember({
    required String groupId,
    required String memberId,
    required String role,
    required String status,
  }) async {
    final user = _verifiedUser();
    if (!{'admin', 'member'}.contains(role) ||
        !{'active', 'removed'}.contains(status)) {
      throw ArgumentError('Member role or status is invalid.');
    }
    final groupRef = _groups().doc(groupId);
    final memberRef = groupRef.collection('members').doc(memberId);
    final current = await memberRef.get();
    final currentData = current.data();
    if (currentData == null) throw StateError('Group member does not exist.');
    if (currentData['role'] == 'owner') {
      throw StateError('The group owner role cannot be changed or removed.');
    }
    if (currentData['memberKind'] == 'manual' && role != 'member') {
      throw StateError('Manual participants cannot hold account management roles.');
    }
    final currentUid = currentData['uid'];
    final previousStatus = currentData['status'];
    final batch = _firestore.batch();
    batch.update(memberRef, {
      'role': role,
      'status': status,
      'updatedAt': FieldValue.serverTimestamp(),
      'updatedBy': user.uid,
    });
    if (previousStatus != status) {
      final groupUpdate = <String, dynamic>{
        'activeMemberCount': FieldValue.increment(status == 'active' ? 1 : -1),
        'lastMemberChangeId': memberId,
        'lastMemberChangeBy': user.uid,
        'updatedAt': FieldValue.serverTimestamp(),
      };
      if (currentUid is String) {
        groupUpdate['memberUids'] = status == 'active'
            ? FieldValue.arrayUnion([currentUid])
            : FieldValue.arrayRemove([currentUid]);
      }
      batch.update(groupRef, groupUpdate);
    }
    await batch.commit();
  }
}


String _boundedText(String value, int maxLength) {
  final trimmed = value.trim();
  return trimmed.length > maxLength ? trimmed.substring(0, maxLength) : trimmed;
}

bool _isSafeDisplayName(String value) {
  final name = value.trim();
  return name.isNotEmpty &&
      name.length <= 80 &&
      !name.contains('@') &&
      RegExp(r'\d').allMatches(name).length < 7;
}

String _displayName(User user) {
  final candidate = user.displayName?.trim();
  if (candidate != null && _isSafeDisplayName(candidate)) return candidate;
  return 'Member';
}
