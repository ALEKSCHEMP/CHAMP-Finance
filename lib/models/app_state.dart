import 'package:flutter/material.dart' show ThemeMode;

import 'account.dart';
import 'currency.dart';
import 'currency_rate.dart';
import 'savings_goal.dart';
import 'transaction.dart';

enum AnalyticsTab {
  categories('Расходы'),
  cashflow('Доход / Расход'),
  allocation('Активы');

  const AnalyticsTab(this.label);

  final String label;

  static AnalyticsTab fromName(String? value) {
    return AnalyticsTab.values.firstWhere(
      (t) => t.name == value,
      orElse: () => AnalyticsTab.categories,
    );
  }
}

class ChampAppState {
  const ChampAppState({
    this.themeMode = ThemeMode.system,
    required this.baseCurrency,
    required this.analyticsTab,
    required this.rates,
    required this.goals,
    required this.accounts,
    required this.transactions,
    this.expenseCategories = kDefaultExpenseCategoryTree,
    this.isCleanSlateMode = false,
  });

  /// Режим темы оформления приложения (`system`, `light`, `dark`).
  final ThemeMode themeMode;

  /// Удобный флаг для обратной совместимости (true при явно выбранной тёмной теме).
  bool get isDark => themeMode == ThemeMode.dark;

  final ChampCurrency baseCurrency;
  final AnalyticsTab analyticsTab;
  final CurrencyRatesSnapshot rates;
  final List<SavingsGoal> goals;
  final List<Account> accounts;
  final List<Transaction> transactions;

  /// Пользовательское двухуровневое дерево категорий расходов: Раздел -> Подразделы.
  final Map<String, List<String>> expenseCategories;

  /// `true`, если профиль создан с чистого листа или пользователь самостоятельно
  /// управляет составом кошельков (отключает принудительную миграцию UA-карт).
  final bool isCleanSlateMode;

  /// Упорядоченный список всех разделов расходов (включая пользовательские).
  List<String> get expenseCategoryNames {
    final names = <String>[...expenseCategories.keys];
    if (!names.contains('Другое')) {
      names.add('Другое');
    }
    return names;
  }

  /// Возвращает список подразделов для указанного раздела расходов.
  List<String> subCategoriesFor(String category) {
    final direct = expenseCategories[category];
    if (direct != null) return direct;
    final lower = category.trim().toLowerCase();
    for (final entry in expenseCategories.entries) {
      if (entry.key.toLowerCase() == lower) {
        return entry.value;
      }
    }
    return const <String>[];
  }

  /// Полный список категорий для фильтра истории транзакций (включая пользовательские).
  List<String> get allFilterCategories => <String>{
        ...expenseCategoryNames,
        ...kIncomeCategories,
        'Цели',
        'Накопления',
        'Перевод',
      }.toList();

  double get totalAssetsInBase {
    double sum = 0;
    for (final acc in accounts) {
      sum += rates.convert(acc.ownFunds, acc.currency, baseCurrency);
    }
    return sum;
  }

  double get totalDebtInBase {
    double sum = 0;
    for (final acc in accounts) {
      if (acc.usedCredit > 0) {
        sum += rates.convert(acc.usedCredit, acc.currency, baseCurrency);
      }
    }
    return sum;
  }

  double get netWorthInBase => totalAssetsInBase - totalDebtInBase;

  Account? accountById(String id) {
    for (final acc in accounts) {
      if (acc.id == id) return acc;
    }
    return null;
  }

  SavingsGoal? goalById(String id) {
    for (final g in goals) {
      if (g.id == id) return g;
    }
    return null;
  }

  /// Преобразует строковое значение (`light`, `dark`, `system`) в `ThemeMode`.
  static ThemeMode parseThemeMode(String? raw) {
    switch (raw?.trim().toLowerCase()) {
      case 'light':
        return ThemeMode.light;
      case 'dark':
        return ThemeMode.dark;
      case 'system':
      default:
        return ThemeMode.system;
    }
  }

  ChampAppState copyWith({
    ThemeMode? themeMode,
    bool? isDark,
    ChampCurrency? baseCurrency,
    AnalyticsTab? analyticsTab,
    CurrencyRatesSnapshot? rates,
    List<SavingsGoal>? goals,
    List<Account>? accounts,
    List<Transaction>? transactions,
    Map<String, List<String>>? expenseCategories,
    bool? isCleanSlateMode,
  }) {
    final resolvedThemeMode = themeMode ??
        (isDark != null ? (isDark ? ThemeMode.dark : ThemeMode.light) : null) ??
        this.themeMode;
    return ChampAppState(
      themeMode: resolvedThemeMode,
      baseCurrency: baseCurrency ?? this.baseCurrency,
      analyticsTab: analyticsTab ?? this.analyticsTab,
      rates: rates ?? this.rates,
      goals: goals ?? this.goals,
      accounts: accounts ?? this.accounts,
      transactions: transactions ?? this.transactions,
      expenseCategories: expenseCategories ?? this.expenseCategories,
      isCleanSlateMode: isCleanSlateMode ?? this.isCleanSlateMode,
    );
  }

