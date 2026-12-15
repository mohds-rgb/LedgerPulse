import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:uuid/uuid.dart';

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
        .snapshots();
  }

  Future<String> createGroup({
    required String name,
    required String currencyCode,
    required int minorUnitScale,
  }) async {
    final user = _verifiedUser();
    final normalizedName = name.trim();
    final code = currencyCode.trim().toUpperCase();
    if (normalizedName.isEmpty || normalizedName.length > 80 ||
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
      'name': normalizedName,
      'currencyCode': code,
      'minorUnitScale': minorUnitScale,
      'status': 'active',
      'createdAt': FieldValue.serverTimestamp(),
      'updatedAt': FieldValue.serverTimestamp(),
    });
    batch.set(group.collection('members').doc(user.uid), {
      'uid': user.uid,
      'displayName': (user.displayName?.trim().isNotEmpty == true)
          ? user.displayName!.trim().substring(0, user.displayName!.trim().length.clamp(0, 80))
          : (user.email ?? 'Owner').split('@').first.substring(
              0, (user.email ?? 'Owner').split('@').first.length.clamp(0, 80)),
      'memberKind': 'account',
      'role': 'owner',
      'status': 'active',
      'createdBy': user.uid,
      'createdAt': FieldValue.serverTimestamp(),
    });
    await batch.commit();
    return groupId;
  }

  Stream<QuerySnapshot<Map<String, dynamic>>> watchMembers(String groupId) =>
      _groups().doc(groupId).collection('members')
          .where('status', isEqualTo: 'active')
          .orderBy('createdAt')
          .snapshots();

  Stream<QuerySnapshot<Map<String, dynamic>>> watchEntries(String groupId) =>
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
    if (name.isEmpty || name.length > 80) {
      throw ArgumentError('Member name must contain 1 to 80 characters.');
    }
    final id = _uuid.v4();
    await _groups().doc(groupId).collection('members').doc(id).set({
      'uid': null,
      'displayName': name,
      'memberKind': 'manual',
      'role': 'member',
      'status': 'active',
      'createdBy': user.uid,
      'createdAt': FieldValue.serverTimestamp(),
    });
    return id;
  }

  Future<String> createInvitation({
    required String groupId,
    required String inviteeEmail,
  }) async {
    final user = _verifiedUser();
    final email = inviteeEmail.trim().toLowerCase();
    if (email.length > 254 ||
        !RegExp(r'^[^\s@]+@[^\s@]+\.[^\s@]+$').hasMatch(email)) {
      throw ArgumentError('Enter a valid invitation email address.');
    }
    final id = _uuid.v4();
    await _groups().doc(groupId).collection('invitations').doc(id).set({
      'inviteeEmail': email,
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
      final group = await transaction.get(groupRef);
      final existingMember = await transaction.get(memberRef);
      final data = invitation.data();
      if (!invitation.exists || data == null ||
          data['status'] != 'pending' ||
          data['inviteeEmail'] != user.email?.trim().toLowerCase() ||
          data['expiresAt'] is! Timestamp ||
          (data['expiresAt'] as Timestamp).toDate().isBefore(DateTime.now()) ||
          !group.exists || group.data()?['status'] != 'active' ||
          existingMember.exists) {
        throw StateError('This invitation is invalid, expired, already used, or belongs to another account.');
      }
      transaction.update(invitationRef, {
        'status': 'accepted',
        'acceptedBy': user.uid,
        'acceptedAt': FieldValue.serverTimestamp(),
      });
      transaction.set(memberRef, {
        'uid': user.uid,
        'displayName': (user.displayName?.trim().isNotEmpty == true)
            ? user.displayName!.trim()
            : (user.email ?? 'Member').split('@').first,
        'memberKind': 'account',
        'role': 'member',
        'status': 'active',
        'createdBy': user.uid,
        'createdAt': FieldValue.serverTimestamp(),
      });
      transaction.update(groupRef, {
        'memberUids': FieldValue.arrayUnion([user.uid]),
        'updatedAt': FieldValue.serverTimestamp(),
      });
    });
  }

  Future<String> submitExpenseProposal({
    required String groupId,
    required int amountMinor,
    required String currencyCode,
    required String description,
    required List<String> participantIds,
  }) async {
    final user = _verifiedUser();
    GroupSplitCalculator.validateExact(
      amountMinor: amountMinor,
      allocations: GroupSplitCalculator.equal(
        amountMinor: amountMinor,
        memberIds: participantIds,
      ),
    );
    final splits = GroupSplitCalculator.equal(
      amountMinor: amountMinor,
      memberIds: participantIds,
    );
    if (!participantIds.contains(user.uid)) {
      throw StateError('An account member may submit an expense only as its own payer.');
    }
    final id = _uuid.v4();
    await _groups().doc(groupId).collection('proposals').doc(id).set({
      'type': 'expense',
      'createdBy': user.uid,
      'amountMinor': amountMinor,
      'currencyCode': currencyCode,
      'description': _boundedText(description, 160),
      'paidByMemberId': user.uid,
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
    if (fromMemberId != user.uid || fromMemberId == toMemberId) {
      throw StateError('A settlement proposal must be submitted by the paying account member.');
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
      if (approve) {
        final entryRef = groupRef.collection('approvedEntries').doc(_uuid.v4());
        final entry = <String, dynamic>{
          'type': data['type'],
          'amountMinor': data['amountMinor'],
          'currencyCode': data['currencyCode'],
          'description': data['description'],
          'createdBy': user.uid,
          'proposalId': proposalId,
          'createdAt': FieldValue.serverTimestamp(),
        };
        if (data['type'] == 'expense') {
          entry['paidByMemberId'] = data['paidByMemberId'];
          entry['splitAmounts'] = data['splitAmounts'];
        } else if (data['type'] == 'settlement') {
          entry['fromMemberId'] = data['fromMemberId'];
          entry['toMemberId'] = data['toMemberId'];
        } else {
          throw StateError('Unsupported proposal type.');
        }
        transaction.set(entryRef, entry);
        transaction.update(proposalRef, {
          'status': 'approved',
          'decidedBy': user.uid,
          'decidedAt': FieldValue.serverTimestamp(),
          'approvedEntryId': entryRef.id,
        });
      } else {
        transaction.update(proposalRef, {
          'status': 'rejected',
          'decidedBy': user.uid,
          'decidedAt': FieldValue.serverTimestamp(),
        });
      }
    });
  }

  Future<void> updateMember({
    required String groupId,
    required String memberId,
    required String role,
    required String status,
  }) async {
    if (!{'admin', 'member'}.contains(role) ||
        !{'active', 'removed'}.contains(status)) {
      throw ArgumentError('Member role or status is invalid.');
    }
    await _groups().doc(groupId).collection('members').doc(memberId).update({
      'role': role,
      'status': status,
      'updatedAt': FieldValue.serverTimestamp(),
    });
    if (status == 'removed' && memberId.length == 36) {
      await _groups().doc(groupId).update({
        'memberUids': FieldValue.arrayRemove([memberId]),
        'updatedAt': FieldValue.serverTimestamp(),
      });
    }
  }
}


String _boundedText(String value, int maxLength) {
  final trimmed = value.trim();
  return trimmed.length > maxLength ? trimmed.substring(0, maxLength) : trimmed;
}

String _displayName(User user) {
  final candidate = user.displayName?.trim();
  final fallback = (user.email ?? 'Member').split('@').first;
  return _boundedText(candidate == null || candidate.isEmpty ? fallback : candidate, 80);
}
