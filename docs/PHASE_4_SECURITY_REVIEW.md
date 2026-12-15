# LedgerPulse Phase 4 — Security Review and Protection Policy

Status: static source review recorded on 2026-12-15. This is an engineering review of the current source and Firestore rules, not a penetration-test report, compliance certification, or proof that the system is vulnerability-free.

## Review scope

Reviewed the phase 4 group repository, group split and balance calculators, group screens, Firestore security rules, indexes, and the phase 4 delivery/security policy.

The implementation is designed with reference to relevant OWASP MASVS/ASVS principles: deny-by-default authorization, server-enforced access control, least privilege, input validation, data minimization, immutable financial records, and explicit security prerequisites. No OWASP certification or formal conformance assessment is claimed.

## Finding addressed during this review

### Manual participants could be assigned an account-management role

A manual participant has no authenticated UID and is only a participant record. The UI nevertheless exposed the owner-only “Make admin” action for manual participants, and the Firestore member update rule did not explicitly prohibit the role value.

Remediation committed to this branch:
- Hide promotion/demotion actions for manual participants.
- Reject attempts in GroupRepository.updateMember to assign a non-member role to a manual participant.
- Enforce the same restriction in Firestore rules, so a modified client cannot bypass the UI or repository check.

The owner role is also rejected by the repository update method; Firestore rules already protect the owner record.

## Access-control policy

- All group operations require a signed-in Firebase account with a verified email.
- Firestore rules are the authoritative authorization boundary; client-side role checks are for usability only.
- Group roles are owner, admin, and member. Only the owner can promote/demote admins. Admins cannot change roles.
- Manual participants are non-authenticated records and always have the member role. They cannot sign in, administer a group, or access any private ledger.
- Linked accounts are tied to Firebase UID and can only join through a pending, unexpired invitation sent to the same verified email.
- Invitations are single-use, expire after seven days, and are accepted atomically with membership changes. The email field is removed after acceptance.
- Membership is limited to 50 active participants. Removal blocks future server-authorized access; it does not erase data already downloaded to a device cache.
- The Firestore catch-all rule denies all unspecified document paths.
- No member, including an admin, can read another user's private accounts, budgets, or personal transactions.

## Money and ledger protection policy

1. Amounts are stored as integer minor units. Floating-point values are not used for group money calculations.
2. Amounts must be positive, within the safe integer range, and use the group's fixed currency and minor-unit precision.
3. Equal splits are deterministic; custom allocations must sum exactly to the expense amount. Weighted allocation uses largest-remainder distribution with stable tie-breaking.
4. A group uses one currency. Cross-currency group entries and automatic exchange-rate conversion are prohibited in this phase.
5. Expenses and settlements begin as pending proposals and do not affect balances until approved by an owner or admin.
6. Approval validates participant status, allocation totals, settlement direction, and safe resulting integer balances. Proposal transition, approved immutable entry, and balance updates are written in one Firestore transaction.
7. An approved financial entry cannot be edited or deleted. Corrections must not overwrite history. A dedicated audited adjustment workflow is not part of phase 4.
8. Repeated approval is rejected after a proposal leaves pending status.
9. A settlement is a recorded obligation/payment assertion entered by users. LedgerPulse does not hold money, initiate transfers, connect to banks, or independently verify that cash or a bank transfer occurred.
10. Group balances are obligations between participants, not bank balances or stored funds.

## Privacy and personal-data policy

