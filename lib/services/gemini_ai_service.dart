import 'dart:convert';
import 'dart:typed_data';

import 'package:http/http.dart' as http;

import '../core/utils/money_formatter.dart';
import '../features/smart_input/smart_input_parser.dart';
import '../models/models.dart';
import 'storage_service.dart';

/// Тип документа, распознанного через Gemini Vision.
enum ReceiptDocumentKind {
  receipt('Товарный чек'),
  bankStatement('Банковская выписка'),
  unknown('Изображение');

  const ReceiptDocumentKind(this.label);

  final String label;

  static ReceiptDocumentKind fromRaw(String? value) {
    final normalized = (value ?? '').toLowerCase().trim();
    if (normalized == 'bank_statement' ||
        normalized == 'statement' ||
        normalized.contains('выписк')) {
      return ReceiptDocumentKind.bankStatement;
    }
    if (normalized == 'receipt' || normalized.contains('чек')) {
      return ReceiptDocumentKind.receipt;
    }
    return ReceiptDocumentKind.unknown;
  }
}

/// Распознанная ИИ (или локальным парсером) финансовая операция.
class GeminiParsedTransaction {
  const GeminiParsedTransaction({
    required this.type,
    required this.amount,
    required this.currency,
    required this.accountId,
    this.toAccountId,
    required this.category,
    this.subCategory,
    required this.description,
    this.date,
  });

  final TransactionType type;
  final double amount;
  final ChampCurrency currency;
  final String accountId;
  final String? toAccountId;
  final String category;

  /// Опциональный подраздел внутри категории (например: «Мясо и птица»).
  final String? subCategory;
  final String description;

  /// Дата в формате `YYYY-MM-DD`, если определена из фразы, чека или выписки.
  final String? date;

  GeminiParsedTransaction copyWith({
    TransactionType? type,
    double? amount,
    ChampCurrency? currency,
    String? accountId,
    String? toAccountId,
    String? category,
    String? subCategory,
    bool clearSubCategory = false,
    String? description,
    String? date,
  }) {
    return GeminiParsedTransaction(
      type: type ?? this.type,
      amount: amount ?? this.amount,
      currency: currency ?? this.currency,
      accountId: accountId ?? this.accountId,
      toAccountId: toAccountId ?? this.toAccountId,
      category: category ?? this.category,
      subCategory: clearSubCategory ? null : (subCategory ?? this.subCategory),
      description: description ?? this.description,
      date: date ?? this.date,
    );
  }
}

/// Результат разбора текста, аудиозаписи или изображения (чека / банковской выписки).
class AiParseResult {
  const AiParseResult({
    required this.transactions,
    required this.usedGemini,
    this.fallbackReason,
    this.documentKind = ReceiptDocumentKind.unknown,
    this.transcript,
    this.usedModel,
  });

  final List<GeminiParsedTransaction> transactions;
  final bool usedGemini;
  final String? fallbackReason;
  final ReceiptDocumentKind documentKind;

  /// Расшифровка голосовой команды (заполняется при анализе аудио через Gemini).
  final String? transcript;

  /// Фактически использованная модель Gemini (например `gemini-2.5-flash`).
  final String? usedModel;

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
/// 2. Мультимодальный анализ фото чеков и скриншотов мобильного банкинга (`parseReceiptImage`)
///    с автоматическим фолбэком модели через `GET /v1beta/models` при HTTP 404/400.
/// 3. Прямой AI-разбор голосовых записей (`parseVoiceAudio`) с возвратом расшифровки и транзакций.
/// 4. Бесшовный автоматический откат на локальный `SmartInputParser` при отсутствии ключа или сети.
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

  /// Приоритетный список моделей для авто-фолбэка при получении HTTP 404/400.
  static const List<String> fallbackModelPriority = <String>[
    'gemini-2.5-flash',
    'gemini-2.5-pro',
    'gemini-2.0-flash',
    'gemini-2.0-flash-lite',
    'gemini-1.5-flash',
  ];

  static final Uri generateContentUri = buildGenerateContentUri(modelName);

  /// Кэшированная подтверждённая рабочая модель в рамках сессии.
  String _activeModel = modelName;

  /// Текущая активная модель Gemini (может автоматически обновиться при фолбэке).
  String get activeModel => _activeModel;

  /// Формирует эндпоинт `generateContent` для заданной модели (с `?key=` при передаче ключа).
  static Uri buildGenerateContentUri(String model, {String? apiKey}) {
    final cleanModel = model.replaceFirst(RegExp(r'^models/'), '').trim();
    final base =
        'https://generativelanguage.googleapis.com/v1beta/models/$cleanModel:generateContent';
    final trimmedKey = (apiKey ?? '').trim();
    if (trimmedKey.isEmpty) {
      return Uri.parse(base);
    }
    return Uri.parse('$base?key=${Uri.encodeQueryComponent(trimmedKey)}');
  }

