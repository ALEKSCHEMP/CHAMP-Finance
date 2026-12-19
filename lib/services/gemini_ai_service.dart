import 'dart:convert';
import 'dart:typed_data';

import 'package:http/http.dart' as http;

import '../core/utils/money_formatter.dart';
import '../features/smart_input/smart_input_parser.dart';
import '../models/models.dart';
import 'storage_service.dart';

/// Распознанная ИИ (или локальным парсером) финансовая операция.
class GeminiParsedTransaction {
  const GeminiParsedTransaction({
    required this.type,
    required this.amount,
    required this.currency,
    required this.accountId,
    this.toAccountId,
    required this.category,
    required this.description,
    this.date,
  });

  final TransactionType type;
  final double amount;
  final ChampCurrency currency;
  final String accountId;
  final String? toAccountId;
  final String category;
  final String description;

  /// Дата в формате `YYYY-MM-DD`, если определена из фразы или фискального чека.
  final String? date;
}

/// Результат разбора текста или изображения чека.
class AiParseResult {
  const AiParseResult({
    required this.transactions,
    required this.usedGemini,
    this.fallbackReason,
  });

  final List<GeminiParsedTransaction> transactions;
  final bool usedGemini;
  final String? fallbackReason;

  bool get isEmpty => transactions.isEmpty;
  bool get isNotEmpty => transactions.isNotEmpty;
}

/// Результат проверки подключения к Gemini API.
class AiConnectionCheckResult {
  const AiConnectionCheckResult({
    required this.ok,
    required this.message,
  });

  final bool ok;
  final String message;
}

/// Сервис интеграции с Google Gemini API (`gemini-2.5-flash`) через REST и Structured JSON Output.
///
/// Поддерживает:
/// 1. Разбор одной или нескольких транзакций из естественного языка (`parseNaturalLanguageTransactions`).
/// 2. Распознавание фискальных чеков по изображению (`parseReceiptImage`).
/// 3. Бесшовный автоматический откат на локальный `SmartInputParser` при отсутствии ключа или сети.
class GeminiAiService {
  GeminiAiService({
    http.Client? httpClient,
    StorageService? storageService,
    this.apiKeyProvider,
  })  : _client = httpClient ?? http.Client(),
        _storage = storageService;

  final http.Client _client;
  final StorageService? _storage;
  final String Function()? apiKeyProvider;

  static const String modelName = 'gemini-2.5-flash';

  static final Uri generateContentUri = Uri.parse(
    'https://generativelanguage.googleapis.com/v1beta/models/$modelName:generateContent',
  );

  String _resolveApiKey([String? overrideKey]) {
    if (overrideKey != null) return overrideKey.trim();
    if (apiKeyProvider != null) return apiKeyProvider!().trim();
    return (_storage?.loadGeminiApiKey() ?? '').trim();
  }

  /// Проверяет, задан ли пользовательский API-ключ Gemini.
  bool get hasApiKey => _resolveApiKey().isNotEmpty;

  /// Извлекает одну или несколько транзакций из текстовой фразы пользователя.
  /// При отсутствии API-ключа или сбое сети автоматически откатывается на `SmartInputParser`.
  Future<AiParseResult> parseNaturalLanguageTransactions(
    String text,
    List<Account> accounts, {
    Duration timeout = const Duration(seconds: 15),
  }) async {
    final trimmed = text.trim();
    if (trimmed.isEmpty) {
      return const AiParseResult(transactions: <GeminiParsedTransaction>[], usedGemini: false);
    }

    final apiKey = _resolveApiKey();
    if (apiKey.isEmpty) {
      return _fallbackLocalParse(
        trimmed,
        accounts,
        reason: 'API-ключ Gemini не задан',
      );
    }

    try {
      final body = _buildTextRequestBody(trimmed, accounts);
      final response = await _client
          .post(
            generateContentUri,
            headers: <String, String>{
              'Content-Type': 'application/json',
              'x-goog-api-key': apiKey,
            },
            body: jsonEncode(body),
          )
          .timeout(timeout);

      if (response.statusCode != 200) {
        return _fallbackLocalParse(
          trimmed,
          accounts,
          reason: 'Gemini API вернул код ${response.statusCode}',
        );
      }

      final bodyText = utf8.decode(response.bodyBytes, allowMalformed: true);
      final parsed = parseTransactionsResponseJson(bodyText, accounts);
      if (parsed.isEmpty) {
        return _fallbackLocalParse(
          trimmed,
          accounts,
          reason: 'Gemini не извлек операции из ответа',
        );
      }

      return AiParseResult(transactions: parsed, usedGemini: true);
    } catch (_) {
      return _fallbackLocalParse(
        trimmed,
        accounts,
        reason: 'Нет связи с Gemini API',
      );
    }
  }

