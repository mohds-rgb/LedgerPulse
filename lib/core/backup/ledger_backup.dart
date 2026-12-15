import 'dart:convert';

import '../currency/exchange_rate_math.dart';

const int _minSqliteInteger = -0x7FFFFFFFFFFFFFFF - 1;
const int _maxSqliteInteger = 0x7FFFFFFFFFFFFFFF;

/// A versioned, portable snapshot of all locally stored LedgerPulse records.
///
/// Backups are deliberately plain JSON in this MVP. Callers must warn users
/// that the file contains sensitive financial information and is not encrypted.
class LedgerBackup {
  LedgerBackup({
    required this.exportedAtUtc,
    required this.accounts,
    required this.categories,
    required this.transactions,
    required this.revisions,
    required this.budgets,
    required this.budgetAllocations,
    this.currencies = const [],
    this.exchangeRates = const [],
  });

  static const String formatName = 'ledgerpulse.backup';
  static const int currentFormatVersion = 3;
  static const int currentDatabaseSchemaVersion = 4;

  final String exportedAtUtc;
  final List<Map<String, dynamic>> accounts;
  final List<Map<String, dynamic>> categories;
  final List<Map<String, dynamic>> transactions;
  final List<Map<String, dynamic>> revisions;
  final List<Map<String, dynamic>> budgets;
  final List<Map<String, dynamic>> budgetAllocations;
  final List<Map<String, dynamic>> currencies;
  final List<Map<String, dynamic>> exchangeRates;

  int get budgetCount => budgets.length;
  int get budgetAllocationCount => budgetAllocations.length;
  int get accountCount => accounts.length;
  int get categoryCount => categories.length;
  int get transactionCount => transactions.length;
  int get revisionCount => revisions.length;

  factory LedgerBackup.fromJson(String source) {
    late final Object? decoded;
    try {
      decoded = jsonDecode(source);
    } on FormatException {
      rethrow;
    }
    if (decoded is! Map) {
      throw const FormatException('Backup root must be a JSON object.');
    }
    final map = _stringKeyedMap(decoded, 'backup');
    return LedgerBackup.fromMap(map);
  }

  factory LedgerBackup.fromMap(Map<String, dynamic> map) {
    if (map['format'] != formatName) {
      throw const FormatException('This file is not a LedgerPulse backup.');
    }
    final formatVersion = map['formatVersion'];
    final databaseVersion = map['databaseSchemaVersion'];
    final isLegacyV2 = formatVersion == 2 && databaseVersion == 3;
    final isCurrent = formatVersion == currentFormatVersion &&
        databaseVersion == currentDatabaseSchemaVersion;
    if (!isLegacyV2 && !isCurrent) {
      throw const FormatException(
        'This backup was created by an incompatible database version.',
      );
    }
    final exportedAtUtc = _requiredString(map, 'exportedAtUtc', 40);
    try {
      DateTime.parse(exportedAtUtc);
    } on FormatException {
      throw const FormatException('Backup timestamp is invalid.');
    }

    final backup = LedgerBackup(
      exportedAtUtc: exportedAtUtc,
      accounts: _readRows(map['accounts'], 'accounts'),
      categories: _readRows(map['categories'], 'categories'),
      transactions: _readRows(map['transactions'], 'transactions'),
      revisions: _readRows(map['revisions'], 'revisions'),
      budgets: _readRows(map['budgets'], 'budgets'),
      budgetAllocations:
          _readRows(map['budgetAllocations'], 'budgetAllocations'),
      currencies: _readRows(map['currencies'] ?? const [], 'currencies'),
      exchangeRates: _readRows(map['exchangeRates'] ?? const [], 'exchangeRates'),
    );
    backup._validate(allowMissingCurrencyMetadata: isLegacyV2);
    return backup;
  }

  Map<String, dynamic> toMap() => {
        'format': formatName,
        'formatVersion': currentFormatVersion,
        'databaseSchemaVersion': currentDatabaseSchemaVersion,
        'exportedAtUtc': exportedAtUtc,
        'accounts': accounts,
        'categories': categories,
        'transactions': transactions,
        'revisions': revisions,
        'budgets': budgets,
        'budgetAllocations': budgetAllocations,
        'currencies': currencies,
        'exchangeRates': exchangeRates,
      };