  /// Формирует эндпоинт списка доступных моделей `GET /v1beta/models?key=...`.
  static Uri buildListModelsUri(String apiKey) {
    return Uri.parse(
      'https://generativelanguage.googleapis.com/v1beta/models?key=${Uri.encodeQueryComponent(apiKey.trim())}',
    );
  }

  String _resolveApiKey([String? overrideKey]) {
    if (overrideKey != null) return overrideKey.trim();
    if (apiKeyProvider != null) return apiKeyProvider!().trim();
    return (_storage?.loadGeminiApiKey() ?? '').trim();
  }

  /// Проверяет, задан ли пользовательский API-ключ Gemini.
  bool get hasApiKey => _resolveApiKey().isNotEmpty;

  /// Выполняет POST к `generateContent` для активной модели; если сервер вернул
  /// HTTP 404 или 400 (устаревшее/недоступное имя модели), автоматически запрашивает
  /// `GET /v1beta/models`, выбирает первую доступную модель по приоритету
  /// (`gemini-2.5-flash` -> `gemini-2.5-pro` -> `gemini-2.0-flash`) и повторяет запрос.
  Future<({http.Response response, String model})> _postWithModelFallback({
    required Map<String, dynamic> body,
    required String apiKey,
    required Duration timeout,
  }) async {
    final encodedBody = jsonEncode(body);
    const headers = <String, String>{
      'Content-Type': 'application/json',
    };

    var currentModel = _activeModel;
    var response = await _client
        .post(
          buildGenerateContentUri(currentModel, apiKey: apiKey),
          headers: headers,
          body: encodedBody,
        )
        .timeout(timeout);

    if (response.statusCode == 200) {
      return (response: response, model: currentModel);
    }

    if (response.statusCode == 404 || response.statusCode == 400) {
      final discovered = await _discoverFallbackModel(
        apiKey: apiKey,
        failedModel: currentModel,
        timeout: timeout,
      );
      if (discovered != null && discovered.isNotEmpty) {
        currentModel = discovered;
        _activeModel = discovered;
        response = await _client
            .post(
              buildGenerateContentUri(currentModel, apiKey: apiKey),
              headers: headers,
              body: encodedBody,
            )
            .timeout(timeout);
        if (response.statusCode == 200) {
          return (response: response, model: currentModel);
        }
      }

      // Если API отклонил строгий responseSchema (HTTP 400), повторяем с responseMimeType JSON без схемы.
      if (response.statusCode == 400 && body['generationConfig'] is Map) {
        final relaxedGenConfig = Map<String, dynamic>.from(
          body['generationConfig'] as Map<String, dynamic>,
        )..remove('responseSchema');
        final relaxedBody = <String, dynamic>{
          ...body,
          'generationConfig': relaxedGenConfig,
        };
        final retryResponse = await _client
            .post(
              buildGenerateContentUri(currentModel, apiKey: apiKey),
              headers: headers,
              body: jsonEncode(relaxedBody),
            )
            .timeout(timeout);
        return (response: retryResponse, model: currentModel);
      }
    }

    return (response: response, model: currentModel);
  }

  /// Запрашивает `GET /v1beta/models?key=...` и выбирает лучшую доступную модель
  /// с поддержкой `generateContent` по приоритету (`gemini-2.5-flash` -> `gemini-2.5-pro` -> `gemini-2.0-flash`).
  Future<String?> _discoverFallbackModel({
    required String apiKey,
    required String failedModel,
    required Duration timeout,
  }) async {
    try {
      final res = await _client
          .get(buildListModelsUri(apiKey))
          .timeout(timeout);
      if (res.statusCode != 200) return null;
      final bodyText = utf8.decode(res.bodyBytes, allowMalformed: true);
      return selectBestAvailableModel(
        bodyText,
        excludeModel: failedModel,
      );
    } catch (_) {
      return null;
    }
  }

  /// Выбирает оптимальную модель из ответа `GET /v1beta/models` по приоритету.
  static String? selectBestAvailableModel(
    String rawModelsJson, {
    String? excludeModel,
  }) {
    try {
      final decoded = jsonDecode(rawModelsJson);
      if (decoded is! Map<String, dynamic>) return null;
      final rawModels = decoded['models'];
      if (rawModels is! List<dynamic>) return null;

      final normalizedExclude =
          (excludeModel ?? '').replaceFirst(RegExp(r'^models/'), '').trim();
      final available = <String>[];

      for (final item in rawModels) {
        if (item is! Map<String, dynamic>) continue;
        final rawName = (item['name'] as String? ?? '').trim();
        if (rawName.isEmpty) continue;
        final methods = item['supportedGenerationMethods'];
        final supportsGenerate = methods is List<dynamic> &&
            methods.any((m) => m.toString() == 'generateContent');
        if (!supportsGenerate) continue;
        final shortName = rawName.replaceFirst(RegExp(r'^models/'), '').trim();
        if (shortName.isNotEmpty) {
          available.add(shortName);
        }
      }

      if (available.isEmpty) return null;

      // 1. Сначала ищем точное или префиксное совпадение по приоритетному списку (исключая упавшую).
      for (final preferred in fallbackModelPriority) {
        for (final candidate in available) {
          if (candidate == normalizedExclude) continue;
          if (candidate == preferred || candidate.startsWith('$preferred-')) {
            return candidate;
          }
        }
      }

      // 2. Любая доступная модель Gemini с generateContent, отличная от упавшей.
      for (final candidate in available) {
        if (candidate == normalizedExclude) continue;
        if (candidate.startsWith('gemini-')) {
          return candidate;
        }
      }

      // 3. Если других нет, возвращаем первую из приоритетных (даже если совпадала).
      for (final preferred in fallbackModelPriority) {
        if (available.contains(preferred)) return preferred;
      }

      return available.first;
    } catch (_) {
      return null;
    }
  }