  /// Распознает фискальный чек по байтам изображения через Gemini Vision (`gemini-2.5-flash`).
  Future<AiParseResult> parseReceiptImage(
    Uint8List imageBytes,
    String mimeType,
    List<Account> accounts, {
    Duration timeout = const Duration(seconds: 20),
  }) async {
    if (imageBytes.isEmpty) {
      return const AiParseResult(
        transactions: <GeminiParsedTransaction>[],
        usedGemini: false,
        fallbackReason: 'Файл изображения пуст',
      );
    }

    final apiKey = _resolveApiKey();
    if (apiKey.isEmpty) {
      return const AiParseResult(
        transactions: <GeminiParsedTransaction>[],
        usedGemini: false,
        fallbackReason:
            'Для OCR реального фото укажите API-ключ Gemini в настройках AI',
      );
    }

    try {
      final body = _buildReceiptRequestBody(imageBytes, mimeType, accounts);
      final response = await _client
          .post(
            generateContentUri,
            headers: <String, String>{
              'Content-Type': 'application/json',
              'x-goog-api-key': apiKey,
            },
            body: jsonEncode(body),
          )
          .timeout(timeout);

      if (response.statusCode != 200) {
        return AiParseResult(
          transactions: const <GeminiParsedTransaction>[],
          usedGemini: false,
          fallbackReason:
              'Gemini Vision недоступен (HTTP ${response.statusCode})',
        );
      }

      final bodyText = utf8.decode(response.bodyBytes, allowMalformed: true);
      final parsed = parseReceiptResponseJson(bodyText, accounts);
      if (parsed.isEmpty) {
        return const AiParseResult(
          transactions: <GeminiParsedTransaction>[],
          usedGemini: false,
          fallbackReason: 'Не удалось распознать итоговую сумму на чеке',
        );
      }

      return AiParseResult(transactions: parsed, usedGemini: true);
    } catch (_) {
      return const AiParseResult(
        transactions: <GeminiParsedTransaction>[],
        usedGemini: false,
        fallbackReason: 'Ошибка сети при обращении к Gemini Vision',
      );
    }
  }

  /// Проверяет работоспособность указанного API-ключа Gemini.
  Future<AiConnectionCheckResult> testConnection(
    String apiKey, {
    Duration timeout = const Duration(seconds: 10),
  }) async {
    final trimmed = apiKey.trim();
    if (trimmed.isEmpty) {
      return const AiConnectionCheckResult(
        ok: false,
        message: 'Введите API-ключ из Google AI Studio',
      );
    }

    try {
      final response = await _client
          .post(
            generateContentUri,
            headers: <String, String>{
              'Content-Type': 'application/json',
              'x-goog-api-key': trimmed,
            },
            body: jsonEncode(<String, dynamic>{
              'contents': <Map<String, dynamic>>[
                <String, dynamic>{
                  'parts': <Map<String, dynamic>>[
                    <String, dynamic>{'text': 'Ответь одним словом: OK'},
                  ],
                },
              ],
              'generationConfig': <String, dynamic>{
                'maxOutputTokens': 8,
                'temperature': 0.0,
              },
            }),
          )
          .timeout(timeout);

      if (response.statusCode == 200) {
        return const AiConnectionCheckResult(
          ok: true,
          message: 'Подключение к Gemini 2.5 Flash успешно установлено',
        );
      }
      if (response.statusCode == 400 ||
          response.statusCode == 401 ||
          response.statusCode == 403) {
        return AiConnectionCheckResult(
          ok: false,
          message: 'Ключ отклонен API Gemini (HTTP ${response.statusCode})',
        );
      }
      return AiConnectionCheckResult(
        ok: false,
        message: 'Сервер Gemini ответил ошибкой HTTP ${response.statusCode}',
      );
    } catch (_) {
      return const AiConnectionCheckResult(
        ok: false,
        message: 'Не удалось подключиться к Gemini API. Проверьте интернет.',
      );
    }
  }

