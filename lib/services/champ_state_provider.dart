import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../core/utils/money_formatter.dart';
import '../models/models.dart';
import 'gemini_ai_service.dart';
import 'rates_service.dart';
import 'storage_service.dart';

/// Провайдер локального хранилища; переопределяется в `main.dart` и тестах.
final storageServiceProvider = Provider<StorageService>((ref) {
  throw UnimplementedError(
    'storageServiceProvider должен быть переопределен экземпляром StorageService',
  );
});

/// Провайдер сервиса курсов валют с подключенным офлайн-кэшем StorageService.
final ratesServiceProvider = Provider<RatesService>((ref) {
  final storage = ref.read(storageServiceProvider);
  final service = RatesService(storageService: storage);
  ref.onDispose(service.dispose);
  return service;
});

/// Реактивное состояние пользовательского API-ключа Gemini.
class GeminiApiKeyNotifier extends Notifier<String> {
  @override
  String build() {
    return ref.read(storageServiceProvider).loadGeminiApiKey();
  }

  Future<void> setApiKey(String value) async {
    final trimmed = value.trim();
    await ref.read(storageServiceProvider).saveGeminiApiKey(trimmed);
    state = trimmed;
  }

  Future<void> clearApiKey() async {
    await ref.read(storageServiceProvider).saveGeminiApiKey('');
    state = '';
  }
}

final geminiApiKeyProvider =
    NotifierProvider<GeminiApiKeyNotifier, String>(GeminiApiKeyNotifier.new);

/// Провайдер сервиса Gemini AI (текстовый парсинг + Vision OCR с локальным fallback).
final geminiAiServiceProvider = Provider<GeminiAiService>((ref) {
  final storage = ref.read(storageServiceProvider);
  final service = GeminiAiService(
    storageService: storage,
    apiKeyProvider: () => ref.read(geminiApiKeyProvider),
  );
  ref.onDispose(service.dispose);
  return service;
});

/// Состояние синхронизации курсов для индикатора загрузки и защиты от спама кликами.
class RatesSyncState {
  const RatesSyncState({
    this.isRefreshing = false,
    this.lastManualTriggerAt,
  });

  final bool isRefreshing;
  final DateTime? lastManualTriggerAt;

  /// Минимальный интервал между ручными нажатиями кнопки обновления.
  static const Duration manualCooldown = Duration(seconds: 10);

  Duration remainingCooldown(DateTime now) {
    final last = lastManualTriggerAt;
    if (last == null) return Duration.zero;
    final elapsed = now.difference(last);
    if (elapsed >= manualCooldown) return Duration.zero;
    return manualCooldown - elapsed;
  }

  RatesSyncState copyWith({
    bool? isRefreshing,
    DateTime? lastManualTriggerAt,
  }) {
    return RatesSyncState(
      isRefreshing: isRefreshing ?? this.isRefreshing,
      lastManualTriggerAt: lastManualTriggerAt ?? this.lastManualTriggerAt,
    );
  }
}

class RatesSyncNotifier extends Notifier<RatesSyncState> {
  @override
  RatesSyncState build() => const RatesSyncState();

  void setRefreshing(bool value) {
    state = state.copyWith(isRefreshing: value);
  }

  void markManualTrigger(DateTime timestamp) {
    state = state.copyWith(lastManualTriggerAt: timestamp);
  }
}

final ratesSyncStateProvider =
    NotifierProvider<RatesSyncNotifier, RatesSyncState>(RatesSyncNotifier.new);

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

class RatesRefreshOutcome {
  const RatesRefreshOutcome({
    required this.updated,
    required this.usedOfflineCache,
    required this.blockedByCooldown,
    required this.message,
  });