  /// Извлекает одну или несколько транзакций из текстовой фразы пользователя.
  /// При отсутствии API-ключа или сбое сети автоматически откатывается на `SmartInputParser`.
  Future<AiParseResult> parseNaturalLanguageTransactions(
    String text,
    List<Account> accounts, {
    Map<String, List<String>>? categoryTree,
    Duration timeout = const Duration(seconds: 15),
  }) async {
    final trimmed = text.trim();
    if (trimmed.isEmpty) {
      return const AiParseResult(
        transactions: <GeminiParsedTransaction>[],
        usedGemini: false,
      );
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
      final body = _buildTextRequestBody(
        trimmed,
        accounts,
        categoryTree: categoryTree,
      );
      final call = await _postWithModelFallback(
        body: body,
        apiKey: apiKey,
        timeout: timeout,
      );

      if (call.response.statusCode != 200) {
        return _fallbackLocalParse(
          trimmed,
          accounts,
          reason: 'Gemini API вернул код ${call.response.statusCode}',
        );
      }

      final bodyText =
          utf8.decode(call.response.bodyBytes, allowMalformed: true);
      final parsed = parseTransactionsResponseJson(
        bodyText,
        accounts,
        categoryTree: categoryTree,
      );
      if (parsed.isEmpty) {
        return _fallbackLocalParse(
          trimmed,
          accounts,
          reason: 'Gemini не извлек операции из ответа',
        );
      }

      return AiParseResult(
        transactions: parsed,
        usedGemini: true,
        usedModel: call.model,
      );
    } catch (_) {
      return _fallbackLocalParse(
        trimmed,
        accounts,
        reason: 'Нет связи с Gemini API',
      );
    }
  }

  /// Прямой AI-разбор голосовой записи (аудио base64) через `gemini-2.5-flash`:
  /// распознаёт русскую/украинскую речь, возвращает расшифровку (`transcript`)
  /// и структурированный массив транзакций с маппингом на счета пользователя.
  Future<AiParseResult> parseVoiceAudio(
    Uint8List audioBytes,
    String mimeType,
    List<Account> accounts, {
    Map<String, List<String>>? categoryTree,
    Duration timeout = const Duration(seconds: 25),
  }) async {
    if (audioBytes.isEmpty) {
      return const AiParseResult(
        transactions: <GeminiParsedTransaction>[],
        usedGemini: false,
        fallbackReason: 'Аудиозапись пуста. Попробуйте сказать фразу ещё раз.',
      );
    }

    final apiKey = _resolveApiKey();
    if (apiKey.isEmpty) {
      return const AiParseResult(
        transactions: <GeminiParsedTransaction>[],
        usedGemini: false,
        fallbackReason:
            'Для прямого AI-разбора голоса укажите API-ключ Gemini в настройках AI',
      );
    }

    try {
      final body = buildVoiceRequestBody(
        audioBytes,
        mimeType,
        accounts,
        categoryTree: categoryTree,
      );
      final call = await _postWithModelFallback(
        body: body,
        apiKey: apiKey,
        timeout: timeout,
      );

      if (call.response.statusCode != 200) {
        return AiParseResult(
          transactions: const <GeminiParsedTransaction>[],
          usedGemini: false,
          fallbackReason:
              'Gemini Audio недоступен (HTTP ${call.response.statusCode})',
        );
      }

      final bodyText =
          utf8.decode(call.response.bodyBytes, allowMalformed: true);
      final parsedVoice = parseVoiceResponseJson(
        bodyText,
        accounts,
        categoryTree: categoryTree,
      );

      if (parsedVoice.transactions.isEmpty &&
          (parsedVoice.transcript != null &&
              parsedVoice.transcript!.trim().isNotEmpty)) {
        // Если модель вернула расшифровку, но не собрала массив — пробуем локальный парсер.
        final localFallback = _fallbackLocalParse(
          parsedVoice.transcript!,
          accounts,
          reason: 'Операции извлечены локально из расшифровки речи',
        );
        return AiParseResult(
          transactions: localFallback.transactions,
          usedGemini: false,
          transcript: parsedVoice.transcript,
          usedModel: call.model,
          fallbackReason: localFallback.isEmpty
              ? 'Не удалось распознать сумму в фразе: «${parsedVoice.transcript}»'
              : null,
        );
      }

      if (parsedVoice.transactions.isEmpty) {
        return AiParseResult(
          transactions: const <GeminiParsedTransaction>[],
          usedGemini: false,
          transcript: parsedVoice.transcript,
          fallbackReason:
              'Не удалось распознать транзакцию в голосовой записи. Назовите сумму и покупку.',
        );
      }

      return AiParseResult(
        transactions: parsedVoice.transactions,
        usedGemini: true,
        transcript: parsedVoice.transcript,
        usedModel: call.model,
      );
    } catch (_) {
      return const AiParseResult(
        transactions: <GeminiParsedTransaction>[],
        usedGemini: false,
        fallbackReason: 'Ошибка сети при отправке голоса в Gemini AI',
      );
    }
  }

