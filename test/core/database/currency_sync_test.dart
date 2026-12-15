import 'dart:convert';

import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ledgerpulse/core/database/app_database.dart';

const _deviceId = '00000000-0000-4000-8000-000000000001';
const _currencyEventId = '00000000-0000-4000-8000-000000000002';
const _rateEventId = '00000000-0000-4000-8000-000000000003';
const _rateId = '00000000-0000-4000-8000-000000000004';
const _rateUpdateEventId = '00000000-0000-4000-8000-000000000006';
const _transferEventId = '00000000-0000-4000-8000-000000000010';
const _transferId = '00000000-0000-4000-8000-000000000011';
const _outTransactionId = '00000000-0000-4000-8000-000000000012';
const _inTransactionId = '00000000-0000-4000-8000-000000000013';
const _sourceAccountId = '00000000-0000-4000-8000-000000000014';
const _destinationAccountId = '00000000-0000-4000-8000-000000000015';

Map<String, dynamic> _event({
  required String eventId,
  required String entityType,
  required String entityId,
  required Map<String, dynamic> payload,
  int clientCreatedAt = 1700000000000,
  List<String> baseEventIds = const <String>[],
}) =>
    {
      'eventId': eventId,
      'deviceId': _deviceId,
      'entityType': entityType,
      'entityId': entityId,
      'operation': 'upsert',
      'baseEventIds': baseEventIds,
      'schemaVersion': 1,
      'clientCreatedAt': clientCreatedAt,
      'payload': payload,
    };

Map<String, dynamic> _currencyPayload() => const {
      'code': 'CAD',
      'name': 'Canadian Dollar',
      'localizedName': 'الدولار الكندي',
      'symbol': r'$',
      'minorUnitScale': 2,
      'isActive': true,
      'displayOrder': 20,
      'createdAt': 1700000000000,
    };

Map<String, dynamic> _ratePayload({int numerator = 3}) => {
      'id': _rateId,
      'baseCurrencyCode': 'CAD',
      'quoteCurrencyCode': 'USD',
      'numerator': numerator,
      'denominator': 2,
      'source': numerator == 3 ? 'User supplied' : 'Changed source',
      'effectiveAt': 1700000000000,
      'createdAt': 1700000000001,
    };

Map<String, dynamic> _transferPayload({
  int destinationAmount = 150,
  int rateNumerator = 3,
}) => {
      'transactions': [
        {
          'id': _outTransactionId,
          'type': 'transfer_out',
          'amountMinor': 100,
          'currencyCode': 'USD',
          'category': 'Transfer',
          'necessityType': 'not_applicable',
          'note': null,
          'occurredAt': 1700000000000,
          'createdAt': 1700000000000,
          'accountId': _sourceAccountId,
          'transferId': _transferId,
          'updatedAt': null,
          'isDeleted': false,
          'exchangeRateId': _rateId,
          'exchangeRateNumerator': rateNumerator,
          'exchangeRateDenominator': 2,
          'exchangeRateSource': 'User supplied',
          'exchangeRateEffectiveAt': 1700000000000,
        },
        {
          'id': _inTransactionId,
          'type': 'transfer_in',
          'amountMinor': destinationAmount,
          'currencyCode': 'CAD',
          'category': 'Transfer',
          'necessityType': 'not_applicable',
          'note': null,
          'occurredAt': 1700000000000,
          'createdAt': 1700000000000,
          'accountId': _destinationAccountId,
          'transferId': _transferId,
          'updatedAt': null,
          'isDeleted': false,
          'exchangeRateId': _rateId,
          'exchangeRateNumerator': rateNumerator,
          'exchangeRateDenominator': 2,
          'exchangeRateSource': 'User supplied',
          'exchangeRateEffectiveAt': 1700000000000,
        },
      ],
    };

