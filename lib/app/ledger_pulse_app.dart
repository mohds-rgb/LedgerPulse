import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';

import '../features/accounts/presentation/accounts_screen.dart';
import '../features/budgets/presentation/budgets_screen.dart';
import '../features/categories/presentation/categories_screen.dart';
import '../features/groups/presentation/groups_screen.dart';
import '../features/analytics/presentation/analytics_screen.dart';
import '../features/transactions/presentation/home_screen.dart';
import '../features/sync/presentation/sync_screen.dart';

class LedgerPulseApp extends StatelessWidget {
  const LedgerPulseApp({super.key});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'LedgerPulse',
      debugShowCheckedModeBanner: false,
      supportedLocales: const [
        Locale('en'),
        Locale('ar'),
      ],
      localizationsDelegates: const [
        GlobalMaterialLocalizations.delegate,
        GlobalWidgetsLocalizations.delegate,
        GlobalCupertinoLocalizations.delegate,
      ],
      localeResolutionCallback: (deviceLocale, supportedLocales) {
        if (deviceLocale == null) return const Locale('en');
        for (final supported in supportedLocales) {
          if (supported.languageCode == deviceLocale.languageCode) {
            return supported;
          }
        }
        return const Locale('en');
      },
      theme: ThemeData(
        colorScheme: ColorScheme.fromSeed(
          seedColor: const Color(0xFF176B67),
          brightness: Brightness.light,
        ),
        useMaterial3: true,
        scaffoldBackgroundColor: const Color(0xFFF7F8FA),
        inputDecorationTheme: const InputDecorationTheme(
          border: OutlineInputBorder(),
        ),
      ),
      home: const _LedgerPulseShell(),
    );
  }
}

class _LedgerPulseShell extends StatefulWidget {
  const _LedgerPulseShell();

  @override
  State<_LedgerPulseShell> createState() => _LedgerPulseShellState();
}

class _LedgerPulseShellState extends State<_LedgerPulseShell> {
  int _selectedIndex = 0;

  static const _pages = [
    HomeScreen(),
    AccountsScreen(),
    BudgetsScreen(),
    AnalyticsScreen(),
    CategoriesScreen(),
    GroupsScreen(),
    SyncScreen(),
  ];

  @override
  Widget build(BuildContext context) {
    final isArabic = Localizations.localeOf(context).languageCode == 'ar';
    final labels = isArabic
        ? const ['نظرة عامة', 'الحسابات', 'الميزانيات', 'الرؤى', 'الفئات', 'المجموعات', 'المزامنة']
        : const ['Overview', 'Accounts', 'Budgets', 'Insights', 'Categories', 'Groups', 'Sync'];

    return Scaffold(
      body: IndexedStack(index: _selectedIndex, children: _pages),
      bottomNavigationBar: NavigationBar(
        selectedIndex: _selectedIndex,
        onDestinationSelected: (index) => setState(() => _selectedIndex = index),
        destinations: [
          NavigationDestination(
            icon: const Icon(Icons.space_dashboard_outlined),
            selectedIcon: const Icon(Icons.space_dashboard_rounded),
            label: labels[0],
          ),
          NavigationDestination(
            icon: const Icon(Icons.account_balance_wallet_outlined),
            selectedIcon: const Icon(Icons.account_balance_wallet),
            label: labels[1],
          ),
          NavigationDestination(
            icon: const Icon(Icons.savings_outlined),
            selectedIcon: const Icon(Icons.savings),
            label: labels[2],
          ),
          NavigationDestination(
            icon: const Icon(Icons.query_stats_outlined),
            selectedIcon: const Icon(Icons.query_stats_rounded),
            label: labels[3],
          ),
          NavigationDestination(
            icon: const Icon(Icons.category_outlined),
            selectedIcon: const Icon(Icons.category),
            label: labels[4],
          ),
          NavigationDestination(
            icon: const Icon(Icons.groups_outlined),
            selectedIcon: const Icon(Icons.groups),
            label: labels[5],
          ),
          NavigationDestination(
            icon: const Icon(Icons.cloud_sync_outlined),
            selectedIcon: const Icon(Icons.cloud_sync),
            label: labels[6],
          ),
        ],
      ),
    );
  }
}
