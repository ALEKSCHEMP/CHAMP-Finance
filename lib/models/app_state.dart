import 'account.dart';
import 'currency.dart';
import 'currency_rate.dart';
import 'savings_rule.dart';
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
    required this.isDark,
    required this.baseCurrency,
    required this.analyticsTab,
    required this.rates,
    required this.savingsRule,
    required this.accounts,
    required this.transactions,
  });

  final bool isDark;
  final ChampCurrency baseCurrency;
  final AnalyticsTab analyticsTab;
  final CurrencyRatesSnapshot rates;
  final SavingsRule savingsRule;
  final List<Account> accounts;
  final List<Transaction> transactions;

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

  ChampAppState copyWith({
    bool? isDark,
    ChampCurrency? baseCurrency,
    AnalyticsTab? analyticsTab,
    CurrencyRatesSnapshot? rates,
    SavingsRule? savingsRule,
    List<Account>? accounts,
    List<Transaction>? transactions,
  }) {
    return ChampAppState(
      isDark: isDark ?? this.isDark,
      baseCurrency: baseCurrency ?? this.baseCurrency,
      analyticsTab: analyticsTab ?? this.analyticsTab,
      rates: rates ?? this.rates,
      savingsRule: savingsRule ?? this.savingsRule,
      accounts: accounts ?? this.accounts,
      transactions: transactions ?? this.transactions,
    );
  }

  Map<String, dynamic> toJson() => <String, dynamic>{
        'theme': isDark ? 'dark' : 'light',
        'baseCurrency': baseCurrency.code,
        'analyticsTab': analyticsTab.name,
        'rates': rates.toJson(),
        'savingsRules': savingsRule.toJson(),
        'accounts': accounts.map((a) => a.toJson()).toList(),
        'transactions': transactions.map((t) => t.toJson()).toList(),
      };

  factory ChampAppState.fromJson(Map<String, dynamic> json) {
    final rawAccounts = json['accounts'] as List<dynamic>? ?? const <dynamic>[];
    final rawTransactions =
        json['transactions'] as List<dynamic>? ?? const <dynamic>[];

    return ChampAppState(
      isDark: (json['theme'] as String? ?? 'dark') == 'dark',
      baseCurrency: ChampCurrency.fromCode(json['baseCurrency'] as String?),
      analyticsTab: AnalyticsTab.fromName(json['analyticsTab'] as String?),
      rates: json['rates'] is Map<String, dynamic>
          ? CurrencyRatesSnapshot.fromJson(
              json['rates'] as Map<String, dynamic>,
            )
          : const CurrencyRatesSnapshot(),
      savingsRule: json['savingsRules'] is Map<String, dynamic>
          ? SavingsRule.fromJson(json['savingsRules'] as Map<String, dynamic>)
          : const SavingsRule(),
      accounts: rawAccounts
          .whereType<Map<String, dynamic>>()
          .map(Account.fromJson)
          .toList(),
      transactions: rawTransactions
          .whereType<Map<String, dynamic>>()
          .map(Transaction.fromJson)
          .toList(),
    );
  }
}