  /// Мультимодально анализирует фото товарного чека или скриншот мобильного банкинга
  /// (Monobank, Приват24, WhiteBIT) через `gemini-2.5-flash` с авто-фолбэком модели при HTTP 404/400.
  Future<AiParseResult> parseReceiptImage(
    Uint8List imageBytes,
    String mimeType,
    List<Account> accounts, {
    Map<String, List<String>>? categoryTree,
    Duration timeout = const Duration(seconds: 25),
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
            'Для анализа реальных чеков и выписок укажите API-ключ Gemini в настройках AI',
      );
    }

    try {
      final body = buildReceiptRequestBody(
        imageBytes,
        mimeType,
        accounts,
        categoryTree: categoryTree,
      );
      final call = await _postWithModelFallback(
        body: body,
        apiKey: apiKey,
        timeout: timeout,
      );

      if (call.response.statusCode != 200) {
        return AiParseResult(
          transactions: const <GeminiParsedTransaction>[],
          usedGemini: false,
          fallbackReason:
              'Gemini Vision недоступен (HTTP ${call.response.statusCode})',
        );
      }

      final bodyText =
          utf8.decode(call.response.bodyBytes, allowMalformed: true);
      final parsedDoc = parseReceiptDocumentResponseJson(
        bodyText,
        accounts,
        categoryTree: categoryTree,
      );
      if (parsedDoc.transactions.isEmpty) {
        return const AiParseResult(
          transactions: <GeminiParsedTransaction>[],
          usedGemini: false,
          fallbackReason:
              'Не удалось извлечь расходы с изображения. Попробуйте более четкое фото или скриншот.',
        );
      }

      return AiParseResult(
        transactions: parsedDoc.transactions,
        usedGemini: true,
        documentKind: parsedDoc.documentKind,
        usedModel: call.model,
      );
    } catch (_) {
      return const AiParseResult(
        transactions: <GeminiParsedTransaction>[],
        usedGemini: false,
        fallbackReason: 'Ошибка сети при обращении к Gemini Vision',
      );
    }
  }

  /// Проверяет работоспособность указанного API-ключа Gemini (с поддержкой авто-фолбэка модели).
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
      final call = await _postWithModelFallback(
        body: <String, dynamic>{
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
        },
        apiKey: trimmed,
        timeout: timeout,
      );

      if (call.response.statusCode == 200) {
        return AiConnectionCheckResult(
          ok: true,
          message: 'Подключение к ${call.model} успешно установлено',
        );
      }
      if (call.response.statusCode == 400 ||
          call.response.statusCode == 401 ||
          call.response.statusCode == 403) {
        return AiConnectionCheckResult(
          ok: false,
          message:
              'Ключ отклонен API Gemini (HTTP ${call.response.statusCode})',
        );
      }
      return AiConnectionCheckResult(
        ok: false,
        message:
            'Сервер Gemini ответил ошибкой HTTP ${call.response.statusCode}',
      );
    } catch (_) {
      return const AiConnectionCheckResult(
        ok: false,
        message: 'Не удалось подключиться к Gemini API. Проверьте интернет.',
      );
    }
  }

  /// Разбирает JSON-ответ Gemini Audio: извлекает расшифровку (`transcript`) и транзакции.
  static ({
    String? transcript,
    List<GeminiParsedTransaction> transactions,
  }) parseVoiceResponseJson(
    String rawResponseBody,
    List<Account> accounts, {
    Map<String, List<String>>? categoryTree,
  }) {
    final structuredJson = _extractStructuredJsonText(rawResponseBody);
    if (structuredJson == null) {
      return (
        transcript: null,
        transactions: const <GeminiParsedTransaction>[],
      );
    }

    final decoded = jsonDecode(structuredJson);
    String? transcript;
    if (decoded is Map<String, dynamic>) {
      final rawText = (decoded['transcript'] as String?) ??
          (decoded['text'] as String?) ??
          (decoded['speech'] as String?);
      if (rawText != null && rawText.trim().isNotEmpty) {
        transcript = rawText.trim();
      }
    }

    final txs = parseTransactionsResponseJson(
      rawResponseBody,
      accounts,
      categoryTree: categoryTree,
    );
    return (transcript: transcript, transactions: txs);
  }

  /// Разбирает полный JSON-ответ Gemini API с одной или несколькими транзакциями.
  static List<GeminiParsedTransaction> parseTransactionsResponseJson(
    String rawResponseBody,
    List<Account> accounts, {
    Map<String, List<String>>? categoryTree,
  }) {
    final structuredJson = _extractStructuredJsonText(rawResponseBody);
    if (structuredJson == null) return const <GeminiParsedTransaction>[];

    final decoded = jsonDecode(structuredJson);
    List<dynamic> rawItems;
    if (decoded is Map<String, dynamic> && decoded['transactions'] is List) {
      rawItems = decoded['transactions'] as List<dynamic>;
    } else if (decoded is Map<String, dynamic> && decoded['items'] is List) {
      rawItems = decoded['items'] as List<dynamic>;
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
      final parsed = _mapTransactionObject(
        item,
        accounts,
        categoryTree: categoryTree,
      );
      if (parsed != null) {
        result.add(parsed);
      }
    }
    return result;
  }

  /// Разбирает JSON-ответ Gemini Vision для товарного чека или банковской выписки
  /// с определением типа документа и извлечением массива распознанных расходов.
  static ({
    ReceiptDocumentKind documentKind,
    List<GeminiParsedTransaction> transactions,
  }) parseReceiptDocumentResponseJson(
    String rawResponseBody,
    List<Account> accounts, {
    Map<String, List<String>>? categoryTree,
  }) {
    final structuredJson = _extractStructuredJsonText(rawResponseBody);
    if (structuredJson == null) {
      return (
        documentKind: ReceiptDocumentKind.unknown,
        transactions: const <GeminiParsedTransaction>[],
      );
    }

    final decoded = jsonDecode(structuredJson);

    // 1. Корневой JSON-массив: [{title, amount, currency, category, subCategory, date}]
    if (decoded is List<dynamic>) {
      final result = <GeminiParsedTransaction>[];
      for (final item in decoded) {
        if (item is! Map<String, dynamic>) continue;
        final normalized = <String, dynamic>{
          ...item,
          if (item['type'] == null) 'type': 'expense',
        };
        final tx = _mapTransactionObject(
          normalized,
          accounts,
          categoryTree: categoryTree,
        );
        if (tx != null) result.add(tx);
      }
      return (
        documentKind: result.length > 1
            ? ReceiptDocumentKind.receipt
            : ReceiptDocumentKind.unknown,
        transactions: result,
      );
    }

    if (decoded is Map<String, dynamic>) {
      final kind = ReceiptDocumentKind.fromRaw(
        (decoded['documentType'] as String?) ??
            (decoded['document_type'] as String?) ??
            (decoded['documentKind'] as String?),
      );

      // 2. Структурированный формат: {documentType, items: [...]} или {transactions: [...]}
      final listRaw = decoded['items'] ?? decoded['transactions'];
      if (listRaw is List<dynamic>) {
        final result = <GeminiParsedTransaction>[];
        for (final item in listRaw) {
          if (item is! Map<String, dynamic>) continue;
          final normalized = <String, dynamic>{
            ...item,
            if (item['type'] == null) 'type': 'expense',
          };
          final tx = _mapTransactionObject(
            normalized,
            accounts,
            categoryTree: categoryTree,
          );
          if (tx != null) result.add(tx);
        }
        return (
          documentKind: kind == ReceiptDocumentKind.unknown
              ? ReceiptDocumentKind.receipt
              : kind,
          transactions: result,
        );
      }

      // 3. Обратная совместимость со старым одиночным форматом чека.
      final merchant = (decoded['merchant'] as String?)?.trim();
      final desc = ((decoded['title'] as String?) ??
              (decoded['description'] as String?))
          ?.trim();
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
      final tx = _mapTransactionObject(
        normalized,
        accounts,
        categoryTree: categoryTree,
      );
      return (
        documentKind: kind == ReceiptDocumentKind.unknown
            ? ReceiptDocumentKind.receipt
            : kind,
        transactions: tx != null
            ? <GeminiParsedTransaction>[tx]
            : const <GeminiParsedTransaction>[],
      );
    }

    return (
      documentKind: ReceiptDocumentKind.unknown,
      transactions: const <GeminiParsedTransaction>[],
    );
  }

  /// Разбирает JSON-ответ Gemini Vision для чека/выписки и возвращает список транзакций.
  static List<GeminiParsedTransaction> parseReceiptResponseJson(
    String rawResponseBody,
    List<Account> accounts, {
    Map<String, List<String>>? categoryTree,
  }) {
    return parseReceiptDocumentResponseJson(
      rawResponseBody,
      accounts,
      categoryTree: categoryTree,
    ).transactions;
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
    List<Account> accounts, {
    Map<String, List<String>>? categoryTree,
  }) {
    final rawAmount = map['amount'];
    final parsedAmount = rawAmount is num
        ? rawAmount.toDouble()
        : double.tryParse(rawAmount?.toString().replaceAll(',', '.') ?? '');
    if (parsedAmount == null) return null;
    final amount = parsedAmount.abs();
    if (amount <= 0) return null;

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
    final category = _normalizeCategory(
      rawCategory,
      type,
      categoryTree: categoryTree,
    );

    final rawSubCategory = ((map['subCategory'] as String?) ??
            (map['sub_category'] as String?) ??
            (map['subcategory'] as String?))
        ?.trim();
    final subCategory = _normalizeSubCategory(
      rawSubCategory,
      category,
      categoryTree: categoryTree,
    );

    final rawTitle = (map['title'] as String?)?.trim();
    final rawDescription = (map['description'] as String?)?.trim();
    final description = (rawTitle != null && rawTitle.isNotEmpty)
        ? rawTitle
        : (rawDescription != null && rawDescription.isNotEmpty)
            ? rawDescription
            : (subCategory != null && subCategory.isNotEmpty
                ? '$category ($subCategory)'
                : category);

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
      subCategory: subCategory,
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

  static String _normalizeCategory(
    String? raw,
    TransactionType type, {
    Map<String, List<String>>? categoryTree,
  }) {
    if (raw != null && raw.isNotEmpty) {
      final tree = categoryTree ?? kDefaultExpenseCategoryTree;
      final all = <String>{
        ...tree.keys,
        ...kExpenseCategories,
        ...kIncomeCategories,
        'Цели',
        'Накопления',
        'Перевод',
      };
      for (final candidate in all) {
        if (candidate.toLowerCase() == raw.toLowerCase()) {
          return candidate;
        }
      }
      return _capitalizeFirst(raw);
    }
    return switch (type) {
      TransactionType.income => 'Зарплата / Фриланс',
      TransactionType.transfer => 'Перевод',
      TransactionType.expense => 'Другое',
    };
  }

  static String? _normalizeSubCategory(
    String? raw,
    String category, {
    Map<String, List<String>>? categoryTree,
  }) {
    if (raw == null || raw.trim().isEmpty) return null;
    final cleaned = raw.trim();
    if (cleaned.toLowerCase() == 'null' || cleaned == '-') return null;

    final tree = categoryTree ?? kDefaultExpenseCategoryTree;
    final existing = tree[category] ?? const <String>[];
    for (final candidate in existing) {
      if (candidate.toLowerCase() == cleaned.toLowerCase()) {
        return candidate;
      }
    }
    return _capitalizeFirst(cleaned);
  }

  static String _capitalizeFirst(String input) {
    if (input.isEmpty) return input;
    return input[0].toUpperCase() + input.substring(1);
  }

  static String _formatCategoryTreeForPrompt(
    Map<String, List<String>>? categoryTree,
  ) {
    final tree = (categoryTree != null && categoryTree.isNotEmpty)
        ? categoryTree
        : kDefaultExpenseCategoryTree;
    final lines = <String>[];
    tree.forEach((category, subCategories) {
      if (subCategories.isEmpty) {
        lines.add('- $category');
      } else {
        lines.add('- $category: ${subCategories.join(', ')}');
      }
    });
    return lines.join('\n');
  }

  /// Правила синонимов ПриватБанка и остальных карт для системных промптов Gemini.
  static const String _accountSynonymsPromptRules = '''
Правила сопоставления счетов (строго соблюдай):
- «приват выплат», «карта для выплат», «для выплат», «дебетовая приват», «зарплатная приват» -> accountId="privat_payout" («ПриватБанк • Для выплат»).
- «приват кредитка», «универсальная», «с кредитной приват», «кредитка приват» -> accountId="privat_credit" («ПриватБанк Универсальная»).
- Если сказано просто «приват» / «приватбанк» без упоминания кредита или конверта -> по умолчанию используй дебетовую accountId="privat_payout" («ПриватБанк • Для выплат»).
- «конверт» / «копилка» -> accountId="privat_envelope" («ПриватБанк Конверт»).
- «моно черная» / «моно блэк» / просто «моно» -> accountId="mono_black" («Monobank Black»).
- «моно белая» / «белая карта» -> accountId="mono_white" («Monobank White»).
- «наличные» / «нал» / «кеш» -> accountId="cash_uah" (для UAH) или accountId="cash_eur" (для EUR).
- «whitebit» / «вайтбит» / «usdt» / «крипта» -> accountId="whitebit_usdt" («WhiteBIT USDT»).
''';

  static Account? _findAccountById(List<Account> accounts, String id) {
    for (final acc in accounts) {
      if (acc.id == id) return acc;
    }
    return null;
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
        type: AccountType.credit,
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

      // 2. Точные синонимы ПриватБанка: разделяем «Для выплат» (дебетовая) и «Универсальная» (кредитка).
      final mentionsPrivat = RegExp(r'(приват|privat)').hasMatch(normalized);
      if (RegExp(r'(выплат|виплат|зарплат|дебетов)').hasMatch(normalized) &&
          (mentionsPrivat ||
              RegExp(r'(выплат|виплат)').hasMatch(normalized))) {
        final payout = _findAccountById(accounts, 'privat_payout');
        if (payout != null) return payout;
      }
      if (RegExp(r'(универсальн|універсальн|кредит)').hasMatch(normalized)) {
        final credit = _findAccountById(accounts, 'privat_credit');
        if (credit != null) return credit;
      }
      if (RegExp(r'(конверт|копилк)').hasMatch(normalized)) {
        final envelope = _findAccountById(accounts, 'privat_envelope');
        if (envelope != null) return envelope;
      }
      if (mentionsPrivat) {
        // Просто «приват» без уточнения -> дебетовая «ПриватБанк • Для выплат» (если есть в списке).
        final payout = _findAccountById(accounts, 'privat_payout');
        if (payout != null) return payout;
        final credit = _findAccountById(accounts, 'privat_credit');
        if (credit != null) return credit;
      }

      // 3. Частичное совпадение по названию счета или банка.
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

    // 4. Подбор по валюте (например EUR -> Наличные EUR, USDT -> WhiteBIT USDT).
    for (final acc in accounts) {
      if (acc.currency == currency) return acc;
    }

    // 5. Счет по умолчанию.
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
    List<Account> accounts, {
    Map<String, List<String>>? categoryTree,
  }) {
    final today = MoneyFormatter.formatIsoDate(DateTime.now());
    final accountsDesc = accounts
        .map(
          (a) =>
              'id="${a.id}", name="${a.name}", bank="${a.bank}", currency="${a.currency.code}", type="${a.type.name}"',
        )
        .join('\n');
    final categoriesDesc = _formatCategoryTreeForPrompt(categoryTree);

    final prompt = '''
Ты финансовый AI-парсер приложения CHAMP Finance.
Извлеки ВСЕ финансовые операции (одну или несколько) из текста пользователя.
Сегодняшняя дата: $today.

Доступные счета пользователя:
$accountsDesc

Дерево разделов и подразделов расходов пользователя:
$categoriesDesc

Категории доходов: ${kIncomeCategories.join(', ')}.

$_accountSynonymsPromptRules
Дополнительные правила:
- Если во фразе несколько трат/доходов/переводов (например «Кофе 125 грн моно черная и такси 210 грн приват»), верни каждую операцию отдельным элементом массива transactions.
- Для расходов подбирай раздел (category) и подраздел (subCategory) в первую очередь из дерева пользователя; если подходящего подраздела нет, предложи лаконичный новый подраздел на русском языке.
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
                  'subCategory': <String, dynamic>{'type': 'STRING'},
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

  /// Формирует тело мультимодального аудио-запроса для `gemini-2.5-flash`
  /// (`inlineData: { mimeType, data }`) с расшифровкой речи и извлечением транзакций.
  static Map<String, dynamic> buildVoiceRequestBody(
    Uint8List audioBytes,
    String mimeType,
    List<Account> accounts, {
    Map<String, List<String>>? categoryTree,
  }) {
    final today = MoneyFormatter.formatIsoDate(DateTime.now());
    final accountsDesc = accounts
        .map(
          (a) =>
              'id="${a.id}", name="${a.name}", bank="${a.bank}", currency="${a.currency.code}", type="${a.type.name}"',
        )
        .join('\n');
    final categoriesDesc = _formatCategoryTreeForPrompt(categoryTree);

    final prompt = '''
Ты голосовой финансовый AI-ассистент приложения CHAMP Finance.
Прослушай прикреплённую голосовую команду пользователя на русском или украинском языке:
1) В поле `transcript` верни точную и аккуратную текстовую расшифровку сказанного пользователем.
2) В массив `transactions` извлеки ВСЕ финансовые операции (расходы, доходы, переводы), упомянутые в речи.
Сегодняшняя дата: $today.

