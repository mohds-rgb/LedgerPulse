import 'package:flutter/widgets.dart';

/// Returns a concise UI label in the active app language.
///
/// User-entered content, financial values, identifiers, and server responses
/// must not be passed through this helper.
String ledgerText(
  BuildContext context, {
  required String en,
  required String ar,
}) {
  return Localizations.localeOf(context).languageCode == 'ar' ? ar : en;
}