  /// Разбирает полный JSON-ответ Gemini API с одной или несколькими транзакциями.
  static List<GeminiParsedTransaction> parseTransactionsResponseJson(
    String rawResponseBody,
    List<Account> accounts,
  ) {
    final structuredJson = _extractStructuredJsonText(rawResponseBody);
    if (structuredJson == null) return const <GeminiParsedTransaction>[];

    final decoded = jsonDecode(structuredJson);
    List<dynamic> rawItems;
    if (decoded is Map<String, dynamic> && decoded['transactions'] is List) {
      rawItems = decoded['transactions'] as List<dynamic>;
    } else if (decoded is List<dynamic>) {
      rawItems = decoded;
    } else if (decoded is Map<String, dynamic> && decoded['amount'] != null) {
      rawItems = <dynamic>[decoded];
    } else {
      return const <GeminiParsedTransaction>[];
    }

    final result = <GeminiParsedTransaction>[];
    for (final item in rawItems) {
      if (item is! Map<String, dynamic>) continue;
      final parsed = _mapTransactionObject(item, accounts);
      if (parsed != null) {
        result.add(parsed);
      }
    }
    return result;
  }

  /// Разбирает JSON-ответ Gemini Vision для одного фискального чека.
  static List<GeminiParsedTransaction> parseReceiptResponseJson(
    String rawResponseBody,
    List<Account> accounts,
  ) {
    final structuredJson = _extractStructuredJsonText(rawResponseBody);
    if (structuredJson == null) return const <GeminiParsedTransaction>[];

    final decoded = jsonDecode(structuredJson);
    if (decoded is Map<String, dynamic>) {
      if (decoded['transactions'] is List) {
        return parseTransactionsResponseJson(rawResponseBody, accounts);
      }
      final merchant = (decoded['merchant'] as String?)?.trim();
      final desc = (decoded['description'] as String?)?.trim();
      final combinedDesc = (merchant != null && merchant.isNotEmpty)
          ? (desc != null && desc.isNotEmpty && desc != merchant
              ? 'Чек: $merchant ($desc)'
              : 'Чек: $merchant')
          : (desc != null && desc.isNotEmpty ? 'Чек: $desc' : 'Скан чека');

      final normalized = <String, dynamic>{
        ...decoded,
        'type': 'expense',
        'description': combinedDesc,
      };
      final tx = _mapTransactionObject(normalized, accounts);
      return tx != null
          ? <GeminiParsedTransaction>[tx]
          : const <GeminiParsedTransaction>[];
    }
    return const <GeminiParsedTransaction>[];
  }

  /// Извлекает JSON-строку из `candidates[0].content.parts[*].text` (или возвращает исходный JSON).
  static String? _extractStructuredJsonText(String rawResponseBody) {
    final trimmed = rawResponseBody.trim();
    if (trimmed.isEmpty) return null;

    final top = jsonDecode(trimmed);
    if (top is Map<String, dynamic> && top['candidates'] is List) {
      final candidates = top['candidates'] as List<dynamic>;
      if (candidates.isEmpty) return null;
      final first = candidates.first;
      if (first is! Map<String, dynamic>) return null;
      final content = first['content'];
      if (content is! Map<String, dynamic>) return null;
      final parts = content['parts'];
      if (parts is! List) return null;
      for (final part in parts) {
        if (part is Map<String, dynamic> && part['text'] is String) {
          final text = _stripCodeFence((part['text'] as String).trim());
          if (text.isNotEmpty) return text;
        }
      }
      return null;
    }

    // Если передан уже извлеченный JSON-текст напрямую (удобно для модульных тестов).
    return _stripCodeFence(trimmed);
  }

