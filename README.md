# LedgerPulse

**LedgerPulse** is a personal finance and budgeting application focused on helping people organize accounts, track transactions, manage budgets, and work with multiple currencies.

The project is being developed with an emphasis on reliable financial data handling, offline-capable workflows, synchronization safety, and a zero-cost MVP approach.

> **Development status:** LedgerPulse is under active development. It is not yet a production-ready release. Build, device, Firebase configuration, synchronization, and release checks remain part of the planned verification work.

## Project goals

- Keep accounts, transactions, and budgets organized in one place.
- Support accurate monetary calculations across currencies.
- Allow exchange rates to be entered manually rather than relying on unverified automatic rates.
- Preserve the financial meaning of historical transactions when currency settings or exchange rates change.
- Build dependable local data handling and a synchronization workflow designed to tolerate retries and connectivity interruptions.
- Keep the MVP within free service tiers wherever possible.

## Main capabilities in development

- **Accounts and transactions:** organize financial accounts and record income and expenses.
- **Budgets:** create and review spending limits.
- **Multi-currency foundation:** currency metadata, currency-aware formatting, and exact monetary conversion.
- **Manual exchange rates:** represent rates as rational numerator/denominator values, with their direction and effective time recorded.
- **Cross-currency transfers:** record transfers using a deliberately selected rate and preserve the applied rate and converted amount with the linked ledger entries.
- **Currency and rate synchronization:** synchronize custom currency definitions and manual rate history through durable, validated cloud events and cloud archives.
- **Shared groups:** create private groups with manual participants, verified account invitations, and secure manual-to-account linking that preserves ledger history, with owner/admin/member permissions.
- **Expense splits and settlements:** support deterministic equal splits, exact custom allocations, pending approvals, immutable approved entries, and group balance calculations.
- **Financial insights:** review six-month income/expense trends, current-month category spending, and currency-separated account balances.
- **Survival Mode:** explore essential-spending runway and discretionary-reduction scenarios using recent local spending history.
- **Group security:** keep shared group records separate from each user's private ledger; enforce membership and role checks in Firestore Rules.
- **Localization & UX:** provide Arabic and English UI support, locale-aware RTL/LTR direction, and an in-app language switch.
- **Local data and synchronization:** use a local database and a durable outbox-based synchronization design.

Feature availability and completeness may change as development and verification continue.

## Technology

| Area | Technology |
|---|---|
| Application | Flutter, Dart |
| State management | Riverpod |
| Local database | SQLite, Drift |
| Backend services | Firebase |
| Authentication | Firebase Authentication |
| Cloud data | Cloud Firestore |
| App integrity | Firebase App Check |

## Financial data principles

LedgerPulse is designed to avoid floating-point rounding for monetary calculations. Amounts are represented using integer minor units, while exchange rates use exact rational values.

When a cross-currency operation is recorded, the applied rate and resulting amounts are retained as transaction data. Later changes to a currency definition or exchange rate should not silently recalculate historical records.

Exchange rates in the current scope are entered manually. The application does not claim to provide live market rates.

## Cost approach

The MVP is being developed around a **zero-cost-first** constraint:

- Firebase Spark (free) plan only for the current scope.
- No paid hosting, subscriptions, or billing activation as part of the approved MVP plan.
- No paid Cloud Functions or paid external exchange-rate APIs.

Free-tier quotas and provider limitations still apply. Any move to a paid service or billing plan requires explicit approval before adoption.

## Current development status

The project has progressed through its foundational application, local-data, synchronization, currency, shared-groups, and analytics work. Phase 3 currency functionality is complete at source level. Phase 4 shared groups, manual/account membership, approvals, exact splits, settlements, and dedicated Firestore security rules are implemented at source level on the phase-4 branch. Phase 5 analytics and Survival Mode are implemented at source level on the phase-5 branch. Phase 6 establishes Arabic/English localization, locale directionality, and key UX copy on the phase-6 branch. Runtime verification remains deferred to the dedicated advanced verification stage. Phase 7 establishes the security baseline and implements password-encrypted local/cloud export files. Live SQLite at-rest encryption remains gated on the Android platform project, secure key integration, and migration/device verification. See [Phase 7 final security assessment](docs/PHASE_7_FINAL_SECURITY_ASSESSMENT.md) for the consolidated risk register, release decision, and advanced verification gates. See [Phase 7 local data protection plan](docs/PHASE_7_LOCAL_DATA_PROTECTION_PLAN.md) and [Phase 7 security baseline](docs/PHASE_7_SECURITY_BASELINE.md). See [Phase 7 authentication hardening](docs/PHASE_7_AUTHENTICATION_HARDENING.md) for client-side error privacy changes and Firebase Console verification gates. See [Phase 7 session and local-account lifecycle review](docs/PHASE_7_SESSION_LIFECYCLE_REVIEW.md) for sign-out behavior, local-data privacy boundaries, and session release gates. See [Phase 7 security test matrix](docs/PHASE_7_SECURITY_TEST_MATRIX.md) for the source-level regression tests and deferred Firebase Emulator authorization/concurrency scenarios. See [Phase 7 repository and supply-chain review](docs/PHASE_7_REPOSITORY_SUPPLY_CHAIN_REVIEW.md) for repository hygiene, dependency reproducibility, commit signing, and GitHub security-setting limitations. See [Phase 4 delivery and security policy](docs/PHASE_4_DELIVERY_AND_SECURITY.md), [Phase 4 security review](docs/PHASE_4_SECURITY_REVIEW.md), [Phase 5 delivery](docs/PHASE_5_DELIVERY.md), [Phase 5 assumptions and limitations](docs/PHASE_5_ASSUMPTIONS_AND_LIMITATIONS.md), and [Phase 6 delivery](docs/PHASE_6_DELIVERY.md) for details.

The following verification work is intentionally deferred to a dedicated later stage:

- Flutter/Dart environment setup and dependency resolution.
- Android platform configuration and Firebase application configuration.
- Emulator and device testing.
- Automated test execution and debugging.
- Debug APK build and release-readiness checks.

Until these checks are completed, the repository should be treated as a development source repository, not a verified release.

## Application identifier

`com.ledgerpulse.app`

## Repository

[GitHub: mohds-rgb/LedgerPulse](https://github.com/mohds-rgb/LedgerPulse)

## Ownership

Copyright © 2026 Mohammed Yaman ALdous. All rights reserved.

This repository is provided for review and development purposes. No open-source license or permission to redistribute, modify, or use the project is granted by this notice. Any permission must be obtained from the copyright holder.
