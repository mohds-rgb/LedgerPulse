import 'package:flutter_test/flutter_test.dart';
import 'package:ledgerpulse/features/groups/domain/group_balance_calculator.dart';

const GroupBalanceCalculatorSafeLimit = 9007199254740991;\n\nvoid main() {
  test('replays expenses and settlements into exact net balances', () {
    final balances = GroupBalanceCalculator.calculate([
      {
        'type': 'expense',
        'amountMinor': 100,
        'paidByMemberId': 'alice',
        'splitAmounts': {'alice': 50, 'bob': 50},
      },
      {
        'type': 'settlement',
        'amountMinor': 20,
        'fromMemberId': 'bob',
        'toMemberId': 'alice',
      },
    ]);

    expect(balances, {'alice': 30, 'bob': -30});
  });

  test('supports a payer who does not consume the expense', () {
    final balances = GroupBalanceCalculator.calculate([
      {
        'type': 'expense',
        'amountMinor': 90,
        'paidByMemberId': 'sponsor',
        'splitAmounts': {'sponsor': 0, 'alice': 45, 'bob': 45},
      },
    ]);

    expect(balances, {'sponsor': 90, 'alice': -45, 'bob': -45});
  });

  test('rejects split totals that do not match the expense', () {
    expect(
      () => GroupBalanceCalculator.calculate([
        {
          'type': 'expense',
          'amountMinor': 100,
          'paidByMemberId': 'alice',
          'splitAmounts': {'alice': 50, 'bob': 40},
        },
      ]),
      throwsArgumentError,
    );
  });

  test('rejects balances outside the safe integer range', () {
    expect(
      () => GroupBalanceCalculator.calculate([
        {
          'type': 'expense',
          'amountMinor': 9007199254740991,
          'paidByMemberId': 'alice',
          'splitAmounts': {'bob': 9007199254740991},
        },
        {
          'type': 'expense',
          'amountMinor': 1,
          'paidByMemberId': 'alice',
          'splitAmounts': {'bob': 1},
        },
      ]),
      throwsFormatException,
    );
  });
  group('GroupBalanceCalculator.validateSettlement', () {
    test('allows a partial settlement within both balances', () {
      expect(
        () => GroupBalanceCalculator.validateSettlement(
          amountMinor: 25,
          fromBalanceMinor: -60,
          toBalanceMinor: 40,
        ),
        returnsNormally,
      );
    });

    test('rejects settlement larger than either outstanding side', () {
      expect(
        () => GroupBalanceCalculator.validateSettlement(
          amountMinor: 41,
          fromBalanceMinor: -60,
          toBalanceMinor: 40,
        ),
        throwsArgumentError,
      );
    });

    test('rejects settlement from a non-debtor or to a non-creditor', () {
      expect(
        () => GroupBalanceCalculator.validateSettlement(
          amountMinor: 10,
          fromBalanceMinor: 5,
          toBalanceMinor: 40,
        ),
        throwsArgumentError,
      );
    });
  });


    test('rejects settlement balances outside the safe integer range', () {
      expect(
        () => GroupBalanceCalculator.validateSettlement(
          amountMinor: 10,
          fromBalanceMinor: -GroupBalanceCalculatorSafeLimit - 1,
          toBalanceMinor: 20,
        ),
        throwsArgumentError,
      );
      expect(
        () => GroupBalanceCalculator.validateSettlement(
          amountMinor: 10,
          fromBalanceMinor: -20,
          toBalanceMinor: GroupBalanceCalculatorSafeLimit + 1,
        ),
        throwsArgumentError,
      );
    });
}
