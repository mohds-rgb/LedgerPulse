# Phase 8 — Group financial trust-boundary audit

> Status: source/rules review only. No Firestore rules, balances, proposals, or production data were changed. Emulator and adversarial tests remain deferred. This audit is not a claim of exploit execution or test verification.

## 1. Executive finding

**LP-SEC-01 remains a release blocker.** Group expense splitting and settlement arithmetic is calculated by the Flutter client in `GroupRepository.decideProposal()`, while the current Firestore Rules authorize a group manager to write bounded balance values associated with an approved entry without proving that the new balance equals the previous balance plus the mathematically correct delta.

The client contains useful validation, but a modified client can bypass it. Firestore Rules currently establish authorization and structural relationships, not a trusted financial calculation.

Therefore group balances and settlements must remain informational only and must not be represented as authoritative real-money accounting.

## 2. Exact source evidence

### Client-side arithmetic

File: `lib/features/groups/data/group_repository.dart`

- `submitExpenseProposal()` calls `GroupSplitCalculator.validateExact()` before writing a proposal.
- `submitSettlementProposal()` validates a positive bounded amount.
- `decideProposal()` reads the proposal, checks participant membership, calculates balance deltas with `BigInt`, checks the safe integer range, and writes the resulting balance documents in a Firestore transaction.
- These checks execute in the distributed client application. They are not a trusted boundary against a modified client.

### Firestore Rules authorization

File: `firestore.rules`

- `balanceEntryIncludesMember()` (around lines 155 onward) checks that an approved entry and its proposal are linked, approved by the current actor, and that the member appears in the expense payer/split or settlement endpoints.
- `/groups/{groupId}/balances/{memberId}` allows a `groupManager` to create/update a bounded integer `balanceMinor` if `balanceEntryIncludesMember()` accepts the referenced entry (around lines 492–542).
- Those balance rules do not compare the requested new balance with the prior balance and the entry's mathematically required delta.
- Proposal creation checks that an expense has a map with a bounded number of keys and includes its payer, but the rules do not prove that every split value is a non-negative integer, that all allocations sum exactly to `amountMinor`, or that every referenced participant is an eligible active ledger member (around lines 599–627).
- Approved-entry creation ties the entry fields back to the proposal and requires the payer to be present, but does not independently recompute the split total or verify all participant identities (around lines 642–678).

## 3. Security consequence

A caller with an authorized manager role can potentially submit structurally valid proposal/entry/balance writes that satisfy the current Rules relationships while supplying a balance value that was not derived from the previous balance and the approved financial event. This can cause incorrect displayed balances even though the normal Flutter workflow calculates them correctly.

This is a trust-boundary weakness, not proof that an actual user has exploited the project. No production data was accessed or modified.

## 4. Why a client-only patch is insufficient

- Additional Dart validation improves normal UX but cannot constrain a hostile client.
- Hiding or disabling manager UI actions does not change Firestore authorization.
- A more restrictive rule set may enforce individual structural invariants, but the complete event-to-balance calculation, membership identity mapping, and replay/reconciliation semantics need a formally specified invariant and adversarial emulator coverage.
- A trusted backend would provide a stronger computation boundary, but no such service is present in the inspected tree. Do not assume Cloud Functions or another hosting product is free or enabled under the approved cost policy.

## 5. Required remediation decision and acceptance criteria

The product must choose one of these safe directions before this gate can close:

### Option A — Keep group finance informational

- Do not present group balances/settlements as debts that users should pay or collect.
- Keep explicit disclosures visible wherever balances and settlements appear.
- Do not claim accounting-grade accuracy or real-value settlement support.
- Consider disabling financial actions if the remaining UX could still reasonably be interpreted as a payment obligation.
- Record the scope restriction as an owner-approved release boundary.

### Option B — Implement trusted financial validation

A trusted authority must validate every proposed event and atomically derive balances from immutable approved events. Acceptance criteria:

1. Validate amount bounds, currency consistency, exact split keys/values, split sum, payer inclusion, active participant identity, and linked-manual-member identity.
2. Derive each balance delta from the event type and validated event payload; never accept a client-supplied resulting balance as authoritative.
3. Atomically append the immutable approved event and update/rebuild balances with an idempotency key.
4. Reject replay, duplicate approval, stale membership, removed participant, malformed split, unsupported currency, and concurrent approval.
5. Reconcile materialized balances from the complete event history and detect drift.
6. Prevent mobile clients from directly writing authoritative balances or approved entries outside the trusted workflow.
7. Verify the backend's hosting, operations, monitoring, and expected cost against the free-only policy before implementation.
8. Add adversarial Firestore emulator tests for direct forged writes and concurrent clients, followed by full verification at the deferred checkpoint.

## 6. Immediate disposition

- [x] Reviewed group client repository and Firestore Rules source.
- [x] Identified that client arithmetic is not independently enforced by Firestore Rules.
- [x] Preserved the informational-only product restriction in the release risk assessment.
- [ ] Trusted server-side financial validator — not implemented.
- [ ] Adversarial emulator tests — deferred, not run in this work session.
- [ ] Owner decision between Option A and Option B — unresolved.
- [ ] Production release approval — NOT GRANTED.

**Gate: OPEN / NO-GO for real-value group finance.**