  final bool updated;
  final bool usedOfflineCache;
  final bool blockedByCooldown;
  final String message;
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
    final normalized = rates.copyWith(isOfflineCache: false);
    ref.read(storageServiceProvider).saveCachedRates(normalized);
    _commit(state.copyWith(rates: normalized));
  }

  void simulateMarketRates() {
    final service = ref.read(ratesServiceProvider);
    final updated = service.simulateMarketJitter(state.rates);
    ref.read(storageServiceProvider).saveCachedRates(updated);
    _commit(state.copyWith(rates: updated));
  }

  /// Выполняет обновление живых курсов (НБУ + Monobank + WhiteBIT) с защитой от спама кликами.
  Future<RatesRefreshOutcome> refreshLiveRates({bool manual = false}) async {
    final syncState = ref.read(ratesSyncStateProvider);
    final syncNotifier = ref.read(ratesSyncStateProvider.notifier);

    if (syncState.isRefreshing) {
      return const RatesRefreshOutcome(
        updated: false,
        usedOfflineCache: false,
        blockedByCooldown: true,
        message: 'Обновление курсов уже выполняется...',
      );
    }

    final now = DateTime.now();
    if (manual) {
      final remaining = syncState.remainingCooldown(now);
      if (remaining > Duration.zero) {
        final sec = remaining.inSeconds.clamp(1, 60);
        return RatesRefreshOutcome(
          updated: false,
          usedOfflineCache: state.rates.isOfflineCache,
          blockedByCooldown: true,
          message: 'Повторите обновление через $sec сек.',
        );
      }
      syncNotifier.markManualTrigger(now);
    }

    syncNotifier.setRefreshing(true);
    try {
      final service = ref.read(ratesServiceProvider);
      final result = await service.fetchLiveRates(fallback: state.rates);
      _commit(state.copyWith(rates: result.snapshot));
      return RatesRefreshOutcome(
        updated: result.didUpdateFromNetwork,
        usedOfflineCache: result.usedOfflineCache,
        blockedByCooldown: false,
        message: result.statusMessage,
      );
    } finally {
      syncNotifier.setRefreshing(false);
    }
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

  /// Добавляет расход, доход или перевод и применяет правила автонакоплений CHAMP.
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

      // Правило автонакопления 1: округление карточных трат в UAH.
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

      // Правило автонакопления 2: отчисление % от доходов в «ПриватБанк Конверт».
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

  /// Удаляет транзакцию и точно откатывает баланс затронутых счетов.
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

  /// Переводит приложение в режим «с чистого листа»: сохраняет структуру всех счетов,
  /// обнуляет их балансы (и кредитный долг), очищает историю транзакций и счётчик автонакоплений,
  /// а затем немедленно сохраняет состояние в StorageService, чтобы демо-данные не возвращались.
  Future<void> resetToCleanSlate() async {
    final zeroAccounts = state.accounts.map((acc) {
      if (acc.type == AccountType.credit) {
        return acc.copyWith(balance: 0.0, creditLimit: 0.0);
      }
      return acc.copyWith(balance: 0.0);
    }).toList();

    final cleanState = state.copyWith(
      accounts: zeroAccounts,
      transactions: const <Transaction>[],
      savingsRule: state.savingsRule.copyWith(totalAutoSavedUah: 0.0),
    );

    state = cleanState;
    await ref.read(storageServiceProvider).saveState(cleanState);
  }

  String exportBackupJson() {
    return ref.read(storageServiceProvider).exportJson(state);
  }

  void importBackupJson(String rawJson) {
    final imported = ref.read(storageServiceProvider).importJson(rawJson);
    _commit(imported);
  }

  /// Формирует динамический инсайт финансового AI-советника по текущему портфелю.
  String buildAiAdvisorInsight() {
    final creditCardsWithDebt = state.accounts
        .where((a) => a.isCredit && a.usedCredit > 0)
        .toList()
      ..sort((a, b) => b.usedCredit.compareTo(a.usedCredit));

    if (creditCardsWithDebt.isNotEmpty) {
      final topCard = creditCardsWithDebt.first;
      final totalUsedUah = creditCardsWithDebt.fold<double>(
        0.0,
        (sum, acc) =>
            sum + state.rates.convert(acc.usedCredit, acc.currency, ChampCurrency.uah),
      );
      if (creditCardsWithDebt.length == 1) {
        return 'Кредитный лимит «${topCard.name}» использован на '
            '${topCard.creditUtilizationPercent}% '
            '(${MoneyFormatter.format(topCard.usedCredit, topCard.currency)}). '
            'Рекомендуется погасить задолженность до 25 числа для сохранения льготного периода.';
      }
      return 'Суммарный кредитный долг по ${creditCardsWithDebt.length} картам составляет '
          '${MoneyFormatter.format(totalUsedUah, ChampCurrency.uah)} '
          '(наибольшая нагрузка — ${topCard.name}: ${topCard.creditUtilizationPercent}%). '
          'Контролируйте льготный период.';
    }

    final usdtAcc = state.accountById('whitebit_usdt');
    final eurAcc = state.accountById('cash_eur');
    final hardCurrencyUah =
        state.rates.convert(
              usdtAcc?.balance ?? 0,
              ChampCurrency.usdt,
              ChampCurrency.uah,
            ) +
            state.rates.convert(
              eurAcc?.balance ?? 0,
              ChampCurrency.eur,
              ChampCurrency.uah,
            );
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
