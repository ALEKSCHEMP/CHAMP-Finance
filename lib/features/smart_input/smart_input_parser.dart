import '../../models/account.dart';
import '../../models/currency.dart';
import '../../models/transaction.dart';

/// Результат локального парсинга текстового/голосового ввода на русском/украинском языке.
class ParsedSmartInput {
  const ParsedSmartInput({
    required this.type,
    required this.accountId,
    this.toAccountId,
    required this.amount,
    required this.category,
    required this.description,
    this.detectedCurrency,
    this.isAccountExplicitlySpecified = false,
  });

  final TransactionType type;
  final String accountId;
  final String? toAccountId;
  final double amount;
  final String category;
  final String description;
  final ChampCurrency? detectedCurrency;

  /// `true`, если пользователь явно назвал карту/банк/наличные в тексте;
  /// `false`, если кошелёк подставлен по умолчанию.
  final bool isAccountExplicitlySpecified;
}

/// Локальный парсер естественного языка для CHAMP AI Smart Input.
/// Поддерживает как стандартные UA-кошельки, так и любые кастомные счета пользователя
/// (например: Revolut EUR, Wise USD, Binance USDT, наличные и др.).
class SmartInputParser {
  const SmartInputParser._();

  static final RegExp _amountRegex = RegExp(r'(\d+(?:[.,]\d+)?)');
  static final RegExp _incomeRegex = RegExp(
    r'(зарплата|аванс|доход|пополнение|пополнил|пополнила|пришло|кэшбэк|кешбэк|дивиденды|оплата за|фриланс|прибыль)',
    caseSensitive: false,
  );
  static final RegExp _transferRegex = RegExp(
    r'(перевод|перевел|в конверт|на конверт|обмен)',
    caseSensitive: false,
  );

  static const Map<String, List<String>> _brandAliases = <String, List<String>>{
    'revolut': <String>['revolut', 'револют'],
    'wise': <String>['wise', 'вайс', 'вайз'],
    'binance': <String>['binance', 'бинанс', 'бінанс'],
    'bybit': <String>['bybit', 'байбит', 'байбіт'],
    'okx': <String>['okx', 'окекс'],
    'whitebit': <String>['whitebit', 'вайтбит', 'вайтбіт', 'бирж'],
    'monobank': <String>['monobank', 'mono', 'монобанк', 'моно'],
    'приватбанк': <String>['приватбанк', 'приват', 'privat', 'privatbank'],
    'pumb': <String>['пумб', 'pumb'],
    'sense': <String>['сенс', 'sense'],
    'oschad': <String>['ощад', 'oschad'],
    'paypal': <String>['paypal', 'пейпал'],
    'payoneer': <String>['payoneer', 'пионер', 'пайонир'],
    'cash': <String>['налич', 'готівк', 'кэш', 'кеш', 'cash'],
  };

  static const Set<String> _stopWords = <String>{
    'карта',
    'карту',
    'карты',
    'счет',
    'счёт',
    'кошелек',
    'кошелёк',
    'для',
    'банк',
    'uah',
    'usd',
    'eur',
    'usdt',
    'грн',
    'евро',
    'доллар',
  };

  /// Извлекает значимые токены (название, банк, заметка, транслитерации) для кошелька.
  static List<String> _tokensForAccount(Account acc) {
    final raw = '${acc.name} ${acc.bank} ${acc.subtitle ?? ''}'.toLowerCase();
    final parts = raw
        .split(RegExp(r'[^\p{L}\p{N}]+', unicode: true))
        .where((w) => w.length >= 3 && !_stopWords.contains(w))
        .toSet();

    final expanded = <String>{...parts};
    for (final entry in _brandAliases.entries) {
      final hasMatch = entry.value.any((alias) => raw.contains(alias)) ||
          raw.contains(entry.key);
      if (hasMatch) {
        expanded.addAll(entry.value);
      }
    }
    if (acc.type == AccountType.cash) {
      expanded.addAll(_brandAliases['cash']!);
    }
    if (acc.type == AccountType.envelope) {
      expanded.addAll(<String>['конверт', 'копилка', 'накоп']);
    }
    if (acc.isCredit) {
      expanded.addAll(<String>['кредитк', 'кредитн', 'кредит', 'универсальн', 'універсальн']);
    }
    if (raw.contains('выплат') || raw.contains('виплат')) {
      expanded.addAll(<String>['выплат', 'виплат', 'дебетов', 'зарплатн']);
    }
    if (raw.contains('white') && !raw.contains('whitebit')) {
      expanded.addAll(<String>['бел', 'біл', 'white']);
    }
    if (raw.contains('black')) {
      expanded.addAll(<String>['черн', 'чорн', 'black']);
    }
    return expanded.toList();
  }

