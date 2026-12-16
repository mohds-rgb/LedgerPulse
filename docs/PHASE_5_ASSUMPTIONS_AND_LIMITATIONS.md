# Phase 5 — Assumptions, Safety and Limitations

## Data boundaries

1. Analytics are derived from the user's existing private local ledger.
2. The current implementation does not read group expenses or group settlement balances.
3. Each currency is analyzed independently. No automatic or estimated currency conversion is performed.
4. Only non-deleted transactions linked to active accounts affect available account balance.
5. Opening balances are included. Income and incoming transfers increase the balance; expenses and outgoing transfers decrease it.
6. Transfer rows are not counted as income or expense in cash-flow charts or category-spend totals.
7. Reports use transaction occurrence time, not record creation time.

## Time windows

- Cash-flow history: six calendar months including the current month.
- Category spending: current calendar month only.
- Survival Mode: three calendar months including the current month.
- The average monthly essential/discretionary amount is the total recorded amount in that three-month window divided by three, using integer division. Months with no recorded expense contribute zero.

## Survival Mode interpretation

The scenario is intentionally simple and explainable:

- Essential-only runway = available balance / average monthly essential spending.
- Scenario monthly spending = average essential spending + (average discretionary spending × (100 − selected reduction %) / 100).
- Scenario runway = available balance / scenario monthly spending.

The reduced discretionary amount is rounded down to the minor currency unit. If available balance is zero or negative, runway is zero. If the modeled monthly spending is zero, runway is unavailable rather than infinite.

The slider changes only the modeled discretionary-spending assumption. It never writes to the ledger or changes the user's real budget.

## Important limitations

- Historical averages do not guarantee future spending or income.
- The current model does not include scheduled bills, debt payments not entered as transactions, cash-flow timing, inflation, fees, interest, taxes, asset liquidity, or emergency shocks.
- A month with no recorded essential expense is treated as zero for the average; incomplete data can therefore make the runway appear longer than reality.
- A currency's available balance depends on the accuracy of its account opening balances and linked transaction records.
- Archived accounts are excluded from available-balance totals; their non-deleted historical transactions can still appear in spending and cash-flow history.
- This stage does not include a trusted server-side financial computation service; analytics remain local and should not be treated as audited statements.
- The UI refreshes insights when opened and when the user taps Refresh; it does not yet subscribe to live database changes while the page remains open.
- The implementation loads transaction rows for local calculation. Very large ledgers may require indexed SQL aggregation and pagination in a later performance pass.

## Safety and release gate

Do not rely on Survival Mode as the sole basis for a high-impact financial decision. Check upcoming obligations and actual account availability separately.

The phase is delivered at source level only. No claim is made that the code has passed static analysis, automated tests, device testing, penetration testing, or production-readiness review. These checks remain in the dedicated verification/security phase.
