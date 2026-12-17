import assert from 'node:assert/strict';
import { readFile } from 'node:fs/promises';
import { after, before, beforeEach, test } from 'node:test';

import {
  assertFails,
  assertSucceeds,
  initializeTestEnvironment,
} from '@firebase/rules-unit-testing';
import {
  deleteDoc,
  doc,
  getDoc,
  serverTimestamp,
  setDoc,
  Timestamp,
  updateDoc,
} from 'firebase/firestore';

const PROJECT_ID = 'demo-ledgerpulse';
const ALICE = 'ledgerpulse-user-a';
const BOB = 'ledgerpulse-user-b';
const EVENT_ID = '123e4567-e89b-42d3-a456-426614174000';
const DEVICE_ID = '123e4567-e89b-42d3-a456-426614174001';
const PARENT_ID = '123e4567-e89b-42d3-a456-426614174002';
const GROUP_ID = '223e4567-e89b-42d3-a456-426614174000';
const INVITATION_ID = '323e4567-e89b-42d3-a456-426614174000';
const PROPOSAL_ID = '423e4567-e89b-42d3-a456-426614174000';
const ENTRY_ID = '523e4567-e89b-42d3-a456-426614174000';

let testEnvironment;

function eventPath(uid, eventId = EVENT_ID) {
  return `users/${uid}/syncEvents/${eventId}`;
}

function validEvent(uid, eventId = EVENT_ID, overrides = {}) {
  return {
    eventId,
    uid,
    deviceId: DEVICE_ID,
    entityType: 'account',
    entityId: 'account-1',
    operation: 'upsert',
    schemaVersion: 1,
    clientCreatedAt: 1_700_000_000_000,
    payload: { name: 'Cash' },
    serverCreatedAt: serverTimestamp(),
    ...overrides,
  };
}

function verifiedDb(uid) {
  return testEnvironment.authenticatedContext(uid, {
    email_verified: true,
  }).firestore();
}

async function seedGroup(members = [
  { uid: ALICE, role: 'owner', displayName: 'Alice' },
  { uid: BOB, role: 'member', displayName: 'Bob' },
]) {
  await testEnvironment.withSecurityRulesDisabled(async (context) => {
    const db = context.firestore();
    const active = members.filter((member) => (member.status ?? 'active') === 'active');
    await setDoc(doc(db, `groups/${GROUP_ID}`), {
      ownerUid: ALICE,
      memberUids: active.filter((member) => member.uid).map((member) => member.uid),
      activeMemberCount: active.length,
      name: 'LedgerPulse Test Group',
      currencyCode: 'USD',
      minorUnitScale: 2,
      status: 'active',
      createdAt: Timestamp.now(),
      updatedAt: Timestamp.now(),
    });

    for (const member of members) {
      const memberId = member.memberId ?? member.uid;
      await setDoc(doc(db, `groups/${GROUP_ID}/members/${memberId}`), {
        uid: member.uid ?? null,
        displayName: member.displayName ?? 'Member',
        memberKind: member.memberKind ?? 'account',
        role: member.role ?? 'member',
        status: member.status ?? 'active',
        createdBy: ALICE,
        createdAt: Timestamp.now(),
      });
    }
  });
}

async function seedInvitation() {
  await testEnvironment.withSecurityRulesDisabled(async (context) => {
    await setDoc(
      doc(context.firestore(), `groups/${GROUP_ID}/invitations/${INVITATION_ID}`),
      {
        inviteeEmail: 'guest@example.com',
        targetManualMemberId: null,
        role: 'member',
        status: 'pending',
        createdBy: ALICE,
        createdAt: Timestamp.now(),
        expiresAt: Timestamp.fromMillis(Date.now() + 60 * 60 * 1000),
      },
    );
  });
}

async function seedProposal() {
  await testEnvironment.withSecurityRulesDisabled(async (context) => {
    await setDoc(
      doc(context.firestore(), `groups/${GROUP_ID}/proposals/${PROPOSAL_ID}`),
      {
        type: 'expense',
        createdBy: BOB,
        amountMinor: 100,
        currencyCode: 'USD',
        description: 'Shared meal',
        paidByMemberId: BOB,
        splitAmounts: { [BOB]: 100 },
        status: 'pending',
        createdAt: Timestamp.now(),
      },
    );
  });
}


