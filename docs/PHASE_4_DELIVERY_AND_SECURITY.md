# LedgerPulse Phase 4 — delivery and security policy

Status: source implementation committed to `phase-4-groups-splits-settlements`. This document records the intended behavior and the security boundary. It is not a claim that the app has passed runtime tests or a penetration test.

## Delivered scope

- Shared groups are stored under a separate Firestore `groups/{groupId}` namespace. They are not written into a user's private `users/{uid}/syncEvents` stream.
- A group has one immutable owner identity, a bounded name, one currency and its minor-unit precision, and a maximum of 50 active members.
- Membership supports both:
  - Manual members: a display name only; no email, phone number, login, or personal ledger access.
  - Linked accounts: verified Firebase accounts joined through a one-time invitation restricted to the invited email.
- Invitations expire after seven days. The invitee must be signed in with a verified email. Acceptance is a transaction that consumes the invitation, creates the membership record, and updates group membership atomically.
- The invitee email is removed from the invitation document after successful acceptance. Expired invitations can be removed by a group manager.
- Roles are owner, admin, and member. Only the owner can promote or demote admins. Owners and admins can manage manual members and invitations. The owner cannot be removed.
- Expenses and settlements are submitted as pending proposals. A proposal does not affect balances until an owner or admin approves it.
- Expenses support deterministic equal splits and exact custom minor-unit allocations. The split calculator also provides a weighted allocation primitive with deterministic largest-remainder handling.
- Settlements are recorded as proposals and affect balances only after approval. Owners/admins can record expenses or settlements on behalf of manual participants; linked account members can submit their own requests.
- Approved entries are immutable. Updates and deletes are denied; proposal decisions are recorded separately and the approved entry is linked to the approved proposal in the same Firestore transaction.
- Balance aggregates are updated in the same transaction as each approved immutable entry, using integer minor units only. Settlement approval rechecks the current debtor/creditor aggregate balances and rejects payments that exceed either side's outstanding net balance. No floating-point arithmetic or automatic currency conversion is used.
- Firestore query indexes are declared in `firestore.indexes.json` and registered in `firebase.json`.

## Roles and permissions

| Capability | Owner | Admin | Member | Manual member |
|---|---:|---:|---:|---:|
| Read group and approved group activity | Yes | Yes | Yes | No app access |
| Add manual members | Yes | Yes | No | No |
| Invite verified accounts | Yes | Yes | No | No |
| Approve/reject expense and settlement proposals | Yes | Yes | No | No |
| Promote/demote admins | Yes | No | No | No |
| Remove non-owner members | Yes | Yes | No | No |
| Write approved ledger entries directly | Through approval workflow | Through approval workflow | No | No |
| Access a member's private ledger | No | No | No | No |

A manual member is a participant record, not an authenticated identity. A linked account is bound to its Firebase UID. A manual participant is never automatically merged with an account based on a matching display name or email.

## Money-protection policy

1. Store amounts as integer minor units. Currency precision is fixed when a group is created.
2. Reject zero, negative, out-of-range, or non-integer amounts.
3. Require exact custom split allocations to sum to the expense amount. Equal splits distribute remainder units deterministically by sorted member ID.
4. Keep each group in one currency. Cross-currency group expenses and implicit exchange-rate conversions are not supported in this phase.
5. A proposal is not a booked group entry. Only an authorized manager's approval creates the immutable approved entry.
6. Approval validates that split participants still exist and are active, that allocations are non-negative, and that the allocation sum exactly matches the expense amount.
7. Approval and proposal status transition occur in one Firestore transaction. Repeated approval attempts fail once the proposal is no longer pending.
8. Never overwrite or delete an approved financial entry. A dedicated audited correction/adjustment workflow is not included in this phase; do not improvise a correction by changing or deleting the original record.
9. Group balances are records of obligations between participants. LedgerPulse does not move money, hold funds, connect to banks, or confirm that an external payment actually occurred.
10. No exchange rate is invented or fetched. Currency conversion is not applied to group balances.

## Privacy and data minimization

- Personal financial accounts, budgets, and transactions remain in the existing private ledger namespace and are not exposed to group members.
- Group members can see only the group-level records intended for all active members: member display names, proposals, approved entries, balances, and the pseudonymous Firebase UIDs used in the group's membership index. Firebase UIDs are identifiers, not authentication credentials.
- Manual members have only a display name and internal group member ID.
- Linked account records store the Firebase UID and display name, not the account's personal transaction history.
- Invitation email addresses are visible only to group managers and the matching verified invitee while the invitation is pending. The email field is removed on successful acceptance.
- Expired invitations should be cleaned up. No email address should be copied into group names, proposal descriptions, or member display names.
- Removing a member changes the authoritative membership status and account membership index in one batch. Firestore rules then deny that member's future group reads and writes.
- Do not place passwords, authentication tokens, bank details, card numbers, or government identifiers in group fields.

## Security controls in source