  static String _stripCodeFence(String text) {
    var cleaned = text.trim();
    if (cleaned.startsWith('```')) {
      final firstNewline = cleaned.indexOf('\n');
      if (firstNewline != -1) {
        cleaned = cleaned.substring(firstNewline + 1);
      }
      if (cleaned.endsWith('```')) {
        cleaned = cleaned.substring(0, cleaned.length - 3);
      }
    }
    return cleaned.trim();
  }

  static GeminiParsedTransaction? _mapTransactionObject(
    Map<String, dynamic> map,
    List<Account> accounts,
  ) {
    final rawAmount = map['amount'];
    final amount = rawAmount is num
        ? rawAmount.toDouble()
        : double.tryParse(rawAmount?.toString().replaceAll(',', '.') ?? '');
    if (amount == null || amount <= 0) return null;

    final type = _parseTransactionType(map['type'] as String?);
    final currency = ChampCurrency.fromCode(map['currency'] as String?);

    final accountHint =
        (map['accountId'] as String?) ?? (map['accountName'] as String?);
    final account = _resolveAccount(
      hint: accountHint,
      currency: currency,
      accounts: accounts,
    );

    String? toAccountId;
    if (type == TransactionType.transfer) {
      final toHint =
          (map['toAccountId'] as String?) ?? (map['toAccountName'] as String?);
      final target = _resolveAccount(
        hint: toHint ?? 'privat_envelope',
        currency: currency,
        accounts: accounts,
      );
      if (target.id != account.id) {
        toAccountId = target.id;
      } else {
        final fallbackTarget = accounts.firstWhere(
          (a) => a.id != account.id,
          orElse: () => account,
        );
        toAccountId = fallbackTarget.id;
      }
    }

    final rawCategory = (map['category'] as String?)?.trim();
    final category = _normalizeCategory(rawCategory, type);

    final rawDescription = (map['description'] as String?)?.trim();
    final description = (rawDescription != null && rawDescription.isNotEmpty)
        ? rawDescription
        : category;

    final rawDate = (map['date'] as String?)?.trim();
    final validDate =
        rawDate != null && RegExp(r'^\d{4}-\d{2}-\d{2}$').hasMatch(rawDate)
            ? rawDate
            : null;

    return GeminiParsedTransaction(
      type: type,
      amount: double.parse(amount.toStringAsFixed(2)),
      currency: currency,
      accountId: account.id,
      toAccountId: toAccountId,
      category: category,
      description: description,
      date: validDate,
    );
  }

  static TransactionType _parseTransactionType(String? raw) {
    final normalized = (raw ?? 'expense').toLowerCase().trim();
    if (normalized == 'income' || normalized.contains('доход')) {
      return TransactionType.income;
    }
    if (normalized == 'transfer' || normalized.contains('перевод')) {
      return TransactionType.transfer;
    }
    return TransactionType.expense;
  }

  static String _normalizeCategory(String? raw, TransactionType type) {
    if (raw != null && raw.isNotEmpty) {
      final all = <String>[
        ...kExpenseCategories,
        ...kIncomeCategories,
        'Накопления',
        'Перевод',
      ];
      for (final candidate in all) {
        if (candidate.toLowerCase() == raw.toLowerCase()) {
          return candidate;
        }
      }
      return raw;
    }
    return switch (type) {
      TransactionType.income => 'Зарплата / Фриланс',
      TransactionType.transfer => 'Перевод',
      TransactionType.expense => 'Другое',
    };
  }