before(async () => {
  const rules = await readFile(
    new URL('../firestore.rules', import.meta.url),
    'utf8',
  );
  testEnvironment = await initializeTestEnvironment({
    projectId: PROJECT_ID,
    firestore: { rules },
  });
});

after(async () => {
  await testEnvironment?.cleanup();
});

beforeEach(async () => {
  await testEnvironment.clearFirestore();
});

test('unauthenticated clients cannot read a private sync stream', async () => {
  const db = testEnvironment.unauthenticatedContext().firestore();
  await assertFails(getDoc(doc(db, eventPath(ALICE))));
});

test('unverified users cannot read or create sync events', async () => {
  const db = testEnvironment.authenticatedContext(ALICE, {
    email_verified: false,
  }).firestore();
  await assertFails(getDoc(doc(db, eventPath(ALICE))));
  await assertFails(setDoc(doc(db, eventPath(ALICE)), validEvent(ALICE)));
});

test('a verified user can create and read their own valid sync event', async () => {
  const db = verifiedDb(ALICE);
  const reference = doc(db, eventPath(ALICE));
  await assertSucceeds(setDoc(reference, validEvent(ALICE)));
  const snapshot = await assertSucceeds(getDoc(reference));
  assert.equal(snapshot.exists(), true);
  assert.equal(snapshot.data().uid, ALICE);
});

test('a user cannot read another user\'s sync event', async () => {
  const aliceDb = verifiedDb(ALICE);
  await assertSucceeds(
    setDoc(doc(aliceDb, eventPath(ALICE)), validEvent(ALICE)),
  );

  const bobDb = verifiedDb(BOB);
  await assertFails(getDoc(doc(bobDb, eventPath(ALICE))));
});

test('sync events are immutable after creation', async () => {
  const db = verifiedDb(ALICE);
  const reference = doc(db, eventPath(ALICE));
  await assertSucceeds(setDoc(reference, validEvent(ALICE)));
  await assertFails(updateDoc(reference, { 'payload.name': 'Changed' }));
  await assertFails(deleteDoc(reference));
});

test('event uid must match the authenticated path owner', async () => {
  const db = verifiedDb(ALICE);
  await assertFails(
    setDoc(doc(db, eventPath(ALICE)), validEvent(BOB)),
  );
});

test('event and device identifiers must be UUID v4 values', async () => {
  const db = verifiedDb(ALICE);
  await assertFails(
    setDoc(
      doc(db, eventPath(ALICE)),
      validEvent(ALICE, EVENT_ID, { deviceId: 'not-a-uuid' }),
    ),
  );
  await assertFails(
    setDoc(
      doc(db, eventPath(ALICE)),
      validEvent(ALICE, EVENT_ID, { eventId: 'not-a-uuid' }),
    ),
  );
});

test('duplicate causal parent IDs are rejected', async () => {
  const db = verifiedDb(ALICE);
  await assertFails(
    setDoc(
      doc(db, eventPath(ALICE)),
      validEvent(ALICE, EVENT_ID, {
        baseEventIds: [PARENT_ID, PARENT_ID],
      }),
    ),
  );
});

test('client-supplied timestamps cannot replace the server timestamp', async () => {
  const db = verifiedDb(ALICE);
  await assertFails(
    setDoc(
      doc(db, eventPath(ALICE)),
      validEvent(ALICE, EVENT_ID, { serverCreatedAt: 1_700_000_000_000 }),
    ),
  );
});

test('built-in currency codes cannot be re-added as custom currencies', async () => {
  const db = verifiedDb(ALICE);
  await assertFails(
    setDoc(
      doc(db, eventPath(ALICE)),
      validEvent(ALICE, EVENT_ID, {
        entityType: 'currency',
        entityId: 'USD',
        payload: {
          code: 'USD',
          name: 'US Dollar',
          localizedName: 'US Dollar',
          symbol: '$',
          minorUnitScale: 2,
          isActive: true,
          displayOrder: 1,
          createdAt: 1_700_000_000_000,
        },
      }),
    ),
  );
});