- Private personal finance data remains in the user's private ledger namespace and is never copied into a shared group.
- A manual participant stores only a display name and internal participant ID.
- A linked participant stores a Firebase UID and display name; the linked participant does not grant group members access to that user's private ledger.
- Pending invitation email addresses are restricted to managers and the matching verified invitee. They are deleted from the invitation document on acceptance; expired invitations can be cleaned up.
- Group names, participant names, and descriptions must not contain email addresses, phone numbers, passwords, authentication tokens, bank/card details, government identifiers, or other unnecessary sensitive information.
- Group members can read group-level activity, member display names, proposals, approved entries, and balances. This is intentional shared-group data, not private personal-ledger data.
- Removed members are denied future server reads and writes by the rules. Previously synchronized Firestore cache data may remain on their device; remote revocation is not retroactive erasure.
- Approved ledger history and balance records are retained to preserve financial accountability, including records for former participants with outstanding balances. A user-facing group data deletion/export workflow is not included in phase 4.
- Exported personal backups and the local SQLite database are not app-level encrypted by this phase. Users must protect device access and backup files; encryption remains a production-readiness requirement.

## Residual risks and production gates

| Risk | Current boundary | Required follow-up |
|---|---|---|
| Client-side accounting trust | Firestore rules validate structure, roles, proposal linkage, bounds, and immutability, but cannot independently recompute arbitrary split sums and balance deltas. A malicious or compromised manager client may forge an aggregate balance or approve a financially invalid entry. | Before handling material/high-value obligations, add a trusted server-side accounting validator. This is outside the Firebase Spark-only phase 4 scope. |
| Manager self-approval | Owner/admin approval is enforced, but the same manager may submit and approve a proposal. | Consider maker-checker approval (a different manager) before production or use with significant amounts. |
| Local data at rest | SQLite and exported backup files are not app-encrypted. | Add encrypted local storage and encrypted backup handling; protect keys with platform secure storage. |
| Revoked-member cache | Firestore rules prevent future server access but cannot erase data already cached on a device. | Define and implement cache-clearing/revocation behavior, and explain its limits in privacy notices. |
| Authentication hardening | The client currently checks an eight-character password minimum; this is not a server-enforced policy. MFA and reauthentication for sensitive actions are not implemented. | Configure Firebase Authentication password policy; assess MFA and reauthentication for approvals and role changes. |
| App Check | Debug/release providers are selected in source, but enforcement is a Firebase Console setting. | Register the final Android app, configure Play Integrity, monitor valid traffic, then enable enforcement. |
| Invitation abuse | Invitations are role-restricted, email-bound, and time-limited, but no trusted per-manager rate limiter exists on Spark. | Monitor quotas and add a trusted rate-limited backend if abuse becomes material. |
| Offline approval | Group approval and invitation acceptance require a live connection. | Keep these actions online-only; do not queue financial approvals offline. |
| Security verification | Rules/indexes and new tests have not been run in the Firebase Emulator; Flutter analysis, code generation, widget tests, concurrency tests, and penetration tests have not been run. | Complete the verification checklist below before release. |

## Required verification before production

- Test unauthenticated and unverified access, non-member reads, cross-group access, role escalation, manual-member admin promotion, invitation replay/expiry/email mismatch, and membership revocation in Firebase Emulator.
- Test proposal tampering, duplicate/concurrent approval, invalid split totals, inactive participants, settlement overpayment, and attempts to update/delete approved entries.
- Test the 50-member boundary and concurrent add/remove/link operations.
- Run Dart formatting, Drift code generation, Flutter analysis, all unit/widget tests, and a debug APK build on the target Windows environment.
- Verify Firestore rules and indexes against a dedicated test Firebase project before deployment.
- Configure App Check and Firebase Authentication hardening in the Console.
- Complete local database encryption, encrypted backup, cache revocation, and privacy-notice work before production.
- Perform a focused security assessment/penetration test before public release.

## Review conclusion

The source provides meaningful baseline controls: verified identity, server-enforced group membership and roles, deny-by-default Firestore paths, bounded data, one-time email-bound invitations, exact integer arithmetic, atomic approval transactions, and immutable approved entries.

It is not accurate to call the system vulnerability-free or production-secure yet. In particular, the Firebase Spark-only design has no trusted server-side accounting engine, local data encryption is absent, and emulator/runtime/security testing remains outstanding. These are explicit release gates, not hidden assumptions.
