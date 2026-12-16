import 'package:flutter_test/flutter_test.dart';
import 'package:intl/intl.dart';
import 'package:ledgerpulse/core/money/money_format.dart';

void main() {
  test('formats zero-decimal currencies', () {
    expect(formatMinorAmount(1234, currencyCode: 'JPY', decimalDigits: 0),
        '1,234 JPY');
  });

  test('formats three-decimal currencies', () {
    expect(formatMinorAmount(12345, currencyCode: 'BHD', decimalDigits: 3),
        '12.345 BHD');
  });

  test('retains the legacy two-decimal default', () {
    expect(formatMinorAmount(1234), '12.34 USD');
  });
  test('uses the active locale decimal separator and localized digits', () {
    final previousLocale = Intl.defaultLocale;
    Intl.defaultLocale = 'ar';
    try {
      final expected = '${NumberFormat('#,##0').format(12)}'
          '${NumberFormat.decimalPattern().symbols.DECIMAL_SEP}'
          '${NumberFormat('0').format(345)} BHD';
      expect(
        formatMinorAmount(12345, currencyCode: 'BHD', decimalDigits: 3),
        expected,
      );
    } finally {
      Intl.defaultLocale = previousLocale;
    }
  });

}