void main() {
  late AppDatabase database;

  setUp(() {
    database = AppDatabase(executor: NativeDatabase.memory());
  });

  tearDown(() async {
    await database.close();
  });

  test('currency and manual rate creation enqueue durable sync events', () async {
    await database.addCurrency(
      code: 'CAD',
      name: 'Canadian Dollar',
      localizedName: 'الدولار الكندي',
      symbol: r'$',
      minorUnitScale: 2,
    );
    await database.addManualExchangeRate(
      baseCurrencyCode: 'CAD',
      quoteCurrencyCode: 'USD',
      numerator: 3,
      denominator: 2,
      source: 'User supplied',
      effectiveAt: DateTime.utc(2026, 1, 1),
    );

    final events = await database.loadPendingSyncEvents();
    expect(events.map((event) => event.entityType).toList(),
        ['currency', 'exchange_rate']);
    final currency = jsonDecode(events.first.payloadJson) as Map<String, dynamic>;
    final rate = jsonDecode(events.last.payloadJson) as Map<String, dynamic>;
    expect(currency['code'], 'CAD');
    expect(currency['minorUnitScale'], 2);
    expect(rate['baseCurrencyCode'], 'CAD');
    expect(rate['quoteCurrencyCode'], 'USD');
    expect(rate['numerator'], 3);
    expect(rate['denominator'], 2);
  });

  test('initial snapshot queues custom currencies and rates before accounts',
      () async {
    await database.into(database.currencies).insert(
          CurrenciesCompanion.insert(
            code: 'CAD',
            name: 'Canadian Dollar',
            localizedName: 'الدولار الكندي',
            symbol: r'$',
            minorUnitScale: 2,
            createdAt: 1700000000000,
          ),
        );
    await database.into(database.exchangeRates).insert(
          ExchangeRatesCompanion.insert(
            id: _rateId,
            baseCurrencyCode: 'CAD',
            quoteCurrencyCode: 'USD',
            numerator: 3,
            denominator: 2,
            source: 'User supplied',
            effectiveAt: 1700000000000,
            createdAt: 1700000000001,
          ),
        );
    await database.into(database.financialAccounts).insert(
          FinancialAccountsCompanion.insert(
            id: '00000000-0000-4000-8000-000000000005',
            name: 'CAD wallet',
            accountType: 'cash',
            currencyCode: 'CAD',
            createdAt: 1700000000002,
          ),
        );

    await database.claimSyncIdentity('ledgerpulse-test-user');
    final events = await database.loadPendingSyncEvents();
    expect(events.map((event) => event.entityType).toList(),
        ['currency', 'exchange_rate', 'account']);
  });

  test('previously linked ledgers backfill missing currency metadata events',
      () async {
    await database.claimSyncIdentity('ledgerpulse-test-user');
    await database.into(database.currencies).insert(
      CurrenciesCompanion.insert(
        code: 'CAD',
        name: 'Canadian Dollar',
        localizedName: 'الدولار الكندي',
        symbol: r'$',
        minorUnitScale: 2,
        createdAt: 1700000000000,
      ),
    );
    await database.into(database.exchangeRates).insert(
      ExchangeRatesCompanion.insert(
        id: _rateId,
        baseCurrencyCode: 'CAD',
        quoteCurrencyCode: 'USD',
        numerator: 3,
        denominator: 2,
        source: 'User supplied',
        effectiveAt: 1700000000000,
        createdAt: 1700000000001,
      ),
    );

    await database.claimSyncIdentity('ledgerpulse-test-user');
    final events = await database.loadPendingSyncEvents();
    expect(events.map((event) => event.entityType).toList(),
        ['currency', 'exchange_rate']);
  });

  test('remote currency is applied before its dependent manual rate', () async {
    await database.claimSyncIdentity('ledgerpulse-test-user');
    await database.applyRemoteSyncEvent(
      event: _event(
        eventId: _currencyEventId,
        entityType: 'currency',
        entityId: 'CAD',
        payload: _currencyPayload(),
      ),
      serverCreatedAtSeconds: 1700000000,
      serverCreatedAtNanoseconds: 0,
    );
    await database.applyRemoteSyncEvent(
      event: _event(
        eventId: _rateEventId,
        entityType: 'exchange_rate',
        entityId: _rateId,
        clientCreatedAt: 1700000000001,
        payload: _ratePayload(),
      ),
      serverCreatedAtSeconds: 1700000001,
      serverCreatedAtNanoseconds: 0,
    );

    expect((await database.getCurrency('CAD')).name, 'Canadian Dollar');
    final rates = await database.listManualExchangeRates();
    expect(rates, hasLength(1));
    expect(rates.single.id, _rateId);
  });

  test('out-of-order rate metadata does not block later currency sync', () async {
    await database.claimSyncIdentity('ledgerpulse-test-user');

    await database.applyRemoteSyncEvent(
      event: _event(
        eventId: _rateEventId,
        entityType: 'exchange_rate',
        entityId: _rateId,
        payload: _ratePayload(),
      ),
      serverCreatedAtSeconds: 1700000001,
      serverCreatedAtNanoseconds: 0,
    );
    expect(await database.listManualExchangeRates(), hasLength(1));
    expect((await database.getSyncProfile())?.remoteCursorSeconds, 1700000001);

    await database.applyRemoteSyncEvent(
      event: _event(
        eventId: _currencyEventId,
        entityType: 'currency',
        entityId: 'CAD',
        clientCreatedAt: 1700000000002,
        payload: _currencyPayload(),
      ),
      serverCreatedAtSeconds: 1700000002,
      serverCreatedAtNanoseconds: 0,
    );

    expect((await database.getCurrency('CAD')).name, 'Canadian Dollar');
    expect(await database.listManualExchangeRates(), hasLength(1));
    expect((await database.getSyncProfile())?.remoteCursorSeconds, 1700000002);
  });

  test('deferred currency metadata validates a previously applied transfer',
      () async {
    await database.claimSyncIdentity('ledgerpulse-test-user');
    await database.into(database.financialAccounts).insert(
      FinancialAccountsCompanion.insert(
        id: _sourceAccountId,
        name: 'USD account',
        accountType: 'cash',
        currencyCode: 'USD',
        createdAt: 1700000000000,
      ),
    );
    await database.into(database.financialAccounts).insert(
      FinancialAccountsCompanion.insert(
        id: _destinationAccountId,
        name: 'CAD account',
        accountType: 'cash',
        currencyCode: 'CAD',
        createdAt: 1700000000000,
      ),
    );

    await database.applyRemoteSyncEvent(
      event: _event(
        eventId: _transferEventId,
        entityType: 'transfer',
        entityId: _transferId,
        payload: _transferPayload(),
      ),
      serverCreatedAtSeconds: 1700000001,
      serverCreatedAtNanoseconds: 0,
    );
    expect(await database.select(database.transactions).get(), hasLength(2));

    await database.applyRemoteSyncEvent(
      event: _event(
        eventId: _currencyEventId,
        entityType: 'currency',
        entityId: 'CAD',
        clientCreatedAt: 1700000000002,
        payload: _currencyPayload(),
      ),
      serverCreatedAtSeconds: 1700000002,
      serverCreatedAtNanoseconds: 0,
    );
    expect((await database.getCurrency('CAD')).name, 'Canadian Dollar');
  });

  test('a remote transfer must match an existing manual rate record', () async {
    await database.addCurrency(
      code: 'CAD',
      name: 'Canadian Dollar',
      localizedName: 'الدولار الكندي',
      symbol: r'$',
      minorUnitScale: 2,
    );
    await database.into(database.exchangeRates).insert(
      ExchangeRatesCompanion.insert(
        id: _rateId,
        baseCurrencyCode: 'USD',
        quoteCurrencyCode: 'CAD',
        numerator: 3,
        denominator: 2,
        source: 'User supplied',
        effectiveAt: 1700000000000,
        createdAt: 1700000000001,
      ),
    );
    await database.into(database.financialAccounts).insert(
      FinancialAccountsCompanion.insert(
        id: _sourceAccountId,
        name: 'USD account',
        accountType: 'cash',
        currencyCode: 'USD',
        createdAt: 1700000000000,
      ),
    );
    await database.into(database.financialAccounts).insert(
      FinancialAccountsCompanion.insert(
        id: _destinationAccountId,
        name: 'CAD account',
        accountType: 'cash',
        currencyCode: 'CAD',
        createdAt: 1700000000000,
      ),
    );
    await database.claimSyncIdentity('ledgerpulse-test-user');

    await expectLater(
      database.applyRemoteSyncEvent(
        event: _event(
          eventId: _transferEventId,
          entityType: 'transfer',
          entityId: _transferId,
          payload: _transferPayload(
            destinationAmount: 200,
            rateNumerator: 4,
          ),
        ),
        serverCreatedAtSeconds: 1700000001,
        serverCreatedAtNanoseconds: 0,
      ),
      throwsA(isA<FormatException>()),
    );
    expect(await database.select(database.transactions).get(), isEmpty);
  });

  test('a late manual rate event must match an earlier transfer snapshot',
      () async {
    await database.addCurrency(
      code: 'CAD',
      name: 'Canadian Dollar',
      localizedName: 'الدولار الكندي',
      symbol: r'$',
      minorUnitScale: 2,
    );
    await database.into(database.financialAccounts).insert(
      FinancialAccountsCompanion.insert(
        id: _sourceAccountId,
        name: 'USD account',
        accountType: 'cash',
        currencyCode: 'USD',
        createdAt: 1700000000000,
      ),
    );
    await database.into(database.financialAccounts).insert(
      FinancialAccountsCompanion.insert(
        id: _destinationAccountId,
        name: 'CAD account',
        accountType: 'cash',
        currencyCode: 'CAD',
        createdAt: 1700000000000,
      ),
    );
    await database.claimSyncIdentity('ledgerpulse-test-user');
    await database.applyRemoteSyncEvent(
      event: _event(
        eventId: _transferEventId,
        entityType: 'transfer',
        entityId: _transferId,
        payload: _transferPayload(),
      ),
      serverCreatedAtSeconds: 1700000001,
      serverCreatedAtNanoseconds: 0,
    );

    await expectLater(
      database.applyRemoteSyncEvent(
        event: _event(
          eventId: _rateEventId,
          entityType: 'exchange_rate',
          entityId: _rateId,
          clientCreatedAt: 1700000000002,
          payload: const {
            'id': _rateId,
            'baseCurrencyCode': 'USD',
            'quoteCurrencyCode': 'CAD',
            'numerator': 4,
            'denominator': 2,
            'source': 'Changed source',
            'effectiveAt': 1700000000000,
            'createdAt': 1700000000001,
          },
        ),
        serverCreatedAtSeconds: 1700000002,
        serverCreatedAtNanoseconds: 0,
      ),
      throwsA(isA<FormatException>()),
    );
    expect(await database.listManualExchangeRates(), isEmpty);
    expect((await database.getSyncProfile())?.remoteCursorSeconds, 1700000001);
    expect(await database.select(database.transactions).get(), hasLength(2));
  });

  test('currency metadata is rejected if it makes a stored transfer inconsistent',
      () async {
    await database.claimSyncIdentity('ledgerpulse-test-user');
    await database.into(database.financialAccounts).insert(
      FinancialAccountsCompanion.insert(
        id: _sourceAccountId,
        name: 'USD account',
        accountType: 'cash',
        currencyCode: 'USD',
        createdAt: 1700000000000,
      ),
    );
    await database.into(database.financialAccounts).insert(
      FinancialAccountsCompanion.insert(
        id: _destinationAccountId,
        name: 'CAD account',
        accountType: 'cash',
        currencyCode: 'CAD',
        createdAt: 1700000000000,
      ),
    );

    await database.applyRemoteSyncEvent(
      event: _event(
        eventId: _transferEventId,
        entityType: 'transfer',
        entityId: _transferId,
        payload: _transferPayload(destinationAmount: 151),
      ),
      serverCreatedAtSeconds: 1700000001,
      serverCreatedAtNanoseconds: 0,
    );

    await expectLater(
      database.applyRemoteSyncEvent(
        event: _event(
          eventId: _currencyEventId,
          entityType: 'currency',
          entityId: 'CAD',
          clientCreatedAt: 1700000000002,
          payload: _currencyPayload(),
        ),
        serverCreatedAtSeconds: 1700000002,
        serverCreatedAtNanoseconds: 0,
      ),
      throwsA(isA<FormatException>()),
    );
    await expectLater(database.getCurrency('CAD'), throwsA(anything));
    expect((await database.getSyncProfile())?.remoteCursorSeconds, 1700000001);
    expect(await database.select(database.transactions).get(), hasLength(2));
  });

  test('a later event cannot change a currency minor-unit precision', () async {
    await database.addCurrency(
      code: 'CAD',
      name: 'Canadian Dollar',
      localizedName: 'الدولار الكندي',
      symbol: r'$',
      minorUnitScale: 2,
    );
    await database.claimSyncIdentity('ledgerpulse-test-user');
    final localEvent = (await database.loadPendingSyncEvents()).single;
    await database.markSyncEventUploaded(
      localEvent.id,
      serverCreatedAtSeconds: 1700000000,
      serverCreatedAtNanoseconds: 0,
    );
    final localPayload =
        jsonDecode(localEvent.payloadJson) as Map<String, dynamic>;
    final alteredPayload = Map<String, dynamic>.from(localPayload)
      ..['minorUnitScale'] = 0;

    await expectLater(
      database.applyRemoteSyncEvent(
        event: _event(
          eventId: _currencyEventId,
          entityType: 'currency',
          entityId: 'CAD',
          baseEventIds: [localEvent.id],
          clientCreatedAt: localEvent.createdAt + 1,
          payload: alteredPayload,
        ),
        serverCreatedAtSeconds: 1700000001,
        serverCreatedAtNanoseconds: 0,
      ),
      throwsA(anything),
    );

    expect((await database.getCurrency('CAD')).minorUnitScale, 2);
    expect((await database.getSyncProfile())?.remoteCursorSeconds, isNull);
  });

  test('a later event cannot rewrite an existing manual exchange-rate record',
      () async {
    await database.claimSyncIdentity('ledgerpulse-test-user');
    await database.applyRemoteSyncEvent(
      event: _event(
        eventId: _currencyEventId,
        entityType: 'currency',
        entityId: 'CAD',
        payload: _currencyPayload(),
      ),
      serverCreatedAtSeconds: 1700000000,
      serverCreatedAtNanoseconds: 0,
    );
    await database.applyRemoteSyncEvent(
      event: _event(
        eventId: _rateEventId,
        entityType: 'exchange_rate',
        entityId: _rateId,
        payload: _ratePayload(),
      ),
      serverCreatedAtSeconds: 1700000001,
      serverCreatedAtNanoseconds: 0,
    );

    await expectLater(
      database.applyRemoteSyncEvent(
        event: _event(
          eventId: _rateUpdateEventId,
          entityType: 'exchange_rate',
          entityId: _rateId,
          baseEventIds: const [_rateEventId],
          clientCreatedAt: 1700000000002,
          payload: _ratePayload(numerator: 4),
        ),
        serverCreatedAtSeconds: 1700000002,
        serverCreatedAtNanoseconds: 0,
      ),
      throwsA(anything),
    );

    final rate = (await database.listManualExchangeRates()).single;
    expect(rate.numerator, 3);
    expect(rate.denominator, 2);
    expect(rate.source, 'User supplied');
  });

  test('local backup round-trips custom currencies and manual exchange rates',
      () async {
    await database.addCurrency(
      code: 'CAD',
      name: 'Canadian Dollar',
      localizedName: 'الدولار الكندي',
      symbol: r'$',
      minorUnitScale: 2,
    );
    await database.addManualExchangeRate(
      baseCurrencyCode: 'CAD',
      quoteCurrencyCode: 'USD',
      numerator: 3,
      denominator: 2,
      source: 'User supplied',
      effectiveAt: DateTime.utc(2026, 1, 1),
    );
    final backup = await database.createBackup();
    expect(backup.currencies.any((row) => row['code'] == 'CAD'), isTrue);
    expect(backup.exchangeRates, hasLength(1));

    final restored = AppDatabase(executor: NativeDatabase.memory());
    try {
      await restored.restoreBackup(backup);
      expect((await restored.getCurrency('CAD')).name, 'Canadian Dollar');
      final rate = (await restored.listManualExchangeRates()).single;
      expect(rate.numerator, 3);
      expect(rate.denominator, 2);
      expect(rate.source, 'User supplied');
    } finally {
      await restored.close();
    }
  });

  test('built-in currency codes cannot be re-added as custom currencies',
      () async {
    await expectLater(
      database.addCurrency(
        code: 'USD',
        name: 'Duplicate Dollar',
        localizedName: 'دولار مكرر',
        symbol: r'$',
        minorUnitScale: 2,
      ),
      throwsArgumentError,
    );
  });

  test('local accounts and budgets reject unknown currencies', () async {
    await expectLater(
      database.createAccount(
        name: 'Unknown currency',
        accountType: 'cash',
        currencyCode: 'ZZZ',
      ),
      throwsA(isA<StateError>()),
    );
    await expectLater(
      database.createBudget(
        name: 'Unknown currency budget',
        limitMinor: 1000,
        currencyCode: 'ZZZ',
        periodType: 'monthly',
        startAt: DateTime.utc(2026, 1, 1),
        endAt: DateTime.utc(2026, 1, 31),
      ),
      throwsA(isA<StateError>()),
    );
  });
}
