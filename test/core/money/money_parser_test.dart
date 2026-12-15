import 'package:flutter_test/flutter_test.dart';
import 'package:ledgerpulse/core/money/money_parser.dart';

void main() {
  group('parseAmountToMinor', () {
    test('converts decimal values without floating point arithmetic', () {
      expect(parseAmountToMinor('12.34'), 1234);
    });

    test('accepts comma as decimal separator', () {
      expect(parseAmountToMinor('12,5'), 1250);
    });

    test('pads fractional digits', () {
      expect(parseAmountToMinor('7.1'), 710);
    });

    test('rejects invalid and negative values', () {
      expect(parseAmountToMinor('-1.00'), isNull);
      expect(parseAmountToMinor('1.234'), isNull);
      expect(parseAmountToMinor('abc'), isNull);
      expect(parseAmountToMinor(''), isNull);
    });

    test('supports zero-decimal currencies', () {
      expect(parseAmountToMinor('125', decimalDigits: 0), 125);
      expect(parseAmountToMinor('12.5', decimalDigits: 0), isNull);
    });

    test('supports three-decimal currencies without rounding input', () {
      expect(parseAmountToMinor('1.234', decimalDigits: 3), 1234);
      expect(parseAmountToMinor('1.23', decimalDigits: 3), 1230);
      expect(parseAmountToMinor('1.2345', decimalDigits: 3), isNull);
    });
  });
}