Доступные счета пользователя:
$accountsDesc

Дерево разделов и подразделов расходов пользователя:
$categoriesDesc

Категории доходов: ${kIncomeCategories.join(', ')}.

$_accountSynonymsPromptRules
Дополнительные правила:
- Выбирай accountId строго из списка счетов пользователя. Если счёт не назван, используй mono_black для UAH, cash_eur для EUR, whitebit_usdt для USDT.
- Подбирай category и subCategory из дерева пользователя; при необходимости создай лаконичный новый подраздел.
- Валюта строго одна из: UAH, USD, EUR, USDT. Тип строго один из: expense, income, transfer.
''';

    return <String, dynamic>{
      'contents': <Map<String, dynamic>>[
        <String, dynamic>{
          'parts': <Map<String, dynamic>>[
            <String, dynamic>{'text': prompt},
            <String, dynamic>{
              'inlineData': <String, dynamic>{
                'mimeType': mimeType,
                'data': base64Encode(audioBytes),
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
            'transcript': <String, dynamic>{'type': 'STRING'},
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
                  'subCategory': <String, dynamic>{'type': 'STRING'},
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
          'required': <String>['transcript', 'transactions'],
        },
      },
    };
  }

  /// Формирует тело мультимодального запроса в Gemini Vision (`gemini-2.5-flash`)
  /// для распознавания фото бумажных чеков и скриншотов мобильного банкинга (Monobank, Приват24, WhiteBIT).
  static Map<String, dynamic> buildReceiptRequestBody(
    Uint8List imageBytes,
    String mimeType,
    List<Account> accounts, {
    Map<String, List<String>>? categoryTree,
  }) {
    final today = MoneyFormatter.formatIsoDate(DateTime.now());
    final accountsDesc = accounts
        .map(
          (a) =>
              'id="${a.id}", name="${a.name}", bank="${a.bank}", currency="${a.currency.code}", type="${a.type.name}"',
        )
        .join('\n');
    final categoriesDesc = _formatCategoryTreeForPrompt(categoryTree);

    final prompt = '''
