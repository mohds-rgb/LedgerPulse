import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ledgerpulse/core/localization/ledger_text.dart';

void main() {
  testWidgets('ledgerText selects Arabic copy for an Arabic locale', (tester) async {
    await tester.pumpWidget(
      MaterialApp(
        locale: const Locale('ar'),
        supportedLocales: const [Locale('en'), Locale('ar')],
        localizationsDelegates: GlobalMaterialLocalizations.delegates,
        home: Builder(
          builder: (context) => Text(
            ledgerText(context, en: 'Accounts', ar: 'الحسابات'),
          ),
        ),
      ),
    );

    expect(find.text('الحسابات'), findsOneWidget);
  });

  testWidgets('ledgerText selects English copy for an English locale', (tester) async {
    await tester.pumpWidget(
      MaterialApp(
        locale: const Locale('en'),
        supportedLocales: const [Locale('en'), Locale('ar')],
        home: Builder(
          builder: (context) => Text(
            ledgerText(context, en: 'Accounts', ar: 'الحسابات'),
          ),
        ),
      ),
    );

    expect(find.text('Accounts'), findsOneWidget);
  });
}