  String toJson({bool pretty = true}) => pretty
      ? const JsonEncoder.withIndent('  ').convert(toMap())
      : jsonEncode(toMap());

  void _validate({bool allowMissingCurrencyMetadata = false}) {
    final accountIds = <String>{};
    final accountCurrencies = <String, String>{};
    final currencyScales = <String, int>{};
    for (final row in accounts) {
      final id = _requiredString(row, 'id', 36);
      if (!accountIds.add(id)) _invalid('Duplicate account identifier.');
      _requiredString(row, 'name', 80, minLength: 1);
      final type = _requiredString(row, 'accountType', 24);
      if (!{'cash', 'bank', 'wallet', 'other'}.contains(type)) {
        _invalid('An account has an unsupported type.');
      }
      final currency = _requiredString(row, 'currencyCode', 3);
      _validateCurrency(currency);
      accountCurrencies[id] = currency;
      _requiredInt(row, 'openingBalanceMinor');
      _requiredInt(row, 'createdAt');
      _requiredBool(row, 'isArchived');
    }

    final categoryIds = <String>{};
    for (final row in categories) {
      final id = _requiredString(row, 'id', 36);
      if (!categoryIds.add(id)) _invalid('Duplicate category identifier.');
      _requiredString(row, 'name', 80, minLength: 1);
      final kind = _requiredString(row, 'kind', 16);
      if (!{'income', 'expense'}.contains(kind)) {
        _invalid('A category has an unsupported type.');
      }
      final necessity = _requiredString(row, 'necessityType', 20);
      if (!{'essential', 'discretionary', 'not_applicable'}
          .contains(necessity)) {
        _invalid('A category has an unsupported necessity classification.');
      }
      _requiredBool(row, 'isSystem');
      _requiredBool(row, 'isArchived');
      _requiredInt(row, 'createdAt');
    }

    final transactionIds = <String>{};
    final transferGroups = <String, List<Map<String, dynamic>>>{};
    for (final row in transactions) {
      final id = _requiredString(row, 'id', 36);
      if (!transactionIds.add(id)) {
        _invalid('Duplicate transaction identifier.');
      }
      final type = _requiredString(row, 'type', 20);
      if (!{'income', 'expense', 'transfer_in', 'transfer_out'}.contains(type)) {
        _invalid('A transaction has an unsupported type.');
      }
      if (_requiredInt(row, 'amountMinor') <= 0) {
        _invalid('Transaction amounts must be positive.');
      }
      _validateCurrency(_requiredString(row, 'currencyCode', 3));
      _requiredString(row, 'category', 80, minLength: 1);
      final necessity = _requiredString(row, 'necessityType', 20);
      if (!{'essential', 'discretionary', 'not_applicable'}
          .contains(necessity)) {
        _invalid('A transaction has an unsupported necessity classification.');
      }
      _optionalString(row, 'note', 65536);
      _requiredInt(row, 'occurredAt');
      _requiredInt(row, 'createdAt');
      final accountId = _optionalString(row, 'accountId', 36);
      if (accountId != null && !accountIds.contains(accountId)) {
        _invalid('A transaction references an account that does not exist.');
      }
      final transactionCurrency = _requiredString(row, 'currencyCode', 3);
      if (accountId != null &&
          accountCurrencies[accountId] != transactionCurrency) {
        _invalid('A transaction currency does not match its account currency.');
      }
      final transferId = _optionalString(row, 'transferId', 36);
      _optionalInt(row, 'updatedAt');
      _requiredString(row, 'syncStatus', 20);
      _requiredBool(row, 'isDeleted');
      _optionalString(row, 'exchangeRateId', 36);
      _optionalString(row, 'exchangeRateSource', 120);
      _optionalInt(row, 'exchangeRateNumerator');
      _optionalInt(row, 'exchangeRateDenominator');
      _optionalInt(row, 'exchangeRateEffectiveAt');

      if (type == 'transfer_in' || type == 'transfer_out') {
        if (transferId == null || accountId == null) {
          _invalid('A transfer is missing its link or account reference.');
        }
        if (!_isUuidV4(id) || !_isUuidV4(transferId) || !_isUuidV4(accountId)) {
          _invalid('Transfer, transaction, and account identifiers must be UUID v4 values.');
        }
        transferGroups.putIfAbsent(transferId, () => []).add(row);
      } else if (transferId != null) {
        _invalid('A regular transaction cannot contain a transfer link.');
      }
    }

    for (final pair in transferGroups.values) {
      if (pair.length != 2) _invalid('A transfer pair is incomplete.');
      final outgoing = pair.where((row) => row['type'] == 'transfer_out');
      final incoming = pair.where((row) => row['type'] == 'transfer_in');
      if (outgoing.length != 1 || incoming.length != 1) {
        _invalid('A transfer pair must have one outgoing and one incoming row.');
      }
      final from = outgoing.single;
      final to = incoming.single;
      if (from['accountId'] == to['accountId'] ||
          from['occurredAt'] != to['occurredAt'] ||
          from['isDeleted'] != to['isDeleted']) {
        _invalid('A transfer pair contains inconsistent financial values.');
      }
      const snapshotKeys = [
        'exchangeRateId', 'exchangeRateNumerator', 'exchangeRateDenominator',
        'exchangeRateSource', 'exchangeRateEffectiveAt',
      ];
      for (final key in snapshotKeys) {
        if (from[key] != to[key]) {
          _invalid('A transfer pair contains mismatched exchange-rate snapshots.');
        }
      }
      if (from['currencyCode'] == to['currencyCode']) {
        if (from['amountMinor'] != to['amountMinor'] ||
            snapshotKeys.any((key) => from[key] != null)) {
          _invalid('A same-currency transfer has invalid amounts or rate metadata.');
        }
      } else {
        final rateId = _requiredString(from, 'exchangeRateId', 36);
        final numerator = _requiredInt(from, 'exchangeRateNumerator');
        final denominator = _requiredInt(from, 'exchangeRateDenominator');
        final effectiveAt = _requiredInt(from, 'exchangeRateEffectiveAt');
        if (!_isUuidV4(rateId) || numerator <= 0 || denominator <= 0 ||
            _requiredString(from, 'exchangeRateSource', 120).isEmpty ||
            effectiveAt > _requiredInt(from, 'occurredAt')) {
          _invalid('A cross-currency transfer has an invalid immutable rate snapshot.');
        }
        final sourceCode = from['currencyCode'] as String;
        final destinationCode = to['currencyCode'] as String;
        if (currencyScales.containsKey(sourceCode) &&
            currencyScales.containsKey(destinationCode)) {
          final expected = ExchangeRateMath.convertMinor(
            amountMinor: from['amountMinor'] as int,
            baseScale: currencyScales[sourceCode]!,
            quoteScale: currencyScales[destinationCode]!,
            numerator: numerator,
            denominator: denominator,
          );
          if (expected != to['amountMinor']) {
            _invalid('A cross-currency transfer amount does not match its rate snapshot.');
          }
        }
      }
    }

    final budgetIds = <String>{};
    final budgetLimits = <String, int>{};
    for (final row in budgets) {
      final id = _requiredString(row, 'id', 36);
      if (!budgetIds.add(id)) _invalid('Duplicate budget identifier.');
      _requiredString(row, 'name', 80, minLength: 1);
      final limit = _requiredInt(row, 'limitMinor');
      if (limit <= 0) _invalid('A budget limit must be positive.');
      _validateCurrency(_requiredString(row, 'currencyCode', 3));
      final period = _requiredString(row, 'periodType', 16);
      if (!{'weekly', 'monthly'}.contains(period)) {
        _invalid('A budget has an unsupported period.');
      }
      final startAt = _requiredInt(row, 'startAt');
      final endAt = _requiredInt(row, 'endAt');
      if (endAt <= startAt) _invalid('A budget date range is invalid.');
      _requiredInt(row, 'createdAt');
      _requiredBool(row, 'isArchived');
      budgetLimits[id] = limit;
    }

    final allocationIds = <String>{};
    final allocatedByBudget = <String, int>{};
    final allocationCategories = <String>{};
    for (final row in budgetAllocations) {
      final id = _requiredString(row, 'id', 36);
      if (!allocationIds.add(id)) _invalid('Duplicate allocation identifier.');
      final budgetId = _requiredString(row, 'budgetId', 36);
      if (!budgetLimits.containsKey(budgetId)) {
        _invalid('A category allocation refers to a missing budget.');
      }
      final category = _requiredString(row, 'categoryName', 80, minLength: 1);
      final uniqueCategoryKey = '$budgetId:${category.toLowerCase()}';
      if (!allocationCategories.add(uniqueCategoryKey)) {
        _invalid('A budget contains duplicate category allocations.');
      }
      final limit = _requiredInt(row, 'limitMinor');
      if (limit <= 0) _invalid('A category allocation must be positive.');
      _requiredInt(row, 'createdAt');
      final alreadyAllocated = allocatedByBudget[budgetId] ?? 0;
      final totalLimit = budgetLimits[budgetId]!;
      if (limit > totalLimit - alreadyAllocated) {
        _invalid('Category allocations exceed the overall budget limit.');
      }
      allocatedByBudget[budgetId] = alreadyAllocated + limit;
    }
    for (final entry in allocatedByBudget.entries) {
      if (entry.value > budgetLimits[entry.key]!) {
        _invalid('Category allocations exceed the overall budget limit.');
      }
    }

    final revisionIds = <String>{};
    for (final row in revisions) {
      final id = _requiredString(row, 'id', 36);
      if (!revisionIds.add(id)) _invalid('Duplicate revision identifier.');
      final transactionId = _requiredString(row, 'transactionId', 36);
      if (!transactionIds.contains(transactionId)) {
        _invalid('A revision refers to a missing transaction.');
      }
      _requiredInt(row, 'changedAt');
      if (_requiredInt(row, 'previousAmountMinor') <= 0) {
        _invalid('A revision contains an invalid previous amount.');
      }
      _requiredString(row, 'previousCategory', 80, minLength: 1);
      _optionalString(row, 'previousNote', 65536);
      _optionalString(row, 'reason', 65536);
    }
  
    final currencyCodes = <String>{};
    for (final row in currencies) {
      final code = _requiredString(row, 'code', 3);
      if (!RegExp(r'^[A-Z]{3}$').hasMatch(code) || !currencyCodes.add(code)) {
        _invalid('A currency code is invalid or duplicated.');
      }
      _requiredString(row, 'name', 80, minLength: 1);
      _requiredString(row, 'localizedName', 80, minLength: 1);
      _requiredString(row, 'symbol', 12, minLength: 1);
      final scale = _requiredInt(row, 'minorUnitScale');
      if (scale < 0 || scale > 6) _invalid('A currency precision is invalid.');
      currencyScales[code] = scale;
      _requiredBool(row, 'isActive');
      _requiredInt(row, 'displayOrder');
      _requiredInt(row, 'createdAt');
    }
    if (currencyCodes.isEmpty &&
        !allowMissingCurrencyMetadata &&
        (accountCurrencies.isNotEmpty ||
            transactions.isNotEmpty ||
            budgets.isNotEmpty ||
            exchangeRates.isNotEmpty)) {
      _invalid('Current backups must include currency metadata for every referenced currency.');
    }
    if (allowMissingCurrencyMetadata &&
        currencyCodes.isEmpty &&
        exchangeRates.isNotEmpty) {
      _invalid('Legacy backups cannot contain exchange rates without currency metadata.');
    }
    if (currencyCodes.isNotEmpty) {
      for (final currency in accountCurrencies.values) {
        if (!currencyCodes.contains(currency)) {
          _invalid('An account references a currency missing from the backup.');
        }
      }
      for (final row in transactions) {
        if (!currencyCodes.contains(row['currencyCode'])) {
          _invalid('A transaction references a currency missing from the backup.');
        }
      }
      for (final row in budgets) {
        if (!currencyCodes.contains(row['currencyCode'])) {
          _invalid('A budget references a currency missing from the backup.');
        }
      }
    }
    final rateIds = <String>{};
    final ratesById = <String, Map<String, dynamic>>{};
    for (final row in exchangeRates) {
      final id = _requiredString(row, 'id', 36);
      if (!_isUuidV4(id) || !rateIds.add(id)) {
        _invalid('An exchange-rate identifier is invalid or duplicated.');
      }
      final base = _requiredString(row, 'baseCurrencyCode', 3);
      final quote = _requiredString(row, 'quoteCurrencyCode', 3);
      _validateCurrency(base);
      _validateCurrency(quote);
      if (base == quote || (currencyCodes.isNotEmpty &&
          (!currencyCodes.contains(base) || !currencyCodes.contains(quote)))) {
        _invalid('An exchange rate references an invalid currency pair.');
      }
      if (_requiredInt(row, 'numerator') <= 0 || _requiredInt(row, 'denominator') <= 0) {
        _invalid('Exchange-rate rational values must be positive.');
      }
      _requiredString(row, 'source', 120, minLength: 1);
      _requiredInt(row, 'effectiveAt');
      _requiredInt(row, 'createdAt');
      ratesById[id] = row;
    }
    for (final pair in transferGroups.values) {
      final from = pair.singleWhere((row) => row['type'] == 'transfer_out');
      final to = pair.singleWhere((row) => row['type'] == 'transfer_in');
      if (from['currencyCode'] != to['currencyCode']) {
        final rateId = from['exchangeRateId'] as String?;
        final rate = rateId == null ? null : ratesById[rateId];
        if (rate == null) {
          _invalid('A cross-currency transfer references a missing manual exchange-rate record.');
        }
        if (rate!['baseCurrencyCode'] != from['currencyCode'] ||
            rate['quoteCurrencyCode'] != to['currencyCode'] ||
            rate['numerator'] != from['exchangeRateNumerator'] ||
            rate['denominator'] != from['exchangeRateDenominator'] ||
            rate['source'] != from['exchangeRateSource'] ||
            rate['effectiveAt'] != from['exchangeRateEffectiveAt']) {
          _invalid('A transfer rate snapshot does not match its referenced immutable rate record.');
        }
        if (currencyScales.containsKey(from['currencyCode']) &&
            currencyScales.containsKey(to['currencyCode'])) {
          final expected = ExchangeRateMath.convertMinor(
          amountMinor: from['amountMinor'] as int,
          baseScale: currencyScales[from['currencyCode']]!,
          quoteScale: currencyScales[to['currencyCode']]!,
          numerator: from['exchangeRateNumerator'] as int,
          denominator: from['exchangeRateDenominator'] as int,
        );
        if (expected != to['amountMinor']) {
          _invalid('A cross-currency transfer amount does not match its rate snapshot.');
        }
      }
    }
}
}

List<Map<String, dynamic>> _readRows(Object? value, String field) {
  if (value is! List) _invalid('The $field section must be an array.');
  return value.map((entry) {
    if (entry is! Map) _invalid('A row in $field is not an object.');
    return _stringKeyedMap(entry, field);
  }).toList(growable: false);
}

Map<String, dynamic> _stringKeyedMap(Map source, String field) {
  final result = <String, dynamic>{};
  for (final entry in source.entries) {
    if (entry.key is! String) _invalid('Invalid key in $field.');
    result[entry.key as String] = entry.value;
  }
  return result;
}

String _requiredString(
  Map<String, dynamic> row,
  String key,
  int maxLength, {
  int minLength = 1,
}) {
  final value = row[key];
  if (value is! String || value.length < minLength || value.length > maxLength) {
    _invalid('The $key field is missing or invalid.');
  }
  return value;
}

String? _optionalString(Map<String, dynamic> row, String key, int maxLength) {
  final value = row[key];
  if (value == null) return null;
  if (value is! String || value.length > maxLength) {
    _invalid('The optional $key field is invalid.');
  }
  return value;
}

int _requiredInt(Map<String, dynamic> row, String key) {
  final value = row[key];
  if (value is! int ||
      value < _minSqliteInteger ||
      value > _maxSqliteInteger) {
    _invalid('The $key field must be a supported SQLite integer.');
  }
  return value;
}

void _optionalInt(Map<String, dynamic> row, String key) {
  final value = row[key];
  if (value != null &&
      (value is! int ||
          value < _minSqliteInteger ||
          value > _maxSqliteInteger)) {
    _invalid('The optional $key field must be a supported SQLite integer.');
  }
}

bool _requiredBool(Map<String, dynamic> row, String key) {
  final value = row[key];
  if (value is! bool) _invalid('The $key field must be a boolean.');
  return value;
}

bool _isUuidV4(String value) => RegExp(
      r'^[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-4[0-9a-fA-F]{3}-[89abAB][0-9a-fA-F]{3}-[0-9a-fA-F]{12}$',
    ).hasMatch(value);

void _validateCurrency(String value) {
  if (!RegExp(r'^[A-Z]{3}$').hasMatch(value)) {
    _invalid('A currency code is invalid.');
  }
}

Never _invalid(String message) => throw FormatException(message);