  Map<String, dynamic> toJson() => <String, dynamic>{
        'theme': themeMode.name,
        'baseCurrency': baseCurrency.code,
        'analyticsTab': analyticsTab.name,
        'rates': rates.toJson(),
        'goals': goals.map((g) => g.toJson()).toList(),
        'accounts': accounts.map((a) => a.toJson()).toList(),
        'transactions': transactions.map((t) => t.toJson()).toList(),
        'expenseCategories': <String, List<String>>{
          for (final entry in expenseCategories.entries)
            entry.key: List<String>.from(entry.value),
        },
        'isCleanSlateMode': isCleanSlateMode,
      };

  static Map<String, List<String>> _parseExpenseCategories(dynamic raw) {
    if (raw is! Map) {
      return defaultExpenseCategoryTree();
    }
    final result = <String, List<String>>{};
    raw.forEach((key, value) {
      final catName = key.toString().trim();
      if (catName.isEmpty) return;
      final subs = <String>[];
      if (value is List) {
        for (final item in value) {
          final subName = item.toString().trim();
          if (subName.isNotEmpty &&
              !subs.any((s) => s.toLowerCase() == subName.toLowerCase())) {
            subs.add(subName);
          }
        }
      }
      result[catName] = subs;
    });
    if (result.isEmpty) {
      return defaultExpenseCategoryTree();
    }
    if (!result.containsKey('Другое')) {
      result['Другое'] = List<String>.from(
        kDefaultExpenseCategoryTree['Другое'] ?? const <String>[],
      );
    }
    return result;
  }

  factory ChampAppState.fromJson(Map<String, dynamic> json) {
    final rawAccounts = json['accounts'] as List<dynamic>? ?? const <dynamic>[];
    final rawTransactions =
        json['transactions'] as List<dynamic>? ?? const <dynamic>[];

    final parsedAccounts = rawAccounts
        .whereType<Map<String, dynamic>>()
        .map(Account.fromJson)
        .toList();

    final isCleanSlate = json['isCleanSlateMode'] == true ||
        (json.containsKey('accounts') && parsedAccounts.isEmpty);

    // Поддержка обратной совместимости со старыми снимками без поля `goals`.
    List<SavingsGoal> parsedGoals;
    if (json.containsKey('goals') && json['goals'] is List<dynamic>) {
      parsedGoals = (json['goals'] as List<dynamic>)
          .whereType<Map<String, dynamic>>()
          .map(SavingsGoal.fromJson)
          .toList();
    } else if (isCleanSlate) {
      parsedGoals = const <SavingsGoal>[];
    } else {
      Account? envelope;
      for (final acc in parsedAccounts) {
        if (acc.id == 'privat_envelope') {
          envelope = acc;
          break;
        }
      }
      parsedGoals = <SavingsGoal>[
        SavingsGoal(
          id: 'goal_reserve',
          title: 'Резервный фонд',
          targetAmount: envelope?.goal ?? 50000.0,
          currentAmount: envelope?.balance ?? 0.0,
          currency: ChampCurrency.uah,
          incomePercent: 10.0,
          linkedAccountId: 'privat_envelope',
        ),
      ];
    }

    return ChampAppState(
      themeMode: parseThemeMode(json['theme'] as String?),
      baseCurrency: ChampCurrency.fromCode(json['baseCurrency'] as String?),
      analyticsTab: AnalyticsTab.fromName(json['analyticsTab'] as String?),
      rates: json['rates'] is Map<String, dynamic>
          ? CurrencyRatesSnapshot.fromJson(
              json['rates'] as Map<String, dynamic>,
            )
          : const CurrencyRatesSnapshot(),
      goals: parsedGoals,
      accounts: parsedAccounts,
      transactions: rawTransactions
          .whereType<Map<String, dynamic>>()
          .map(Transaction.fromJson)
          .toList(),
      expenseCategories: _parseExpenseCategories(json['expenseCategories']),
      isCleanSlateMode: isCleanSlate,
    );
  }
}
