import 'package:intl/intl.dart';

/// Formats integer minor units without floating-point arithmetic.
String formatMinorAmount(
  int amountMinor, {
  String currencyCode = 'USD',
  int decimalDigits = 2,
}) {
  if (decimalDigits < 0 || decimalDigits > 6) {
    throw ArgumentError.value(decimalDigits, 'decimalDigits');
  }
  final negative = amountMinor < 0;
  final absolute = amountMinor.abs();
  var factor = 1;
  for (var i = 0; i < decimalDigits; i++) { factor *= 10; }
  final whole = absolute ~/ factor;
  final fraction = decimalDigits == 0
      ? ''
      : '.${(absolute % factor).toString().padLeft(decimalDigits, '0')}';
  final number = '${NumberFormat('#,##0').format(whole)}$fraction';
  return '${negative ? '−' : ''}$number $currencyCode';
}