  /// Подбирает лучший пользовательский кошелёк по явному упоминанию во фразе.
  /// Возвращает `null`, если ни один счёт явно не упомянут.
  static Account? matchExplicitAccount(
    String lowerText,
    List<Account> accounts, {
    ChampCurrency? detectedCurrency,
  }) {
    if (accounts.isEmpty || lowerText.trim().isEmpty) return null;

    Account? bestAccount;
    var bestScore = 0;

    final hasWhiteBit =
        RegExp(r'(whitebit|вайтбит|вайтбіт)', caseSensitive: false)
            .hasMatch(lowerText);
    final hasPrivat =
        RegExp(r'(приват|privat)', caseSensitive: false).hasMatch(lowerText);
    final hasCreditWord = RegExp(
      r'(кредитк|кредитн|кредит|универсальн|універсальн)',
      caseSensitive: false,
    ).hasMatch(lowerText);
    final hasPayoutWord = RegExp(
      r'(выплат|виплат|дебетов|зарплатн)',
      caseSensitive: false,
    ).hasMatch(lowerText);

    for (final acc in accounts) {
      var score = 0;
      final nameLower = acc.name.toLowerCase();
      final bankLower = acc.bank.toLowerCase();

      // Полное совпадение названия кошелька — высший приоритет.
      if (nameLower.length >= 3 && lowerText.contains(nameLower)) {
        score += 20;
      }

      // Совпадение по токенам и брендам.
      final tokens = _tokensForAccount(acc);
      for (final token in tokens) {
        if (token == 'white' && hasWhiteBit && !nameLower.contains('whitebit')) {
          continue;
        }
        if (lowerText.contains(token)) {
          // Чем длиннее совпавший токен, тем выше вес.
          score += token.length >= 5 ? 6 : 4;
        }
      }

      // Уточняющие бонусы для классических пар (Приват Выплат vs Универсальная, Наличные EUR vs UAH).
      final isPrivatAccount = bankLower.contains('приват') ||
          bankLower.contains('privat') ||
          nameLower.contains('приват') ||
          nameLower.contains('privat');
      if (hasPrivat && isPrivatAccount) {
        if (hasCreditWord && acc.isCredit) score += 8;
        if (hasPayoutWord && !acc.isCredit) score += 8;
        if (!hasCreditWord &&
            !hasPayoutWord &&
            !acc.isCredit &&
            acc.type == AccountType.card) {
          score += 5;
        }
      }

      // Если уже есть явное текстовое совпадение, валюта служит тай-брейкером.
      if (score > 0 && detectedCurrency != null && acc.currency == detectedCurrency) {
        score += 3;
      }

      if (score > bestScore) {
        bestScore = score;
        bestAccount = acc;
      }
    }

    return bestScore >= 4 ? bestAccount : null;
  }

  /// Проверяет, указал ли пользователь в фразе конкретный счёт/карту/банк/наличные явно.
  static bool hasExplicitAccountMention(
    String rawText, {
    List<Account> accounts = const <Account>[],
  }) {
    final lower = rawText.trim().toLowerCase();
    if (lower.isEmpty) return false;

    if (accounts.isNotEmpty) {
      if (matchExplicitAccount(lower, accounts) != null) {
        return true;
      }
    }

    final hasWhiteBit =
        RegExp(r'(whitebit|вайтбит|бирж)', caseSensitive: false)
            .hasMatch(lower);
    if (hasWhiteBit) return true;
    if (RegExp(r'(revolut|револют|wise|вайс|вайз|binance|бинанс|bybit|байбит|paypal|payoneer)',
            caseSensitive: false)
        .hasMatch(lower)) {
      return true;
    }
    if (RegExp(r'(бел|біл|white)', caseSensitive: false).hasMatch(lower)) {
      return true;
    }
    if (RegExp(r'(черн|чорн|black|моно)', caseSensitive: false)
        .hasMatch(lower)) {
      return true;
    }
    if (RegExp(r'(конверт|копилка)', caseSensitive: false).hasMatch(lower)) {
      return true;
    }
    if (RegExp(r'(приват|privat)', caseSensitive: false).hasMatch(lower)) {
      return true;
    }
    if (RegExp(r'(кредитк|кредитн|кредит|универсальн|універсальн)',
            caseSensitive: false)
        .hasMatch(lower)) {
      return true;
    }
    if (RegExp(r'(выплат|виплат|дебетов|зарплатн)', caseSensitive: false)
        .hasMatch(lower)) {
      return true;
    }
    if (RegExp(r'(налич|готівк|кэш|кеш)', caseSensitive: false)
        .hasMatch(lower)) {
      return true;
    }
    return false;
  }

