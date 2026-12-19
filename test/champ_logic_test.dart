import 'package:champ_finance/features/smart_input/smart_input_parser.dart';
import 'package:champ_finance/models/models.dart';
import 'package:champ_finance/services/champ_state_provider.dart';
import 'package:champ_finance/services/rates_service.dart';
import 'package:champ_finance/services/storage_service.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues(<String, Object>{});
  });

  group('StorageService & Default 7 UA Accounts', () {
    test('loads 7 pre-populated accounts and computes Net Worth accurately',
        () async {
      final prefs = await SharedPreferences.getInstance();
      final storage = StorageService(prefs);
      final state = storage.loadState();

      expect(state.accounts.length, 7);
      expect(
        state.accounts.map((a) => a.id).toList(),
        <String>[
          'mono_black',
          'mono_white',
          'privat_credit',
          'privat_envelope',
          'cash_uah',
          'cash_eur',
          'whitebit_usdt',
        ],
      );

      final privat = state.accountById('privat_credit')!;
      expect(privat.usedCredit, 8500.0);
      expect(privat.ownFunds, 0.0);
      expect(privat.creditUtilizationPercent, 17);

      final envelope = state.accountById('privat_envelope')!;
      expect(envelope.goalProgressPercent, 53);

      // Total debt in UAH is 8500 UAH from PrivatBank Universal.
      expect(state.totalDebtInBase, closeTo(8500.0, 0.01));
      expect(state.netWorthInBase, closeTo(state.totalAssetsInBase - 8500.0, 0.01));
    });

    test('exports and imports JSON state without losing accounts or rules',
        () async {
      final prefs = await SharedPreferences.getInstance();
      final storage = StorageService(prefs);
      final original = StorageService.createDefaultState();

      final jsonStr = storage.exportJson(original);
      final restored = storage.importJson(jsonStr);

      expect(restored.accounts.length, original.accounts.length);
      expect(restored.transactions.length, original.transactions.length);
      expect(restored.rates.usd, original.rates.usd);
      expect(restored.savingsRule.roundUpStep, original.savingsRule.roundUpStep);
    });
  });

  group('CHAMP AI SmartInputParser', () {
    test('parses expense with Monobank Black card', () {
      final parsed = SmartInputParser.parse('Кофе 125 грн с моно черной');
      expect(parsed, isNotNull);
      expect(parsed!.type, TransactionType.expense);
      expect(parsed.amount, 125.0);
      expect(parsed.accountId, 'mono_black');
      expect(parsed.category, 'Кафе и рестораны');
    });

    test('parses grocery expense with Monobank White card', () {
      final parsed = SmartInputParser.parse('Продукты Сильпо 845 грн моно белая');
      expect(parsed, isNotNull);
      expect(parsed!.type, TransactionType.expense);
      expect(parsed.amount, 845.0);
      expect(parsed.accountId, 'mono_white');
      expect(parsed.category, 'Продукты');
    });

    test('parses crypto income to WhiteBIT USDT', () {
      final parsed = SmartInputParser.parse('Зарплата 1200 USDT на WhiteBIT');
      expect(parsed, isNotNull);
      expect(parsed!.type, TransactionType.income);
      expect(parsed.amount, 1200.0);
      expect(parsed.accountId, 'whitebit_usdt');
      expect(parsed.detectedCurrency, ChampCurrency.usdt);
    });

    test('parses taxi expense on PrivatBank', () {
      final parsed = SmartInputParser.parse('Такси 210 грн приват');
      expect(parsed, isNotNull);
      expect(parsed!.type, TransactionType.expense);
      expect(parsed.amount, 210.0);
      expect(parsed.accountId, 'privat_credit');
      expect(parsed.category, 'Транспорт и такси');
    });

    test('parses transfer into PrivatBank Envelope', () {
      final parsed = SmartInputParser.parse('Перевод 1000 грн в конверт');
      expect(parsed, isNotNull);
      expect(parsed!.type, TransactionType.transfer);
      expect(parsed.accountId, 'mono_black');
      expect(parsed.toAccountId, 'privat_envelope');
      expect(parsed.amount, 1000.0);
    });

    test('returns null when no numeric amount is found', () {
      expect(SmartInputParser.parse('Кофе с моно черной'), isNull);
    });
  });

  group('ChampStateNotifier auto-savings & rollback', () {
    test('applies round-up to PrivatBank Envelope on UAH card expense',
        () async {
      final prefs = await SharedPreferences.getInstance();
      final container = ProviderContainer(
        overrides: [
          storageServiceProvider.overrideWithValue(StorageService(prefs)),
        ],
      );
      addTearDown(container.dispose);

      final beforeMono =
          container.read(champStateProvider).accountById('mono_black')!.balance;
      final beforeEnv = container
          .read(champStateProvider)
          .accountById('privat_envelope')!
          .balance;

      // Default round-up step is 50 UAH: 125 -> remainder 25 -> +25 UAH to Envelope
      final feedback = container.read(champStateProvider.notifier).addTransaction(
            type: TransactionType.expense,
            accountId: 'mono_black',
            amount: 125.0,
            category: 'Кафе и рестораны',
            description: 'Кофе',
          );

      expect(feedback?.autoSaveMessage, isNotNull);
      final afterMono =
          container.read(champStateProvider).accountById('mono_black')!.balance;
      final afterEnv = container
          .read(champStateProvider)
          .accountById('privat_envelope')!
          .balance;

      expect(afterMono, closeTo(beforeMono - 150.0, 0.01));
      expect(afterEnv, closeTo(beforeEnv + 25.0, 0.01));
    });

    test('applies income % savings and supports transaction delete rollback',
        () async {
      final prefs = await SharedPreferences.getInstance();
      final container = ProviderContainer(
        overrides: [
          storageServiceProvider.overrideWithValue(StorageService(prefs)),
        ],
      );
      addTearDown(container.dispose);

      final beforeWhite =
          container.read(champStateProvider).accountById('mono_white')!.balance;
      final beforeEnv = container
          .read(champStateProvider)
          .accountById('privat_envelope')!
          .balance;

      // Default income save is 10%: 1000 UAH income -> +900 net on White, +100 on Envelope
      container.read(champStateProvider.notifier).addTransaction(
            type: TransactionType.income,
            accountId: 'mono_white',
            amount: 1000.0,
            category: 'Зарплата / Фриланс',
            description: 'Фриланс',
          );

      final midWhite =
          container.read(champStateProvider).accountById('mono_white')!.balance;
      final midEnv = container
          .read(champStateProvider)
          .accountById('privat_envelope')!
          .balance;
      expect(midWhite, closeTo(beforeWhite + 900.0, 0.01));
      expect(midEnv, closeTo(beforeEnv + 100.0, 0.01));

      // Roll back the top two transactions (auto-save transfer + income)
      final txList = container.read(champStateProvider).transactions;
      container.read(champStateProvider.notifier).deleteTransaction(txList[0].id);
      container.read(champStateProvider.notifier).deleteTransaction(txList[1].id);

      final endWhite =
          container.read(champStateProvider).accountById('mono_white')!.balance;
      final endEnv = container
          .read(champStateProvider)
          .accountById('privat_envelope')!
          .balance;
      expect(endWhite, closeTo(beforeWhite, 0.01));
      expect(endEnv, closeTo(beforeEnv, 0.01));
    });

    test('converts currency accurately using RatesService', () {
      final service = RatesService();
      addTearDown(service.dispose);

      final usdToUah = service.convert(
        amount: 100,
        from: ChampCurrency.usd,
        to: ChampCurrency.uah,
      );
      expect(usdToUah, closeTo(4150.0, 0.01));
    });
  });
}
