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
          'updatedAt': FieldValue.serverTimestamp(),
        });
      }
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
    if (!{'admin', 'member'}.contains(role) ||
        !{'active', 'removed'}.contains(status)) {
      throw ArgumentError('Member role or status is invalid.');
    }
    final groupRef = _groups().doc(groupId);
    final memberRef = groupRef.collection('members').doc(memberId);
    final current = await memberRef.get();
    final currentData = current.data();
    if (currentData == null) throw StateError('Group member does not exist.');
    final currentUid = currentData['uid'];
    final previousStatus = currentData['status'];
    final batch = _firestore.batch();
    batch.update(memberRef, {
      'role': role,
      'status': status,
      'updatedAt': FieldValue.serverTimestamp(),
    });
    if (previousStatus != status) {
      final groupUpdate = <String, dynamic>{
        'activeMemberCount': FieldValue.increment(status == 'active' ? 1 : -1),
        'lastMemberChangeId': memberId,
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
