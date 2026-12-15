import 'package:flutter_test/flutter_test.dart';
import 'package:ledgerpulse/core/backup/ledger_backup.dart';

const _accountId = '00000000-0000-4000-8000-000000000001';
const _transactionId = '00000000-0000-4000-8000-000000000002';
const _transferId = '00000000-0000-4000-8000-000000000003';
const _otherAccountId = '00000000-0000-4000-8000-000000000005';

Map<String, dynamic> _backup({
  String accountCurrency = 'USD',
  String transactionCurrency = 'USD',
  String transactionType = 'expense',
  String? transferId,
  String accountId = _accountId,
}) => {
      'format': LedgerBackup.formatName,
      'formatVersion': LedgerBackup.currentFormatVersion,
      'databaseSchemaVersion': LedgerBackup.currentDatabaseSchemaVersion,
      'exportedAtUtc': '2026-01-01T00:00:00.000Z',
      'accounts': [
        {
          'id': _accountId,
          'name': 'Main',
          'accountType': 'cash',
          'currencyCode': accountCurrency,
          'openingBalanceMinor': 0,
          'createdAt': 1767225600000,
          'isArchived': false,
        },
        if (accountId == _otherAccountId)
          {
            'id': _otherAccountId,
            'name': 'Other',
            'accountType': 'cash',
            'currencyCode': accountCurrency,
            'openingBalanceMinor': 0,
            'createdAt': 1767225600000,
            'isArchived': false,
          },
      ],
      'categories': [],
      'currencies': [
        {
          'code': 'USD',
          'name': 'US Dollar',
          'localizedName': 'الدولار الأمريكي',
          'symbol': r'$',
          'minorUnitScale': 2,
          'isActive': true,
          'displayOrder': 1,
          'createdAt': 1767225600000,
        },
        {
          'code': 'EUR',
          'name': 'Euro',
          'localizedName': 'اليورو',
          'symbol': '€',
          'minorUnitScale': 2,
          'isActive': true,
          'displayOrder': 2,
          'createdAt': 1767225600000,
        },
      ],
      'exchangeRates': [],
      'transactions': [
        {
          'id': _transactionId,
          'type': transactionType,
          'amountMinor': 100,
          'currencyCode': transactionCurrency,
          'category': 'General',
          'necessityType': 'not_applicable',
          'note': null,
          'occurredAt': 1767225600000,
          'createdAt': 1767225600000,
          'accountId': accountId,
          'transferId': transferId,
          'updatedAt': null,
          'syncStatus': 'local_only',
          'isDeleted': false,
        },
      ],
      'revisions': [],
      'budgets': [],
      'budgetAllocations': [],
    };

void main() {
  test('rejects transaction currency that differs from its account', () {
    expect(
      () => LedgerBackup.fromMap(
        _backup(accountCurrency: 'USD', transactionCurrency: 'EUR'),
      ),
      throwsA(isA<FormatException>()),
    );
  });

  test('accepts a transaction whose currency matches its account', () {
    final backup = LedgerBackup.fromMap(_backup());
    expect(backup.transactionCount, 1);
  });

  test('keeps legacy v2 backups importable without currency metadata', () {
    final legacy = _backup()
      ..['formatVersion'] = 2
      ..['databaseSchemaVersion'] = 3
      ..['currencies'] = []
      ..['exchangeRates'] = [];
    final parsed = LedgerBackup.fromMap(legacy);
    expect(parsed.currencies, isEmpty);
    expect(parsed.exchangeRates, isEmpty);
  });

  test('rejects duplicate manual exchange-rate IDs', () {
    final invalid = _backup()
      ..['exchangeRates'] = [
        {
          'id': '00000000-0000-4000-8000-000000000010',
          'baseCurrencyCode': 'USD',
          'quoteCurrencyCode': 'EUR',
          'numerator': 9,
          'denominator': 10,
          'source': 'Manual',
          'effectiveAt': 1767225600000,
          'createdAt': 1767225600000,
        },
        {
          'id': '00000000-0000-4000-8000-000000000010',
          'baseCurrencyCode': 'USD',
          'quoteCurrencyCode': 'EUR',
          'numerator': 8,
          'denominator': 10,
          'source': 'Conflicting duplicate',
          'effectiveAt': 1767225600000,
          'createdAt': 1767225600001,
        },
      ];
    expect(
      () => LedgerBackup.fromMap(invalid),
      throwsA(isA<FormatException>()),
    );
  });

  test('rejects malformed transfer identifiers before local restore', () {
    expect(
      () => LedgerBackup.fromMap(
        _backup(
          transactionType: 'transfer_out',
          transferId: 'not-a-uuid',
        ),
      ),
      throwsA(isA<FormatException>()),
    );
  });
}
