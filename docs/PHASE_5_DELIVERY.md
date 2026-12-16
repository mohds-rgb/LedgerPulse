# Phase 5 — Analytics & Survival Mode

## Delivery status

Phase 5 is implemented at source level on the dedicated phase-5-analytics-survival-mode branch. It extends the existing local ledger and does not alter the SQLite schema, transaction history, sync event format, or Firebase rules.

Runtime verification remains deferred to the advanced verification stage.

## Delivered functionality

### Financial insights

- Six-calendar-month income and expense trend, shown separately for each currency.
- Current-month income and expense totals.
- Current-month expense totals grouped by category, with the six largest categories shown.
- Available balance per currency, calculated from non-archived accounts: opening balance plus income and incoming transfers, minus expenses and outgoing transfers.
- Soft-deleted transactions and archived accounts are excluded from the relevant calculations.
- Transfers are excluded from income/expense trend and category-spending totals so an internal movement is not represented as new income or consumption.
- No exchange rate is inferred and balances in different currencies are never added together.

### Survival Mode

- Uses the three most recent calendar months, including the current month.
- Calculates average monthly essential and discretionary expenses separately.
- Shows the available balance's essential-only runway.
- Includes an adjustable discretionary-spending reduction scenario from 0% to 100%.
- Recalculates projected monthly spending and estimated runway without changing transactions, account balances, or budgets.
- Percentage reduction uses integer/BigInt arithmetic and rounds the reduced discretionary amount down to the currency's minor unit.
- Runway duration is a non-financial estimate and is displayed in months.

### Privacy and cost

- Reads only the existing local SQLite/Drift ledger.
- Does not upload analytics or introduce new Firestore collections.
- Does not add Firebase products, Cloud Functions, paid APIs, subscriptions, or dependencies.
- Does not modify or create financial records.
- Does not require a database migration.

## Source files

- lib/features/analytics/domain/financial_insights.dart
- lib/features/analytics/data/analytics_repository.dart
- lib/features/analytics/presentation/analytics_screen.dart
- test/features/analytics/financial_insights_test.dart
- lib/app/ledger_pulse_app.dart

## Verification status

A focused unit-test suite has been added for monthly cash-flow and category aggregation, account-balance arithmetic, currency isolation, archived-account and deleted-entry exclusion, Survival Mode runway scenarios, and invalid lookback/reduction values.

The test suite has NOT been executed in this development stage. Flutter/Dart setup, dependency resolution, Drift code generation, flutter analyze, flutter test, and device/emulator verification remain deferred as previously agreed. Source-level delivery is not proof of runtime correctness or production readiness.

## Known scope limitations

See PHASE_5_ASSUMPTIONS_AND_LIMITATIONS.md. This is a historical-spend scenario, not a forecast of future income, bills, inflation, exchange rates, or emergencies.