- Verified Firebase identity is required for all group operations.
- Every group read/write is checked against the authoritative active membership document and role, not merely a client-side screen state.
- Group data paths are explicit. The final catch-all Firestore rule continues to deny all other paths.
- Invitation acceptance is email-bound, one-time, time-limited, and atomic.
- Group membership is capped at 50 active members in the security rules; the group count and member record must change together.
- Pending proposals cannot be changed by ordinary members after creation. Only managers can decide them.
- The approved entry must match the approved proposal's type, amount, currency, description, and participant allocation fields.
- Approved entries cannot be updated or deleted.
- UUID v4 IDs are used for group, manual-member, invitation, proposal, and approved-entry identifiers.
- Active group and member lists are bounded at 50; pending proposals are limited to 100 and the visible activity feed to the latest 200 entries. Balance documents are one per participant (including former participants with outstanding balances).
- The existing personal-ledger sync rules and event stream remain separate and unchanged in purpose.

## Important residual risks and prerequisites

1. **No trusted server-side accounting engine.** Firebase Spark does not provide a trusted Cloud Functions backend in this zero-cost design. Firestore Rules can validate membership, roles, schemas, bounds, approval linkage, and immutability, but they cannot conveniently sum an arbitrary map of up to 50 split allocations. The trusted manager client validates exact sums and applies the corresponding integer balance deltas before approval. Firestore Rules bind each balance change to an approved entry that includes that member, but cannot independently verify the arithmetic delta or sum an arbitrary split map. A malicious or compromised manager client can bypass those client-side calculations. For stronger protection against malicious managers, a trusted server-side validator is required; that is outside the current zero-cost scope.
2. **No end-to-end encryption.** Firestore Rules are access control, not encryption. The Firebase project and authorized group members can read the group data they are permitted to access.
3. **Local database encryption is not included.** Existing SQLite data and exported backups are not app-level encrypted by this phase. Device security and private backup handling remain important.
4. **App Check enforcement is a Firebase Console prerequisite.** The source activates the debug provider for debug builds and Play Integrity for release builds, but enforcement must be configured and monitored in the Firebase Console after the final Android app is registered.
5. **Firebase is not configured in the repository yet.** `firebase_options.dart` remains a deliberate placeholder and `LEDGERPULSE_FIREBASE_ENABLED` defaults to false. The Groups screen remains unavailable until Firebase setup is completed.
6. **Rules and indexes have not been deployed or exercised in the Firebase Emulator.** The owner must deploy them only after reviewing the Firebase project and confirming it is the intended project.
7. **No penetration test, concurrency test, emulator test, Flutter analysis, or widget test was run as part of this source delivery.** The new split-calculator tests are authored but not executed.
8. **Group approval requires connectivity.** Firestore streams can display cached data, but transaction-based invitation acceptance and proposal approval require a live server connection. This phase does not implement a durable offline queue for group approvals.
9. **Historical participant growth.** Balance records are retained for removed participants so outstanding amounts are not silently lost. The balance collection can therefore grow over the lifetime of a group; its read cost grows with the number of distinct participants, not the number of expenses.
10. **No automatic invite delivery.** The app displays Group ID and Invitation ID for the inviter to share privately. It does not send email or SMS.
11. **No actual payment settlement.** A settlement record is an approved user-entered record, not proof of a bank transfer or cash payment.
12. **Local Firestore cache retention.** Removing a member blocks future server-authorized access, but Firestore may retain data previously synchronized to that device's local cache. This phase does not implement secure cache purging on membership revocation; do not treat remote access revocation as retroactive erasure of already downloaded data.
13. **Authentication hardening.** The current app uses email/password and checks an eight-character minimum in the client UI; that client check is not a server-enforced password policy. MFA and reauthentication for manager approvals/role changes are not implemented. Configure Firebase Authentication's password policy and consider MFA/reauthentication before production use.
14. **Invitation rate limiting.** Invitations are role-restricted, email-bound, and time-limited, but there is no trusted per-manager rate limiter in the Firebase Spark architecture. A compromised manager account could create many invitation records; monitor quotas and add a trusted rate-limited backend if this becomes a real abuse vector.
15. **Existing account identity merge.** A manual participant can be linked to a verified account that is not already a separate member of that group. Merging a manual participant with an account that already has a separate group membership is intentionally blocked; it needs a dedicated, audited balance/history reconciliation workflow rather than an automatic merge.

## Deferred verification checklist

- Deploy `firestore.rules` and `firestore.indexes.json` to a dedicated Firebase test project.
- Run Firebase Emulator tests for unauthenticated access, unverified users, non-member reads, cross-group access, role escalation, invitation replay, expired invitation, member removal, proposal tampering, double approval, and immutable-entry updates/deletes.
- Test the 50-member boundary and concurrent membership changes.
- Test equal and custom split allocations, including one-minor-unit remainders, zero shares, mismatched totals, large safe integers, and inactive participants.
- Run `dart format`, `flutter analyze`, Drift code generation, all unit/widget tests, and a debug APK build on the owner's Windows environment.
- Configure App Check and observe valid release traffic before enabling enforcement.
- Review local database encryption and encrypted backup requirements before production release.