test('a valid custom currency event is accepted', async () => {
  const db = verifiedDb(ALICE);
  await assertSucceeds(
    setDoc(
      doc(db, eventPath(ALICE)),
      validEvent(ALICE, EVENT_ID, {
        entityType: 'currency',
        entityId: 'CAD',
        payload: {
          code: 'CAD',
          name: 'Canadian Dollar',
          localizedName: 'الدولار الكندي',
          symbol: '$',
          minorUnitScale: 2,
          isActive: true,
          displayOrder: 100,
          createdAt: 1_700_000_000_000,
        },
      }),
    ),
  );
});

test('unlisted cloud data paths remain denied by default', async () => {
  const db = verifiedDb(ALICE);
  await assertFails(getDoc(doc(db, `users/${ALICE}/privateProfile/main`)));
});

test('active members can read a group but outsiders cannot', async () => {
  await seedGroup();
  const aliceDb = verifiedDb(ALICE);
  await assertSucceeds(getDoc(doc(aliceDb, `groups/${GROUP_ID}`)));

  const outsiderDb = verifiedDb('ledgerpulse-outsider');
  await assertFails(getDoc(doc(outsiderDb, `groups/${GROUP_ID}`)));
});

test('removed members lose group and member-list access', async () => {
  await seedGroup([
    { uid: ALICE, role: 'owner', displayName: 'Alice' },
    { uid: BOB, role: 'member', status: 'removed', displayName: 'Bob' },
  ]);
  const bobDb = verifiedDb(BOB);
  await assertFails(getDoc(doc(bobDb, `groups/${GROUP_ID}`)));
  await assertFails(
    getDoc(doc(bobDb, `groups/${GROUP_ID}/members/${ALICE}`)),
  );
});

test('only group managers can read pending invitations', async () => {
  await seedGroup();
  await seedInvitation();

  const aliceDb = verifiedDb(ALICE);
  const bobDb = verifiedDb(BOB);
  const invitation = `groups/${GROUP_ID}/invitations/${INVITATION_ID}`;
  await assertSucceeds(getDoc(doc(aliceDb, invitation)));
  await assertFails(getDoc(doc(bobDb, invitation)));
});

test('only group managers can create invitations', async () => {
  await seedGroup();
  const invitation = `groups/${GROUP_ID}/invitations/${INVITATION_ID}`;
  const data = {
    inviteeEmail: 'guest@example.com',
    targetManualMemberId: null,
    role: 'member',
    status: 'pending',
    createdBy: ALICE,
    createdAt: serverTimestamp(),
    expiresAt: Timestamp.fromMillis(Date.now() + 60 * 60 * 1000),
  };

  await assertSucceeds(setDoc(doc(verifiedDb(ALICE), invitation), data));
  await assertFails(
    setDoc(doc(verifiedDb(BOB), `groups/${GROUP_ID}/invitations/623e4567-e89b-42d3-a456-426614174000`), {
      ...data,
      createdBy: BOB,
    }),
  );
});

test('active members can create their own valid expense proposals', async () => {
  await seedGroup();
  const proposal = {
    type: 'expense',
    createdBy: BOB,
    amountMinor: 100,
    currencyCode: 'USD',
    description: 'Shared meal',
    paidByMemberId: BOB,
    splitAmounts: { [BOB]: 100 },
    status: 'pending',
    createdAt: serverTimestamp(),
  };

  await assertSucceeds(
    setDoc(
      doc(verifiedDb(BOB), `groups/${GROUP_ID}/proposals/${PROPOSAL_ID}`),
      proposal,
    ),
  );
});

test('non-members cannot create group proposals', async () => {
  await seedGroup();
  const proposal = {
    type: 'expense',
    createdBy: 'ledgerpulse-outsider',
    amountMinor: 100,
    currencyCode: 'USD',
    description: 'Shared meal',
    paidByMemberId: 'ledgerpulse-outsider',
    splitAmounts: { 'ledgerpulse-outsider': 100 },
    status: 'pending',
    createdAt: serverTimestamp(),
  };

  await assertFails(
    setDoc(
      doc(verifiedDb('ledgerpulse-outsider'), `groups/${GROUP_ID}/proposals/${PROPOSAL_ID}`),
      proposal,
    ),
  );
});

