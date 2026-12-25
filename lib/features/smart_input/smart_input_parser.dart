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
/// Примеры фраз:
/// - "Кофе 125 грн с моно черной"
/// - "Продукты Сильпо 845 грн моно белая"
/// - "Зарплата 1200 USDT на WhiteBIT"
/// - "Такси 210 грн приват"
class SmartInputParser {
  const SmartInputParser._();

  static final RegExp _amountRegex = RegExp(r'(\d+(?:[.,]\d+)?)');
  static final RegExp _incomeRegex = RegExp(
    r'(зарплата|аванс|доход|пополнение|пришло|кэшбэк|кешбэк|дивиденды|оплата за|фриланс|прибыль)',
    caseSensitive: false,
  );
  static final RegExp _transferRegex = RegExp(
    r'(перевод|перевел|в конверт|на конверт|обмен)',
    caseSensitive: false,
  );

  /// Проверяет, указал ли пользователь в фразе конкретный счёт/карту/банк/наличные явно.
  static bool hasExplicitAccountMention(String rawText) {
    final lower = rawText.trim().toLowerCase();
    if (lower.isEmpty) return false;
    final hasWhiteBit =
        RegExp(r'(whitebit|вайтбит|бирж)', caseSensitive: false)
            .hasMatch(lower);
    if (hasWhiteBit) return true;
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

  static ParsedSmartInput? parse(String rawText) {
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
    var accountId = 'mono_black';
    var isAccountExplicitlySpecified = false;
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
            RegExp(r'(выплат|виплат)', caseSensitive: false).hasMatch(lower))) {
      // «приват выплат», «карта для выплат», «дебетовая приват», «зарплатная приват»
      accountId = 'privat_payout';
      isAccountExplicitlySpecified = true;
    } else if (hasCreditKeyword) {
      // «приват кредитка», «универсальная», «с кредитной приват»
      accountId = 'privat_credit';
      isAccountExplicitlySpecified = true;
    } else if (hasPrivat) {
      // Просто «приват» без упоминания кредита -> дебетовая «ПриватБанк • Для выплат»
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
      } else if (RegExp(r'(крипт|usdt|трейд)', caseSensitive: false)
          .hasMatch(lower)) {
        category = 'Крипто / Инвестиции';
      }
    }

    final cleanDesc = trimmed[0].toUpperCase() + trimmed.substring(1);

    if (type == TransactionType.transfer) {
      const targetId = 'privat_envelope';
      final sourceId = accountId == targetId ? 'mono_black' : accountId;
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