  static ParsedSmartInput? parse(
    String rawText, {
    List<Account> accounts = const <Account>[],
  }) {
    final trimmed = rawText.trim();
    if (trimmed.isEmpty) return null;

    final lower = trimmed.toLowerCase();

    // 1. Извлечение суммы
    final amountMatch = _amountRegex.firstMatch(lower);
    if (amountMatch == null) return null;
    final amountStr = amountMatch.group(1)!.replaceAll(',', '.');
    final amount = double.tryParse(amountStr);
    if (amount == null || amount <= 0) return null;

    // 2. Определение типа операции
    var type = TransactionType.expense;
    if (_incomeRegex.hasMatch(lower)) {
      type = TransactionType.income;
    } else if (_transferRegex.hasMatch(lower)) {
      type = TransactionType.transfer;
    }

    // 3. Подсказка валюты
    ChampCurrency? detectedCurrency;
    if (RegExp(r'(usdt|юсдт|тезер|крипт)', caseSensitive: false)
        .hasMatch(lower)) {
      detectedCurrency = ChampCurrency.usdt;
    } else if (RegExp(r'(eur|евро|євро|€)', caseSensitive: false)
        .hasMatch(lower)) {
      detectedCurrency = ChampCurrency.eur;
    } else if (RegExp(r'(usd|доллар|\$)', caseSensitive: false)
        .hasMatch(lower)) {
      detectedCurrency = ChampCurrency.usd;
    } else if (RegExp(r'(uah|грн|гривен|₴)', caseSensitive: false)
        .hasMatch(lower)) {
      detectedCurrency = ChampCurrency.uah;
    }

    // 4. Определение счёта списания / зачисления и факта явного упоминания карты
    var accountId = accounts.isNotEmpty ? accounts.first.id : 'mono_black';
    var isAccountExplicitlySpecified = false;

    if (accounts.isNotEmpty) {
      final matched = matchExplicitAccount(
        lower,
        accounts,
        detectedCurrency: detectedCurrency,
      );
      if (matched != null) {
        accountId = matched.id;
        isAccountExplicitlySpecified = true;
      } else if (detectedCurrency != null) {
        final byCurrency = accounts.where((a) => a.currency == detectedCurrency);
        accountId = byCurrency.isNotEmpty ? byCurrency.first.id : accounts.first.id;
        isAccountExplicitlySpecified = false;
      } else {
        accountId = accounts.first.id;
        isAccountExplicitlySpecified = false;
      }
    } else {
      // Режим обратной совместимости без передачи списка счетов (для старых unit-тестов).
      final hasWhiteBit =
          RegExp(r'(whitebit|вайтбит|бирж)', caseSensitive: false)
              .hasMatch(lower);
      final hasPrivat =
          RegExp(r'(приват|privat)', caseSensitive: false).hasMatch(lower);
      final hasCreditKeyword = RegExp(
        r'(кредитк|кредитн|кредит|универсальн|універсальн)',
        caseSensitive: false,
      ).hasMatch(lower);
      final hasPayoutKeyword = RegExp(
        r'(выплат|виплат|дебетов|зарплатн)',
        caseSensitive: false,
      ).hasMatch(lower);

      if (RegExp(r'(бел|біл|white)', caseSensitive: false).hasMatch(lower) &&
          !hasWhiteBit) {
        accountId = 'mono_white';
        isAccountExplicitlySpecified = true;
      } else if (RegExp(r'(черн|чорн|black|моно)', caseSensitive: false)
          .hasMatch(lower)) {
        accountId = 'mono_black';
        isAccountExplicitlySpecified = true;
      } else if (RegExp(r'(конверт|копилка)', caseSensitive: false)
          .hasMatch(lower)) {
        accountId = 'privat_envelope';
        isAccountExplicitlySpecified = true;
      } else if (hasPayoutKeyword &&
          (hasPrivat ||
              RegExp(r'(выплат|виплат)', caseSensitive: false)
                  .hasMatch(lower))) {
        accountId = 'privat_payout';
        isAccountExplicitlySpecified = true;
      } else if (hasCreditKeyword) {
        accountId = 'privat_credit';
        isAccountExplicitlySpecified = true;
      } else if (hasPrivat) {
        accountId = 'privat_payout';
        isAccountExplicitlySpecified = true;
      } else if (hasWhiteBit ||
          RegExp(r'(крипт|usdt)', caseSensitive: false).hasMatch(lower)) {
        accountId = 'whitebit_usdt';
        isAccountExplicitlySpecified = hasWhiteBit;
      } else if (RegExp(r'(налич|готівк|кэш|кеш)', caseSensitive: false)
          .hasMatch(lower)) {
        accountId =
            detectedCurrency == ChampCurrency.eur ? 'cash_eur' : 'cash_uah';
        isAccountExplicitlySpecified = true;
      } else if (detectedCurrency == ChampCurrency.eur) {
        accountId = 'cash_eur';
        isAccountExplicitlySpecified = false;
      } else if (detectedCurrency == ChampCurrency.usdt) {
        accountId = 'whitebit_usdt';
        isAccountExplicitlySpecified = false;
      }
    }

    // 5. Определение категории
    var category =
        type == TransactionType.income ? 'Зарплата / Фриланс' : 'Другое';
    if (type == TransactionType.expense) {
      if (RegExp(
        r'(кофе|кава|кафе|ресторан|обед|ужин|пицца|суши|мак|kfc|латте|флэт)',
        caseSensitive: false,
      ).hasMatch(lower)) {
        category = 'Кафе и рестораны';
      } else if (RegExp(
        r'(сильпо|сільпо|атб|фора|novus|новес|продукт|еда|магазин|хлеб|молоко)',
        caseSensitive: false,
      ).hasMatch(lower)) {
        category = 'Продукты';
      } else if (RegExp(
        r'(такси|uklon|bolt|uber|метро|бензин|азс|окко|wog|парковк)',
        caseSensitive: false,
      ).hasMatch(lower)) {
        category = 'Транспорт и такси';
      } else if (RegExp(
        r'(свет|газ|вода|интернет|киевстар|водафон|лайф|связь|коммунал)',
        caseSensitive: false,
      ).hasMatch(lower)) {
        category = 'Коммуналка и связь';
      } else if (RegExp(
        r'(аптека|врач|зал|спорт|фитнес|стоматолог)',
        caseSensitive: false,
      ).hasMatch(lower)) {
        category = 'Здоровье и спорт';
      } else if (RegExp(
        r'(одежда|обувь|розетка|rozetka|техника|телефон|ноутбук)',
        caseSensitive: false,
      ).hasMatch(lower)) {
        category = 'Шопинг и техника';
      } else if (RegExp(
        r'(netflix|spotify|youtube|подписка|chatgpt|apple)',
        caseSensitive: false,
      ).hasMatch(lower)) {
        category = 'Подписки и сервисы';
      }
    } else if (type == TransactionType.income) {
      if (RegExp(r'(кэшбэк|кешбэк|процент)', caseSensitive: false)
          .hasMatch(lower)) {
        category = 'Кэшбэк и проценты';
      } else if (RegExp(r'(крипт|usdt|трейд|binance|whitebit)', caseSensitive: false)
          .hasMatch(lower)) {
        category = 'Крипто / Инвестиции';
      }
    }

    final cleanDesc = trimmed[0].toUpperCase() + trimmed.substring(1);

    if (type == TransactionType.transfer) {
      String targetId = 'privat_envelope';
      String sourceId = accountId;
      if (accounts.isNotEmpty) {
        final envelopeAcc = accounts.where((a) => a.type == AccountType.envelope);
        if (envelopeAcc.isNotEmpty) {
          targetId = envelopeAcc.first.id;
        } else {
          final others = accounts.where((a) => a.id != accountId);
          targetId = others.isNotEmpty ? others.first.id : accountId;
        }
        if (sourceId == targetId) {
          final others = accounts.where((a) => a.id != targetId);
          sourceId = others.isNotEmpty ? others.first.id : targetId;
        }
      } else {
        sourceId = accountId == targetId ? 'mono_black' : accountId;
      }
      return ParsedSmartInput(
        type: TransactionType.transfer,
        accountId: sourceId,
        toAccountId: targetId,
        amount: amount,
        category: 'Накопления',
        description: cleanDesc,
        detectedCurrency: detectedCurrency,
        isAccountExplicitlySpecified:
            accountId != targetId && isAccountExplicitlySpecified,
      );
    }

    return ParsedSmartInput(
      type: type,
      accountId: accountId,
      amount: amount,
      category: category,
      description: cleanDesc,
      detectedCurrency: detectedCurrency,
      isAccountExplicitlySpecified: isAccountExplicitlySpecified,
    );
  }
}
