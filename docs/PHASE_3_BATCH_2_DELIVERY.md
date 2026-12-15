# Phase 3 — Batch 2 delivery: currency-aware forms and manual rates

## Implemented

- Account creation now loads active currency metadata, offers a currency selector, and parses the opening balance using that currency's minor-unit precision.
- Budget creation now offers a currency selector and parses its limit using the selected currency precision.
- Account balances and budget progress amounts are formatted using the stored currency precision.
- New income/expense entries and same-currency transfers parse input using the selected account's currency precision.
- Transaction editing preserves the original currency and uses its precision for both the editor and displayed transaction amount.
- Added a Currencies & Exchange Rates screen reachable from the Accounts app bar.
- The screen lists configured currencies and manual exchange-rate history.
- Manual rate entry captures base and quote currencies, positive integer numerator and denominator, source, and effective date.
- Rate meaning is explicitly displayed as `1 base = numerator / denominator quote`.
- Added parser coverage for three-decimal currency input.

## Financial safety boundaries

- No automatic exchange-rate provider or fabricated rate is used.
- Adding or viewing a rate does not mutate accounts, transactions, budgets, or historical amounts.
- Existing USD records remain unchanged.
- Cross-currency transfers are still unavailable in this batch; the existing same-currency transfer guard remains.
- Currency and exchange-rate records are currently local-only. Their outbound/inbound event schemas, dependency ordering, Firestore rules, and cloud archive compatibility are a later Phase 3 batch. Do not treat metadata/rates as synchronized across devices yet.

## Verification status

- Source changes and test cases added.
- Flutter code generation, `flutter analyze`, Flutter tests, Firebase Emulator checks, and APK build remain deferred to the previously agreed advanced verification milestone.
- This delivery does not claim compile-time or runtime verification.

## Follow-up

The local-only currency/rate limitation described for this batch was addressed in Phase 3 Batch 4. Custom currency definitions and manual exchange-rate records now have durable cloud events, initial-snapshot ordering, Firestore Rules support, and cloud archive support. See `docs/PHASE_3_BATCH_4_DELIVERY.md`.
