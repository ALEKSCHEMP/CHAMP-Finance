import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../core/utils/money_formatter.dart';
import '../models/models.dart';
import 'rates_service.dart';
import 'storage_service.dart';

/// Must be overridden in `ProviderScope` in `main.dart` (or in tests).
final storageServiceProvider = Provider<StorageService>((ref) {
  throw UnimplementedError(
    'storageServiceProvider must be overridden with a StorageService instance',
  );
});

final ratesServiceProvider = Provider<RatesService>((ref) {
  final service = RatesService();
  ref.onDispose(service.dispose);
  return service;
});

final champStateProvider =
    NotifierProvider<ChampStateNotifier, ChampAppState>(ChampStateNotifier.new);

class TransactionActionFeedback {
  const TransactionActionFeedback({
    required this.primaryMessage,
    this.autoSaveMessage,
  });

  final String primaryMessage;
  final String? autoSaveMessage;
}

class ChampStateNotifier extends Notifier<ChampAppState> {
  int _idSequence = 0;

  @override
  ChampAppState build() {
    final storage = ref.read(storageServiceProvider);
    return storage.loadState();
  }

  String _nextId(String prefix) {
    _idSequence++;
    return '${prefix}_${DateTime.now().microsecondsSinceEpoch}_$_idSequence';
  }

  void _commit(ChampAppState next) {
    state = next;
    ref.read(storageServiceProvider).saveState(next);
  }

  void toggleTheme() {
    _commit(state.copyWith(isDark: !state.isDark));
  }

  void setBaseCurrency(ChampCurrency currency) {
    _commit(state.copyWith(baseCurrency: currency));
  }

  void setAnalyticsTab(AnalyticsTab tab) {
    _commit(state.copyWith(analyticsTab: tab));
  }

  void updateRates(CurrencyRatesSnapshot rates) {
    _commit(state.copyWith(rates: rates));
  }

  void simulateMarketRates() {
    final service = ref.read(ratesServiceProvider);
    final updated = service.simulateMarketJitter(state.rates);
    _commit(state.copyWith(rates: updated));
  }

  Future<bool> refreshLiveRates() async {
    final service = ref.read(ratesServiceProvider);
    final fetched = await service.fetchLiveOrFallback(fallback: state.rates);
    final changed = fetched.source != state.rates.source ||
        fetched.usd != state.rates.usd ||
        fetched.eur != state.rates.eur;
    _commit(state.copyWith(rates: fetched));
    return changed;
  }

  void updateSavingsRule(SavingsRule rule) {
    _commit(state.copyWith(savingsRule: rule));
  }

  void updateAccount({
    required String accountId,
    required String name,
    required double balance,
    double? creditLimit,
    double? goal,
  }) {
    final updatedAccounts = state.accounts.map((acc) {
      if (acc.id != accountId) return acc;
      return acc.copyWith(
        name: name.trim().isEmpty ? acc.name : name.trim(),
        balance: balance,
        creditLimit: acc.type == AccountType.credit
            ? (creditLimit ?? acc.creditLimit)
            : acc.creditLimit,
        goal: acc.type == AccountType.envelope ? (goal ?? acc.goal) : acc.goal,
      );
    }).toList();
    _commit(state.copyWith(accounts: updatedAccounts));
  }

