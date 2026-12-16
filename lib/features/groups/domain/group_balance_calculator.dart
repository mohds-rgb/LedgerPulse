import 'group_split_calculator.dart';

/// Replays the immutable group ledger using exact integer minor units.
class GroupBalanceCalculator {
  GroupBalanceCalculator._();

  static Map<String, int> calculate(Iterable<Map<String, dynamic>> entries) {
    final balances = <String, BigInt>{};
    void add(String memberId, BigInt delta) {
      balances[memberId] = (balances[memberId] ?? BigInt.zero) + delta;
    }

    for (final entry in entries) {
      final rawAmount = entry['amountMinor'];
      if (rawAmount is! int ||
          rawAmount <= 0 ||
          rawAmount > GroupSplitCalculator.maxSafeMinor) {
        throw const FormatException('A group ledger entry has an invalid amount.');
      }
      final amount = BigInt.from(rawAmount);
      switch (entry['type']) {
        case 'expense':
          final payer = entry['paidByMemberId'];
          final rawSplits = entry['splitAmounts'];
          if (payer is! String || payer.isEmpty || rawSplits is! Map) {
            throw const FormatException('A group expense has invalid payer or split data.');
          }
          final splits = <String, int>{};
          for (final item in rawSplits.entries) {
            if (item.key is! String || item.value is! int || (item.value as int) < 0) {
              throw const FormatException('A group expense contains an invalid split allocation.');
            }
            splits[item.key as String] = item.value as int;
          }
          GroupSplitCalculator.validateExact(
            amountMinor: rawAmount,
            allocations: splits,
          );
          if (!splits.containsKey(payer)) {
            throw const FormatException('A group expense split omits its payer.');
          }
          add(payer, amount);
          for (final split in splits.entries) {
            add(split.key, -BigInt.from(split.value));
          }
          break;
        case 'settlement':
          final from = entry['fromMemberId'];
          final to = entry['toMemberId'];
          if (from is! String || to is! String || from.isEmpty || to.isEmpty || from == to) {
            throw const FormatException('A group settlement has invalid participants.');
          }
          add(from, amount);
          add(to, -amount);
          break;
        default:
          throw const FormatException('A group ledger entry has an unsupported type.');
      }
    }

    return {
      for (final item in balances.entries)
        if (item.value != BigInt.zero)
          item.key: _toSafeInt(item.value),
    };
  }

  static void validateSettlement({
    required int amountMinor,
    required int fromBalanceMinor,
    required int toBalanceMinor,
  }) {
    if (amountMinor <= 0 || amountMinor > GroupSplitCalculator.maxSafeMinor) {
      throw ArgumentError('Settlement amount is outside the safe integer range.');
    }
    final maxSafeMinor = GroupSplitCalculator.maxSafeMinor;
    if (fromBalanceMinor < -maxSafeMinor || fromBalanceMinor > maxSafeMinor ||
        toBalanceMinor < -maxSafeMinor || toBalanceMinor > maxSafeMinor) {
      throw ArgumentError('Settlement balances are outside the safe integer range.');
    }
    if (fromBalanceMinor >= 0 || toBalanceMinor <= 0 ||
        BigInt.from(amountMinor) > -BigInt.from(fromBalanceMinor) ||
        BigInt.from(amountMinor) > BigInt.from(toBalanceMinor)) {
      throw ArgumentError('Settlement must reduce an existing debtor and creditor balance without overpaying either side.');
    }
  }

  static int _toSafeInt(BigInt value) {
    final max = BigInt.from(GroupSplitCalculator.maxSafeMinor);
    if (value > max || value < -max) {
      throw const FormatException('A group member balance exceeds the safe integer range.');
    }
    return value.toInt();
  }
}
