/// Parses a decimal amount into integer minor units without floating-point math.
///
/// Pass the selected currency minor-unit precision through [decimalDigits].
int? parseAmountToMinor(String input, {int decimalDigits = 2}) {
  final value = input.trim().replaceAll(',', '.');
  if (value.isEmpty || decimalDigits < 0 || decimalDigits > 6) return null;

  final pattern = RegExp(
    decimalDigits == 0
        ? r'^((?:0|[1-9]\d*))
        : '^((?:0|[1-9]\\d*))(?:\\.(\\d{1,$decimalDigits}))?\$',
  );
  final match = pattern.firstMatch(value);
  if (match == null) return null;

  final whole = int.tryParse(match.group(1) ?? '');
  if (whole == null) return null;

  final fractionText = decimalDigits == 0
      ? ''
      : (match.group(2) ?? '').padRight(decimalDigits, '0');
  final fraction = fractionText.isEmpty ? 0 : int.tryParse(fractionText);
  if (fraction == null) return null;

  final multiplier = _powerOfTen(decimalDigits);
  if (whole > (0x7FFFFFFFFFFFFFFF - fraction) ~/ multiplier) return null;
  return whole * multiplier + fraction;
}

int _powerOfTen(int digits) {
  var result = 1;
  for (var i = 0; i < digits; i++) {
    result *= 10;
  }
  return result;
}

        : '^((?:0|[1-9]\\d*))(?:\\.(\\d{1,$decimalDigits}))?\$',
  );
  final match = pattern.firstMatch(value);
  if (match == null) return null;

  final whole = int.tryParse(match.group(1) ?? '');
  if (whole == null) return null;

  final fractionText = decimalDigits == 0
      ? ''
      : (match.group(2) ?? '').padRight(decimalDigits, '0');
  final fraction = fractionText.isEmpty ? 0 : int.tryParse(fractionText);
  if (fraction == null) return null;

  final multiplier = _powerOfTen(decimalDigits);
  if (whole > (0x7FFFFFFFFFFFFFFF - fraction) ~/ multiplier) return null;
  return whole * multiplier + fraction;
}

int _powerOfTen(int digits) {
  var result = 1;
  for (var i = 0; i < digits; i++) {
    result *= 10;
  }
  return result;
}
