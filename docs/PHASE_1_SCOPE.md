# LedgerPulse — Phase 1 implementation scope

## Implemented in this source package

### App shell and local storage
- Flutter application shell using Material 3.
- Bottom navigation for Overview, Accounts, Budgets, and Categories.
- Riverpod database provider.
- Local SQLite database through Drift.
- Existing version-1 to version-2 migration and version-2 to version-3 budget-table migration.
- Offline-first storage: user entries are written to local SQLite; cloud sync is not enabled.

### Accounts
- Create cash, bank, wallet, and other accounts.
- USD is the temporary currency used by the account-creation screen.
- Record an opening balance in integer minor units.
- Rename an account.
- Calculate balances from opening balance and non-deleted ledger rows.
- Archive an account only when its calculated balance is zero.
- Archived accounts are excluded from new entry and transfer selectors.

### Income, expenses, and transaction history
- Record income and expense entries linked to an active account.
- Validate positive amounts, account existence, and account/entry currency match.
- Choose built-in categories or custom categories of the matching type.
- Classify expenses as essential or discretionary.
- Add optional notes.
- Review recent entries, edit regular transactions, and soft-delete them.
- Keep a revision snapshot of prior amount, category, note, and timestamp before edits.
- Inspect the revision history and restore a previous version while preserving the current values as another revision.
- Restore soft-deleted transactions from a recovery screen; linked transfer rows are restored together.
- Export and restore a versioned JSON backup containing accounts, categories, budgets and allocations, all transactions, transfer links, and revision history.
- Validate backup format, schema version, SQLite integer ranges, unique IDs, account references, and linked transfer-pair integrity before restore.
- Replace local data in one SQLite transaction after explicit user confirmation.

### Transfers
- Transfer between active accounts using the same currency.
- Represent each transfer as a linked outgoing/incoming pair with a shared transfer ID.
- Insert both sides atomically in one SQLite transaction.
- Prevent editing only one side of a transfer.
- Soft-delete and restore both sides together to preserve ledger consistency.
- Reject cross-currency transfers until the currency engine phase.

### Categories
- Create custom income and expense categories.
- Mark expense categories as essential or discretionary.
- Archive custom categories without rewriting historical transaction labels.
- Reject duplicate active custom category names within the same category type.

### Budgets
- Create weekly and monthly spending budgets in the temporary USD UI currency.
- Calculate spending from active expense transactions in the budget date range; transfers, income, and soft-deleted records are excluded.
- Set optional category limits without allowing their total to exceed the overall budget limit.
- Display total and category-level spend, remaining amount, and over-limit state.
- Archive budgets while retaining their records and allocations.

### Accounting integrity
- Store monetary values as integer minor units; no floating-point money arithmetic.
- Derive balances from opening balances and non-deleted ledger movements.
- Treat transfers separately from income and expenses.
- Retain deleted transaction rows as soft-deleted local records and provide a recovery path.
- Preserve regular transaction revision history, including safe reversion to earlier values.
- Prevent archiving accounts with non-zero balances.
- Keep a validated, atomic local backup/restore path for all current database tables.

## Still not implemented

- A currency catalog with currency-specific decimal precision.
- Historical exchange-rate records and exchange-rate snapshots.
- Cross-currency transfers.
- Shared groups, expense splits, settlements, and settlement transfers.
- Analytics and Survival Mode.
- Firebase configuration, authentication, Firestore, App Check, notifications, and cloud synchronization.
- Full Arabic/English localization and RTL review.
- Production security review, automated migration verification, and release verification.
- Encrypted backup files and password/key management. Current JSON backups are unencrypted and must be stored privately.
- Dedicated transfer reversal workflow. Transfers remain immutable as pairs; the current UI supports pair deletion/restoration, not financial reversal.

## Important accounting limitations

- The account and budget creation UI currently offers USD only. The currency catalog and decimal precision are intentionally deferred; the current parser and formatter use two decimal places.
- Budget periods currently start with the current week or current month; custom date ranges and automatic recurring period generation are not yet included. Budget progress counts only expenses matching the budget currency; automatic cross-currency conversion waits for the currency engine.
- Existing version-1 transactions remain readable, but their `accountId` is null. They are not automatically assigned to a new account and therefore do not affect account balances.
- Backup restore accepts only the current backup format and database schema version. Older/newer backup formats are rejected rather than guessed or partially imported.
- Backup files are currently plain JSON, not encrypted. Anyone who can read the exported file can read the financial records in it.
- Account balances may be negative; this foundation does not impose overdraft or credit limits.
- Category names are stored as text on transactions rather than stable category IDs. Archiving a category therefore does not change historical labels.
- A transfer between accounts of different currencies is rejected. It must not be approximated or silently converted.
- The app remains local-only. The sync status field is groundwork, not evidence of working synchronization.

## Verification status

No Flutter SDK or Dart SDK is available in the current execution environment. Accordingly, `flutter pub get`, Drift code generation, `dart analyze`, tests, and APK build have **not** been run. The generated file `lib/core/database/app_database.g.dart` is not included in this archive; the existing setup script generates it locally with `build_runner`.

This package is a larger Phase 1 source implementation, not a verified release candidate. At the agreed testing milestone, run the Windows setup script and resolve any compiler/analyzer issues before proceeding to release packaging.
