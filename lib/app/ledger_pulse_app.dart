import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:intl/intl.dart';

import '../core/localization/locale_preference_store.dart';

import '../features/accounts/presentation/accounts_screen.dart';
import '../features/budgets/presentation/budgets_screen.dart';
import '../features/categories/presentation/categories_screen.dart';
import '../features/groups/presentation/groups_screen.dart';
import '../features/analytics/presentation/analytics_screen.dart';
import '../features/transactions/presentation/home_screen.dart';
import '../features/sync/presentation/sync_screen.dart';

class LedgerPulseApp extends StatefulWidget {
  const LedgerPulseApp({super.key});

  @override
  State<LedgerPulseApp> createState() => _LedgerPulseAppState();
}

class _LedgerPulseAppState extends State<LedgerPulseApp> {
  final LocalePreferenceStore _localeStore = LocalePreferenceStore();
  Locale? _locale;
  bool _userChangedLocale = false;

  @override
  void initState() {
    super.initState();
    _restoreLocale();
  }

  Future<void> _restoreLocale() async {
    final languageCode = await _localeStore.read();
    if (!mounted || _userChangedLocale || languageCode == null) return;
    setState(() => _locale = Locale(languageCode));
  }

  void _toggleLanguage() {
    final current = _locale?.languageCode ??
        (WidgetsBinding.instance.platformDispatcher.locale.languageCode == 'ar'
            ? 'ar'
            : 'en');
    final next = current == 'ar' ? 'en' : 'ar';
    _userChangedLocale = true;
    setState(() => _locale = Locale(next));
    _localeStore.write(next);
  }

  @override
  Widget build(BuildContext context) {
    final deviceLocale = WidgetsBinding.instance.platformDispatcher.locale;
    final activeLocale = _locale ??
        (deviceLocale.languageCode == 'ar' ? const Locale('ar') : const Locale('en'));
    Intl.defaultLocale = activeLocale.languageCode;
    return MaterialApp(
      locale: activeLocale,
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
      home: _LedgerPulseShell(onToggleLanguage: _toggleLanguage),
    );
  }
}

class _LedgerPulseShell extends StatefulWidget {
  const _LedgerPulseShell({required this.onToggleLanguage});

  final VoidCallback onToggleLanguage;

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
        ? const ['نظرة عامة', 'الحسابات', 'الميزانيات', 'الرؤى', 'الفئات', 'المجموعات', 'المزامنة', 'English']
        : const ['Overview', 'Accounts', 'Budgets', 'Insights', 'Categories', 'Groups', 'Sync', 'العربية'];

    return Scaffold(
      body: IndexedStack(index: _selectedIndex, children: _pages),
      bottomNavigationBar: NavigationBar(
        selectedIndex: _selectedIndex,
        onDestinationSelected: (index) {
          if (index == 7) {
            widget.onToggleLanguage();
            return;
          }
          setState(() => _selectedIndex = index);
        },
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
          NavigationDestination(
            icon: const Icon(Icons.language),
            selectedIcon: const Icon(Icons.translate),
            label: labels[7],
          ),
        ],
      ),
    );
  }
}
