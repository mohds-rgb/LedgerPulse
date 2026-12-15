import 'dart:convert';

import 'package:drift/drift.dart';
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ledgerpulse/core/database/app_database.dart';

const _deviceId = '00000000-0000-4000-8000-000000000001';
const _currencyEventId = '00000000-0000-4000-8000-000000000002';
const _rateEventId = '00000000-0000-4000-8000-000000000003';
const _rateId = '00000000-0000-4000-8000-000000000004';

Map<String, dynamic> _event({
  required String eventId,
  required String entityType,
  required String entityId,
  required Map<String, dynamic> payload,
  int clientCreatedAt = 1700000000000,
}) => {
      'eventId': eventId,
      'deviceId': _deviceId,
      'entityType': entityType,
      'entityId': entityId,
      'operation': 'upsert',
      'baseEventIds': const <String>[],
      'schemaVersion': 1,
      'clientCreatedAt': clientCreatedAt,
      'payload': payload,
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
      symbol: r',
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

    final currencyPayload =
        jsonDecode(events.first.payloadJson) as Map<String, dynamic>;
    expect(currencyPayload['code'], 'CAD');
    expect(currencyPayload['minorUnitScale'], 2);

    final ratePayload =
        jsonDecode(events.last.payloadJson) as Map<String, dynamic>;
    expect(ratePayload['baseCurrencyCode'], 'CAD');
    expect(ratePayload['quoteCurrencyCode'], 'USD');
    expect(ratePayload['numerator'], 3);
    expect(ratePayload['denominator'], 2);
  });

  test('initial cloud snapshot queues custom currencies and rates before accounts',
      () async {
    await database.into(database.currencies).insert(
          CurrenciesCompanion.insert(
            code: 'CAD',
            name: 'Canadian Dollar',
            localizedName: 'الدولار الكندي',
            symbol: r'\$',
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

  test('remote currency is applied before its dependent manual rate', () async {
    await database.claimSyncIdentity('ledgerpulse-test-user');

    await database.applyRemoteSyncEvent(
      event: _event(
        eventId: _currencyEventId,
        entityType: 'currency',
        entityId: 'CAD',
        payload: const {
          'code': 'CAD',
          'name': 'Canadian Dollar',
          'localizedName': 'الدولار الكندي',
          'symbol': r'\$',
          'minorUnitScale': 2,
          'isActive': true,
          'displayOrder': 20,
          'createdAt': 1700000000000,
        },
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
        payload: const {
          'id': _rateId,
          'baseCurrencyCode': 'CAD',
          'quoteCurrencyCode': 'USD',
          'numerator': 3,
          'denominator': 2,
          'source': 'User supplied',
          'effectiveAt': 1700000000000,
          'createdAt': 1700000000001,
        },
      ),
      serverCreatedAtSeconds: 1700000001,
      serverCreatedAtNanoseconds: 0,
    );

    expect((await database.getCurrency('CAD')).name, 'Canadian Dollar');
    final rates = await database.listManualExchangeRates();
    expect(rates, hasLength(1));
    expect(rates.single.id, _rateId);
  });

  test('remote rate with missing currency dependency is rejected atomically',
      () async {
    await database.claimSyncIdentity('ledgerpulse-test-user');

    await expectLater(
      database.applyRemoteSyncEvent(
        event: _event(
          eventId: _rateEventId,
          entityType: 'exchange_rate',
          entityId: _rateId,
          payload: const {
            'id': _rateId,
            'baseCurrencyCode': 'CAD',
            'quoteCurrencyCode': 'USD',
            'numerator': 3,
            'denominator': 2,
            'source': 'User supplied',
            'effectiveAt': 1700000000000,
            'createdAt': 1700000000001,
          },
        ),
        serverCreatedAtSeconds: 1700000001,
        serverCreatedAtNanoseconds: 0,
      ),
      throwsA(isA<RemoteEntityDependencyMissing>()),
    );

    expect(await database.listManualExchangeRates(), isEmpty);
    final profile = await database.getSyncProfile();
    expect(profile?.remoteCursorSeconds, isNull);
    final history = await database.select(database.syncEventHistory).get();
    expect(history, isEmpty);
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
,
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

    final currencyPayload =
        jsonDecode(events.first.payloadJson) as Map<String, dynamic>;
    expect(currencyPayload['code'], 'CAD');
    expect(currencyPayload['minorUnitScale'], 2);

    final ratePayload =
        jsonDecode(events.last.payloadJson) as Map<String, dynamic>;
    expect(ratePayload['baseCurrencyCode'], 'CAD');
    expect(ratePayload['quoteCurrencyCode'], 'USD');
    expect(ratePayload['numerator'], 3);
    expect(ratePayload['denominator'], 2);
  });

  test('initial cloud snapshot queues custom currencies and rates before accounts',
      () async {
    await database.into(database.currencies).insert(
          CurrenciesCompanion.insert(
            code: 'CAD',
            name: 'Canadian Dollar',
            localizedName: 'الدولار الكندي',
            symbol: r',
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

  test('remote currency is applied before its dependent manual rate', () async {
    await database.claimSyncIdentity('ledgerpulse-test-user');

    await database.applyRemoteSyncEvent(
      event: _event(
        eventId: _currencyEventId,
        entityType: 'currency',
        entityId: 'CAD',
        payload: const {
          'code': 'CAD',
          'name': 'Canadian Dollar',
          'localizedName': 'الدولار الكندي',
          'symbol': r'\$',
          'minorUnitScale': 2,
          'isActive': true,
          'displayOrder': 20,
          'createdAt': 1700000000000,
        },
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
        payload: const {
          'id': _rateId,
          'baseCurrencyCode': 'CAD',
          'quoteCurrencyCode': 'USD',
          'numerator': 3,
          'denominator': 2,
          'source': 'User supplied',
          'effectiveAt': 1700000000000,
          'createdAt': 1700000000001,
        },
      ),
      serverCreatedAtSeconds: 1700000001,
      serverCreatedAtNanoseconds: 0,
    );

    expect((await database.getCurrency('CAD')).name, 'Canadian Dollar');
    final rates = await database.listManualExchangeRates();
    expect(rates, hasLength(1));
    expect(rates.single.id, _rateId);
  });

  test('remote rate with missing currency dependency is rejected atomically',
      () async {
    await database.claimSyncIdentity('ledgerpulse-test-user');

    await expectLater(
      database.applyRemoteSyncEvent(
        event: _event(
          eventId: _rateEventId,
          entityType: 'exchange_rate',
          entityId: _rateId,
          payload: const {
            'id': _rateId,
            'baseCurrencyCode': 'CAD',
            'quoteCurrencyCode': 'USD',
            'numerator': 3,
            'denominator': 2,
            'source': 'User supplied',
            'effectiveAt': 1700000000000,
            'createdAt': 1700000000001,
          },
        ),
        serverCreatedAtSeconds: 1700000001,
        serverCreatedAtNanoseconds: 0,
      ),
      throwsA(isA<RemoteEntityDependencyMissing>()),
    );

    expect(await database.listManualExchangeRates(), isEmpty);
    final profile = await database.getSyncProfile();
    expect(profile?.remoteCursorSeconds, isNull);
    final history = await database.select(database.syncEventHistory).get();
    expect(history, isEmpty);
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
,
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

  test('remote currency is applied before its dependent manual rate', () async {
    await database.claimSyncIdentity('ledgerpulse-test-user');

    await database.applyRemoteSyncEvent(
      event: _event(
        eventId: _currencyEventId,
        entityType: 'currency',
        entityId: 'CAD',
        payload: const {
          'code': 'CAD',
          'name': 'Canadian Dollar',
          'localizedName': 'الدولار الكندي',
          'symbol': r',
          'minorUnitScale': 2,
          'isActive': true,
          'displayOrder': 20,
          'createdAt': 1700000000000,
        },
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
        payload: const {
          'id': _rateId,
          'baseCurrencyCode': 'CAD',
          'quoteCurrencyCode': 'USD',
          'numerator': 3,
          'denominator': 2,
          'source': 'User supplied',
          'effectiveAt': 1700000000000,
          'createdAt': 1700000000001,
        },
      ),
      serverCreatedAtSeconds: 1700000001,
      serverCreatedAtNanoseconds: 0,
    );

    expect((await database.getCurrency('CAD')).name, 'Canadian Dollar');
    final rates = await database.listManualExchangeRates();
    expect(rates, hasLength(1));
    expect(rates.single.id, _rateId);
  });

  test('remote rate with missing currency dependency is rejected atomically',
      () async {
    await database.claimSyncIdentity('ledgerpulse-test-user');

    await expectLater(
      database.applyRemoteSyncEvent(
        event: _event(
          eventId: _rateEventId,
          entityType: 'exchange_rate',
          entityId: _rateId,
          payload: const {
            'id': _rateId,
            'baseCurrencyCode': 'CAD',
            'quoteCurrencyCode': 'USD',
            'numerator': 3,
            'denominator': 2,
            'source': 'User supplied',
            'effectiveAt': 1700000000000,
            'createdAt': 1700000000001,
          },
        ),
        serverCreatedAtSeconds: 1700000001,
        serverCreatedAtNanoseconds: 0,
      ),
      throwsA(isA<RemoteEntityDependencyMissing>()),
    );

    expect(await database.listManualExchangeRates(), isEmpty);
    final profile = await database.getSyncProfile();
    expect(profile?.remoteCursorSeconds, isNull);
    final history = await database.select(database.syncEventHistory).get();
    expect(history, isEmpty);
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
,
          'minorUnitScale': 2,
          'isActive': true,
          'displayOrder': 20,
          'createdAt': 1700000000000,
        },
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
        payload: const {
          'id': _rateId,
          'baseCurrencyCode': 'CAD',
          'quoteCurrencyCode': 'USD',
          'numerator': 3,
          'denominator': 2,
          'source': 'User supplied',
          'effectiveAt': 1700000000000,
          'createdAt': 1700000000001,
        },
      ),
      serverCreatedAtSeconds: 1700000001,
      serverCreatedAtNanoseconds: 0,
    );

    expect((await database.getCurrency('CAD')).name, 'Canadian Dollar');
    final rates = await database.listManualExchangeRates();
    expect(rates, hasLength(1));
    expect(rates.single.id, _rateId);
  });

  test('remote rate with missing currency dependency is rejected atomically',
      () async {
    await database.claimSyncIdentity('ledgerpulse-test-user');

    await expectLater(
      database.applyRemoteSyncEvent(
        event: _event(
          eventId: _rateEventId,
          entityType: 'exchange_rate',
          entityId: _rateId,
          payload: const {
            'id': _rateId,
            'baseCurrencyCode': 'CAD',
            'quoteCurrencyCode': 'USD',
            'numerator': 3,
            'denominator': 2,
            'source': 'User supplied',
            'effectiveAt': 1700000000000,
            'createdAt': 1700000000001,
          },
        ),
        serverCreatedAtSeconds: 1700000001,
        serverCreatedAtNanoseconds: 0,
      ),
      throwsA(isA<RemoteEntityDependencyMissing>()),
    );

    expect(await database.listManualExchangeRates(), isEmpty);
    final profile = await database.getSyncProfile();
    expect(profile?.remoteCursorSeconds, isNull);
    final history = await database.select(database.syncEventHistory).get();
    expect(history, isEmpty);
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