Ты финансовый AI-аналитик изображений приложения CHAMP Finance.
Проанализируй прикреплённое изображение (base64) и извлеки ВСЕ расходы в строгий JSON.
Сегодняшняя дата: $today.

Доступные счета пользователя:
$accountsDesc

Текущие разделы и подразделы расходов пользователя:
$categoriesDesc

$_accountSynonymsPromptRules
Инструкции по типу документа:
1. Определи тип изображения (`documentType`):
   - `receipt` — если это фото/скан бумажного или электронного товарного/фискального чека (супермаркет, аптека, кофейня, АЗС и т.д.).
     В этом случае разбери товарные позиции чека и СГРУППИРУЙ однородные товары по подразделам внутри раздела (например: «Продукты» -> «Мясо и птица», «Продукты» -> «Кофе и напитки», «Продукты» -> «Молочные продукты»), учитывая скидки так, чтобы сумма групп соответствовала итогу чека. В поле `title` укажи краткое название магазина и группы товаров (например: «Сільпо: курица, говядина»).
   - `bank_statement` — если это скриншот мобильного банкинга / выписки (Monobank, Приват24, WhiteBIT, Revolut и др.).
     В этом случае извлеки КАЖДУЮ расходную операцию отдельной записью: дату (`YYYY-MM-DD`), сумму (положительным числом), валюту (`UAH`/`USD`/`EUR`/`USDT`), название мерчанта/операции (`title`), раздел (`category`), подраздел (`subCategory`) и подходящую карту/счёт (`accountId`). Входящие пополнения и заголовки интерфейса не включай.