  static Account _resolveAccount({
    required String? hint,
    required ChampCurrency currency,
    required List<Account> accounts,
  }) {
    if (accounts.isEmpty) {
      return const Account(
        id: 'mono_black',
        name: 'Monobank Black',
        bank: 'monobank',
        type: AccountType.card,
        currency: ChampCurrency.uah,
        balance: 0,
      );
    }

    final normalized = (hint ?? '').toLowerCase().trim();
    if (normalized.isNotEmpty) {
      // 1. Точное совпадение по id или имени.
      for (final acc in accounts) {
        if (acc.id.toLowerCase() == normalized ||
            acc.name.toLowerCase() == normalized) {
          return acc;
        }
      }
      // 2. Частичное совпадение по названию счета или банка.
      for (final acc in accounts) {
        final nameLower = acc.name.toLowerCase();
        final bankLower = acc.bank.toLowerCase();
        if (nameLower.contains(normalized) ||
            normalized.contains(nameLower) ||
            (normalized.length >= 4 && bankLower.contains(normalized))) {
          return acc;
        }
      }
    }

    // 3. Подбор по валюте (например EUR -> Наличные EUR, USDT -> WhiteBIT USDT).
    for (final acc in accounts) {
      if (acc.currency == currency) return acc;
    }

    // 4. Счет по умолчанию.
    return accounts.firstWhere(
      (a) => a.id == 'mono_black',
      orElse: () => accounts.first,
    );
  }

  /// Бесшовный локальный fallback на `SmartInputParser` (поддерживает и разделение по `;` / переносу строки).
  AiParseResult _fallbackLocalParse(
    String text,
    List<Account> accounts, {
    required String reason,
  }) {
    final segments = text
        .split(RegExp(r'[;\n]+'))
        .map((s) => s.trim())
        .where((s) => s.isNotEmpty)
        .toList();

    final items = <GeminiParsedTransaction>[];
    for (final segment in segments) {
      final parsed = SmartInputParser.parse(segment);
      if (parsed == null) continue;
      final acc = _resolveAccount(
        hint: parsed.accountId,
        currency: parsed.detectedCurrency ?? ChampCurrency.uah,
        accounts: accounts,
      );
      items.add(
        GeminiParsedTransaction(
          type: parsed.type,
          amount: parsed.amount,
          currency: parsed.detectedCurrency ?? acc.currency,
          accountId: acc.id,
          toAccountId: parsed.toAccountId,
          category: parsed.category,
          description: parsed.description,
        ),
      );
    }

    return AiParseResult(
      transactions: items,
      usedGemini: false,
      fallbackReason: reason,
    );
  }