  /// Adds an expense, income, or transfer and triggers CHAMP auto-savings rules.
  TransactionActionFeedback? addTransaction({
    required TransactionType type,
    required String accountId,
    String? toAccountId,
    required double amount,
    required String category,
    required String description,
    String? date,
  }) {
    if (amount <= 0) return null;

    final accounts = List<Account>.from(state.accounts);
    final transactions = List<Transaction>.from(state.transactions);
    var savingsRule = state.savingsRule;

    final accIndex = accounts.indexWhere((a) => a.id == accountId);
    if (accIndex == -1) return null;
    final account = accounts[accIndex];

    final txDate = date ?? MoneyFormatter.formatIsoDate(DateTime.now());
    String? autoSaveMsg;

    if (type == TransactionType.expense) {
      accounts[accIndex] = account.copyWith(balance: account.balance - amount);
      transactions.insert(
        0,
        Transaction(
          id: _nextId('tx'),
          date: txDate,
          type: TransactionType.expense,
          accountId: account.id,
          amount: amount,
          currency: account.currency,
          category: category,
          description: description,
        ),
      );

      // Auto-savings rule 1: Round-up on UAH card & credit card expenses.
      final isEligibleCard = account.currency == ChampCurrency.uah &&
          account.id != 'privat_envelope' &&
          (account.type == AccountType.card ||
              account.type == AccountType.credit);
      if (isEligibleCard && savingsRule.roundUpEnabled) {
        final roundUpDiff = savingsRule.calculateRoundUpDelta(amount);
        final envIndex = accounts.indexWhere((a) => a.id == 'privat_envelope');
        if (roundUpDiff > 0 && envIndex != -1) {
          accounts[accIndex] = accounts[accIndex].copyWith(
            balance: accounts[accIndex].balance - roundUpDiff,
          );
          accounts[envIndex] = accounts[envIndex].copyWith(
            balance: accounts[envIndex].balance + roundUpDiff,
          );
          savingsRule = savingsRule.copyWith(
            totalAutoSavedUah: savingsRule.totalAutoSavedUah + roundUpDiff,
          );
          transactions.insert(
            0,
            Transaction(
              id: _nextId('tx_auto'),
              date: txDate,
              type: TransactionType.transfer,
              accountId: account.id,
              toAccountId: accounts[envIndex].id,
              amount: roundUpDiff,
              convertedAmount: roundUpDiff,
              currency: ChampCurrency.uah,
              toCurrency: ChampCurrency.uah,
              category: 'Автонакопление',
              description:
                  'Округление до ${savingsRule.roundUpStep} ₴ ($description)',
            ),
          );
          autoSaveMsg =
              'Автонакопление: +${MoneyFormatter.format(roundUpDiff, ChampCurrency.uah)} в Конверт';
        }
      }
    } else if (type == TransactionType.income) {
      accounts[accIndex] = account.copyWith(balance: account.balance + amount);
      transactions.insert(
        0,
        Transaction(
          id: _nextId('tx'),
          date: txDate,
          type: TransactionType.income,
          accountId: account.id,
          amount: amount,
          currency: account.currency,
          category: category,
          description: description,
        ),
      );

      // Auto-savings rule 2: Percentage of income routed to PrivatBank Envelope.
      if (savingsRule.incomeSaveEnabled && account.id != 'privat_envelope') {
        final saveOriginal = savingsRule.calculateIncomeSaveAmount(amount);
        final saveUah = double.parse(
          state.rates
              .convert(saveOriginal, account.currency, ChampCurrency.uah)
              .toStringAsFixed(2),
        );
        final envIndex = accounts.indexWhere((a) => a.id == 'privat_envelope');
        if (saveUah > 0 && envIndex != -1) {
          accounts[accIndex] = accounts[accIndex].copyWith(
            balance: accounts[accIndex].balance - saveOriginal,
          );
          accounts[envIndex] = accounts[envIndex].copyWith(
            balance: accounts[envIndex].balance + saveUah,
          );
          savingsRule = savingsRule.copyWith(
            totalAutoSavedUah: savingsRule.totalAutoSavedUah + saveUah,
          );
          transactions.insert(
            0,
            Transaction(
              id: _nextId('tx_auto_inc'),
              date: txDate,
              type: TransactionType.transfer,
              accountId: account.id,
              toAccountId: accounts[envIndex].id,
              amount: saveOriginal,
              convertedAmount: saveUah,
              currency: account.currency,
              toCurrency: ChampCurrency.uah,
              category: 'Автонакопление',
              description:
                  'Авто-отчисление ${savingsRule.incomeSavePercent}% с дохода',
            ),
          );
          autoSaveMsg =
              'Отложено ${savingsRule.incomeSavePercent}% в Конверт (+${MoneyFormatter.format(saveUah, ChampCurrency.uah)})';
        }
      }
    } else if (type == TransactionType.transfer) {
      if (toAccountId == null || toAccountId == account.id) return null;
      final toIndex = accounts.indexWhere((a) => a.id == toAccountId);
      if (toIndex == -1) return null;
      final toAccount = accounts[toIndex];

      final converted = double.parse(
        state.rates
            .convert(amount, account.currency, toAccount.currency)
            .toStringAsFixed(2),
      );
      accounts[accIndex] = account.copyWith(balance: account.balance - amount);
      accounts[toIndex] =
          toAccount.copyWith(balance: toAccount.balance + converted);

      transactions.insert(
        0,
        Transaction(
          id: _nextId('tx'),
          date: txDate,
          type: TransactionType.transfer,
          accountId: account.id,
          toAccountId: toAccount.id,
          amount: amount,
          convertedAmount: converted,
          currency: account.currency,
          toCurrency: toAccount.currency,
          category: category.isEmpty ? 'Перевод' : category,
          description: description.isEmpty
              ? '${account.name} → ${toAccount.name}'
              : description,
        ),
      );
    }

    _commit(
      state.copyWith(
        accounts: accounts,
        transactions: transactions,
        savingsRule: savingsRule,
      ),
    );

    final prefix = switch (type) {
      TransactionType.income => '+',
      TransactionType.expense => '−',
      TransactionType.transfer => '⇄ ',
    };
    return TransactionActionFeedback(
      primaryMessage:
          '$prefix${MoneyFormatter.format(amount, account.currency)} (${account.name})',
      autoSaveMessage: autoSaveMsg,
    );
  }