Правила категоризации:
- В первую очередь используй существующие разделы и подразделы пользователя из списка выше.
- Если среди существующих нет подходящего подраздела, создай новый лаконичный и логичный подраздел на русском языке (1–3 слова).
- Если на скриншоте виден конкретный банк/карта (Monobank Black/White, Приват24 «Для выплат» или «Универсальная», WhiteBIT), обязательно подбери точный `accountId` из списка счетов.
- Дату приводи строго к формату `YYYY-MM-DD`; если год не указан, используй текущий год из сегодняшней даты ($today).
''';

    return <String, dynamic>{
      'contents': <Map<String, dynamic>>[
        <String, dynamic>{
          'parts': <Map<String, dynamic>>[
            <String, dynamic>{'text': prompt},
            <String, dynamic>{
              'inlineData': <String, dynamic>{
                'mimeType': mimeType,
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
            'documentType': <String, dynamic>{
              'type': 'STRING',
              'enum': <String>['receipt', 'bank_statement'],
            },
            'items': <String, dynamic>{
              'type': 'ARRAY',
              'items': <String, dynamic>{
                'type': 'OBJECT',
                'properties': <String, dynamic>{
                  'title': <String, dynamic>{'type': 'STRING'},
                  'amount': <String, dynamic>{'type': 'NUMBER'},
                  'currency': <String, dynamic>{
                    'type': 'STRING',
                    'enum': <String>['UAH', 'USD', 'EUR', 'USDT'],
                  },
                  'category': <String, dynamic>{'type': 'STRING'},
                  'subCategory': <String, dynamic>{'type': 'STRING'},
                  'date': <String, dynamic>{'type': 'STRING'},
                  'accountId': <String, dynamic>{'type': 'STRING'},
                },
                'required': <String>[
                  'title',
                  'amount',
                  'currency',
                  'category',
                  'subCategory',
                  'date',
                ],
              },
            },
          },
          'required': <String>['documentType', 'items'],
        },
      },
    };
  }

  void dispose() {
    _client.close();
  }
}