  Map<String, dynamic> _buildTextRequestBody(
    String text,
    List<Account> accounts,
  ) {
    final today = MoneyFormatter.formatIsoDate(DateTime.now());
    final accountsDesc = accounts
        .map(
          (a) =>
              'id="${a.id}", name="${a.name}", bank="${a.bank}", currency="${a.currency.code}", type="${a.type.name}"',
        )
        .join('\n');

    final prompt = '''
Ты финансовый AI-парсер приложения CHAMP Finance.
Извлеки ВСЕ финансовые операции (одну или несколько) из текста пользователя.
Сегодняшняя дата: $today.

Доступные счета пользователя:
$accountsDesc

Категории расходов: ${kExpenseCategories.join(', ')}.
Категории доходов: ${kIncomeCategories.join(', ')}.

Правила:
- Если во фразе несколько трат/доходов/переводов (например «Кофе 125 грн моно черная и такси 210 грн приват»), верни каждую операцию отдельным элементом массива transactions.
- Выбирай accountId строго из списка доступных счетов. Если счет не указан явно, используй mono_black для UAH, cash_eur для EUR, whitebit_usdt для USDT.
- Описание (description) пиши кратко на русском/украинском языке.
- Валюта строго одна из: UAH, USD, EUR, USDT.
- Тип строго один из: expense, income, transfer.

Текст пользователя:
"$text"
''';

    return <String, dynamic>{
      'contents': <Map<String, dynamic>>[
        <String, dynamic>{
          'parts': <Map<String, dynamic>>[
            <String, dynamic>{'text': prompt},
          ],
        },
      ],
      'generationConfig': <String, dynamic>{
        'temperature': 0.1,
        'responseMimeType': 'application/json',
        'responseSchema': <String, dynamic>{
          'type': 'OBJECT',
          'properties': <String, dynamic>{
            'transactions': <String, dynamic>{
              'type': 'ARRAY',
              'items': <String, dynamic>{
                'type': 'OBJECT',
                'properties': <String, dynamic>{
                  'amount': <String, dynamic>{'type': 'NUMBER'},
                  'currency': <String, dynamic>{
                    'type': 'STRING',
                    'enum': <String>['UAH', 'USD', 'EUR', 'USDT'],
                  },
                  'type': <String, dynamic>{
                    'type': 'STRING',
                    'enum': <String>['expense', 'income', 'transfer'],
                  },
                  'category': <String, dynamic>{'type': 'STRING'},
                  'accountId': <String, dynamic>{'type': 'STRING'},
                  'accountName': <String, dynamic>{'type': 'STRING'},
                  'toAccountId': <String, dynamic>{'type': 'STRING'},
                  'description': <String, dynamic>{'type': 'STRING'},
                  'date': <String, dynamic>{'type': 'STRING'},
                },
                'required': <String>[
                  'amount',
                  'currency',
                  'type',
                  'category',
                  'accountName',
                  'description',
                ],
              },
            },
          },
          'required': <String>['transactions'],
        },
      },
    };
  }

  Map<String, dynamic> _buildReceiptRequestBody(
    Uint8List imageBytes,
    String mimeType,
    List<Account> accounts,
  ) {
    final today = MoneyFormatter.formatIsoDate(DateTime.now());
    final accountsDesc = accounts
        .map((a) => 'id="${a.id}", name="${a.name}", currency="${a.currency.code}"')
        .join('\n');

    final prompt = '''
Распознай фискальный чек на изображении для CHAMP Finance.
Сегодняшняя дата: $today.
Доступные счета:
$accountsDesc
Категории расходов: ${kExpenseCategories.join(', ')}.

Извлеки итоговую сумму к оплате (amount), валюту (UAH/USD/EUR/USDT), название магазина (merchant), краткое описание покупок (description), категорию (category), дату чека YYYY-MM-DD (date) и подходящий счет (accountId, по умолчанию mono_black для UAH).
''';

    return <String, dynamic>{
      'contents': <Map<String, dynamic>>[
        <String, dynamic>{
          'parts': <Map<String, dynamic>>[
            <String, dynamic>{'text': prompt},
            <String, dynamic>{
              'inline_data': <String, dynamic>{
                'mime_type': mimeType,
                'data': base64Encode(imageBytes),
              },
            },
          ],
        },
      ],
      'generationConfig': <String, dynamic>{
        'temperature': 0.1,
        'responseMimeType': 'application/json',
        'responseSchema': <String, dynamic>{
          'type': 'OBJECT',
          'properties': <String, dynamic>{
            'amount': <String, dynamic>{'type': 'NUMBER'},
            'currency': <String, dynamic>{
              'type': 'STRING',
              'enum': <String>['UAH', 'USD', 'EUR', 'USDT'],
            },
            'merchant': <String, dynamic>{'type': 'STRING'},
            'description': <String, dynamic>{'type': 'STRING'},
            'category': <String, dynamic>{'type': 'STRING'},
            'date': <String, dynamic>{'type': 'STRING'},
            'accountId': <String, dynamic>{'type': 'STRING'},
          },
          'required': <String>[
            'amount',
            'currency',
            'merchant',
            'description',
            'category',
          ],
        },
      },
    };
  }

  void dispose() {
    _client.close();
  }
}