  /// Deletes transaction and rolls back account balance(s) accurately.
  void deleteTransaction(String txId) {
    final idx = state.transactions.indexWhere((t) => t.id == txId);
    if (idx == -1) return;

    final tx = state.transactions[idx];
    final accounts = List<Account>.from(state.accounts);
    final transactions = List<Transaction>.from(state.transactions)
      ..removeAt(idx);

    final accIndex = accounts.indexWhere((a) => a.id == tx.accountId);
    if (accIndex != -1) {
      final acc = accounts[accIndex];
      if (tx.type == TransactionType.expense) {
        accounts[accIndex] = acc.copyWith(balance: acc.balance + tx.amount);
      } else if (tx.type == TransactionType.income) {
        accounts[accIndex] = acc.copyWith(balance: acc.balance - tx.amount);
      } else if (tx.type == TransactionType.transfer) {
        accounts[accIndex] = acc.copyWith(balance: acc.balance + tx.amount);
        if (tx.toAccountId != null) {
          final toIdx = accounts.indexWhere((a) => a.id == tx.toAccountId);
          if (toIdx != -1) {
            final toAcc = accounts[toIdx];
            final rollbackAmount = tx.convertedAmount ?? tx.amount;
            accounts[toIdx] = toAcc.copyWith(
              balance: toAcc.balance - rollbackAmount,
            );
          }
        }
      }
    }

    _commit(state.copyWith(accounts: accounts, transactions: transactions));
  }

  Future<void> resetToDefaults() async {
    await ref.read(storageServiceProvider).clearState();
    _commit(StorageService.createDefaultState());
  }

  String exportBackupJson() {
    return ref.read(storageServiceProvider).exportJson(state);
  }

  void importBackupJson(String rawJson) {
    final imported = ref.read(storageServiceProvider).importJson(rawJson);
    _commit(imported);
  }

  /// Computes a dynamic AI Financial Advisor insight from current portfolio state.
  String buildAiAdvisorInsight() {
    final privat = state.accountById('privat_credit');
    if (privat != null && privat.usedCredit > 0) {
      return 'Кредитный лимит ПриватБанка использован на '
          '${privat.creditUtilizationPercent}% '
          '(${MoneyFormatter.format(privat.usedCredit, ChampCurrency.uah)}). '
          'Рекомендуется погасить задолженность до 25 числа для сохранения льготного периода.';
    }

    final usdtAcc = state.accountById('whitebit_usdt');
    final eurAcc = state.accountById('cash_eur');
    final hardCurrencyUah =
        state.rates.convert(usdtAcc?.balance ?? 0, ChampCurrency.usdt, ChampCurrency.uah) +
            state.rates.convert(eurAcc?.balance ?? 0, ChampCurrency.eur, ChampCurrency.uah);
    if (hardCurrencyUah > 50000) {
      return 'Валютная подушка (USDT + EUR) эквивалентна '
          '${MoneyFormatter.format(hardCurrencyUah, ChampCurrency.uah)}. '
          'Отличная защита капитала от инфляционных колебаний.';
    }

    final envelope = state.accountById('privat_envelope');
    if (envelope != null) {
      final goal = envelope.goal ?? 50000;
      final left = goal - envelope.balance;
      if (left > 0) {
        return 'До цели в «ПриватБанк Конверт» осталось накопить '
            '${MoneyFormatter.format(left, ChampCurrency.uah)}. '
            'Правило округления трат помогает закрыть цель быстрее.';
      }
      return 'Цель в «ПриватБанк Конверт» достигнута на 100%! '
          'Рекомендуем повысить целевой ориентир или перевести часть в USDT.';
    }

    return 'Финансовый баланс стабилен. Используйте умный ввод для быстрого учета ежедневных операций.';
  }
}