test('ordinary members cannot approve or reject proposals', async () => {
  await seedGroup();
  await seedProposal();
  await assertFails(
    updateDoc(
      doc(verifiedDb(BOB), `groups/${GROUP_ID}/proposals/${PROPOSAL_ID}`),
      {
        status: 'rejected',
        decidedBy: BOB,
        decidedAt: serverTimestamp(),
      },
    ),
  );
});

test('group managers can reject pending proposals', async () => {
  await seedGroup();
  await seedProposal();
  await assertSucceeds(
    updateDoc(
      doc(verifiedDb(ALICE), `groups/${GROUP_ID}/proposals/${PROPOSAL_ID}`),
      {
        status: 'rejected',
        decidedBy: ALICE,
        decidedAt: serverTimestamp(),
      },
    ),
  );
});

test('admins cannot promote another member to admin', async () => {
  const CAROL = 'ledgerpulse-user-c';
  await seedGroup([
    { uid: ALICE, role: 'owner', displayName: 'Alice' },
    { uid: BOB, role: 'admin', displayName: 'Bob' },
    { uid: CAROL, role: 'member', displayName: 'Carol' },
  ]);

  await assertFails(
    updateDoc(
      doc(verifiedDb(BOB), `groups/${GROUP_ID}/members/${CAROL}`),
      {
        role: 'admin',
        status: 'active',
        updatedBy: BOB,
        updatedAt: serverTimestamp(),
      },
    ),
  );
});

test('only the group owner can promote a member to admin', async () => {
  const CAROL = 'ledgerpulse-user-c';
  await seedGroup([
    { uid: ALICE, role: 'owner', displayName: 'Alice' },
    { uid: CAROL, role: 'member', displayName: 'Carol' },
  ]);

  await assertSucceeds(
    updateDoc(
      doc(verifiedDb(ALICE), `groups/${GROUP_ID}/members/${CAROL}`),
      {
        role: 'admin',
        status: 'active',
        updatedBy: ALICE,
        updatedAt: serverTimestamp(),
      },
    ),
  );
});

test('manual participants cannot be promoted to admin', async () => {
  const MANUAL_ID = '623e4567-e89b-42d3-a456-426614174001';
  await seedGroup([
    { uid: ALICE, role: 'owner', displayName: 'Alice' },
    { uid: BOB, role: 'admin', displayName: 'Bob' },
    {
      memberId: MANUAL_ID,
      uid: null,
      memberKind: 'manual',
      role: 'member',
      displayName: 'Manual Participant',
    },
  ]);

  await assertFails(
    updateDoc(
      doc(verifiedDb(BOB), `groups/${GROUP_ID}/members/${MANUAL_ID}`),
      {
        role: 'admin',
        status: 'active',
        updatedBy: BOB,
        updatedAt: serverTimestamp(),
      },
    ),
  );
});

test('group managers cannot write an arbitrary balance without an approved entry', async () => {
  await seedGroup();
  await assertFails(
    setDoc(
      doc(verifiedDb(ALICE), `groups/${GROUP_ID}/balances/${BOB}`),
      {
        memberId: BOB,
        balanceMinor: 500,
        updatedAt: serverTimestamp(),
        lastEntryId: ENTRY_ID,
      },
    ),
  );
});

test('ordinary members cannot update group balances', async () => {
  await seedGroup();
  await testEnvironment.withSecurityRulesDisabled(async (context) => {
    await setDoc(
      doc(context.firestore(), `groups/${GROUP_ID}/balances/${BOB}`),
      {
        memberId: BOB,
        balanceMinor: 0,
        updatedAt: Timestamp.now(),
      },
    );
  });

  await assertFails(
    updateDoc(
      doc(verifiedDb(BOB), `groups/${GROUP_ID}/balances/${BOB}`),
      {
        balanceMinor: 100,
        updatedAt: serverTimestamp(),
      },
    ),
  );
});
