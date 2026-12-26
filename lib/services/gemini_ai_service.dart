import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:http/http.dart' as http;

import '../core/utils/money_formatter.dart';
import '../features/smart_input/smart_input_parser.dart';
import '../models/models.dart';
import 'remote_vault_service.dart';
import 'storage_service.dart';

/// Изображение из пакетного чанка CHAMP Vision (имя файла, байты и MIME-тип).
typedef VisionChunkImage = ({
  String fileName,
  Uint8List bytes,
  String mimeType,
});

/// Тип документа, распознанного через Gemini Vision.
enum ReceiptDocumentKind {
  receipt('Товарный чек'),
  bankStatement('Банковская выписка'),
  balanceScreen('Баланс счёта'),
  unknown('Изображение');

  const ReceiptDocumentKind(this.label);

  final String label;

  static ReceiptDocumentKind fromRaw(String? value) {
    final normalized = (value ?? '').toLowerCase().trim();
    if (normalized == 'balance_screen' ||
        normalized == 'balance_snapshot' ||
        normalized == 'account_balance' ||
        normalized == 'balance' ||
        normalized.contains('залишок') ||
        normalized.contains('баланс')) {
      return ReceiptDocumentKind.balanceScreen;
    }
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

/// Снимок текущего баланса счёта, обнаруженный CHAMP Vision на скриншоте банка
/// (например, строка «Залишок 26 927.05 ₴» в Monobank, «Доступно» в Приват24 или баланс WhiteBIT).
class DetectedBalanceSnapshot {
  const DetectedBalanceSnapshot({
    required this.detectedBalance,
    required this.balanceCurrency,
    required this.balanceAccountId,
  });

  /// Обнаруженный остаток на счёте (неотрицательное число, округлённое до 2 знаков).
  final double detectedBalance;

  /// Валюта обнаруженного баланса (`UAH`, `USD`, `EUR`, `USDT`).
  final ChampCurrency balanceCurrency;

  /// ID наиболее подходящего кошелька пользователя (`mono_black`, `privat_payout` и т.д.).
  final String balanceAccountId;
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
    this.isAccountExplicitlySpecified = true,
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

  /// `true`, если пользователь явно указал карту/кошелёк (или счёт виден на скрине),
  /// `false`, если кошелёк подставлен по умолчанию.
  final bool isAccountExplicitlySpecified;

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
    bool? isAccountExplicitlySpecified,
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
      isAccountExplicitlySpecified:
          isAccountExplicitlySpecified ?? this.isAccountExplicitlySpecified,
    );
  }
}

/// Результат разбора текста, аудиозаписи или изображения (чека / банковской выписки / баланса).
class AiParseResult {
  const AiParseResult({
    required this.transactions,
    required this.usedGemini,
    this.fallbackReason,
    this.documentKind = ReceiptDocumentKind.unknown,
    this.balanceSnapshot,
    this.balanceSnapshots = const <DetectedBalanceSnapshot>[],
    this.transcript,
    this.usedModel,
  });

  final List<GeminiParsedTransaction> transactions;
  final bool usedGemini;
  final String? fallbackReason;
  final ReceiptDocumentKind documentKind;

  /// Обнаруженный на скриншоте текущий остаток счёта (`Залишок` / `Баланс` / `Доступно`).
  final DetectedBalanceSnapshot? balanceSnapshot;

  /// Все снимки остатков счетов, найденные в одном пакетном запросе (до 4 скриншотов).
  final List<DetectedBalanceSnapshot> balanceSnapshots;

  /// Расшифровка голосовой команды (заполняется при анализе аудио через Gemini).
  final String? transcript;

  /// Фактически использованная модель Gemini (например `gemini-3.8-flash`).
  final String? usedModel;

  /// Возвращает все найденные остатки счетов с обратной совместимостью по `balanceSnapshot`.
  List<DetectedBalanceSnapshot> get effectiveBalanceSnapshots {
    if (balanceSnapshots.isNotEmpty) return balanceSnapshots;
    if (balanceSnapshot != null) {
      return <DetectedBalanceSnapshot>[balanceSnapshot!];
    }
    return const <DetectedBalanceSnapshot>[];
  }

  bool get isEmpty => transactions.isEmpty;
  bool get isNotEmpty => transactions.isNotEmpty;
  bool get hasBalanceSnapshot => effectiveBalanceSnapshots.isNotEmpty;
  bool get hasAnyResult => transactions.isNotEmpty || hasBalanceSnapshot;
}

/// Результат анализа одного файла в пакетной загрузке CHAMP Vision.
class VisionBatchFileOutcome {
  const VisionBatchFileOutcome({
    required this.fileName,
    required this.result,
  });

  final String fileName;
  final AiParseResult result;
}

/// Объединённый результат пакетного анализа нескольких фото чеков и скриншотов выписок.
class VisionBatchMergeResult {
  const VisionBatchMergeResult({
    required this.transactions,
    required this.balanceSnapshotsByAccount,
    required this.warnings,
    required this.duplicatesRemoved,
    required this.usedGemini,
    required this.documentKind,
  });

  /// Все распознанные операции из пачки после мягкой кросс-файловой дедупликации.
  final List<GeminiParsedTransaction> transactions;

  /// Снимки балансов, сгруппированные по `balanceAccountId` (по каждой карте хранится последний/самый свежий).
  final Map<String, DetectedBalanceSnapshot> balanceSnapshotsByAccount;

  /// Предупреждения по файлам пачки, которые не удалось распознать (без обрыва остальных).
  final List<String> warnings;

  /// Количество перекрывающихся операций, схлопнутых между разными скриншотами.
  final int duplicatesRemoved;

  final bool usedGemini;
  final ReceiptDocumentKind documentKind;

  bool get hasAnyResult =>
      transactions.isNotEmpty || balanceSnapshotsByAccount.isNotEmpty;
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

/// Внутренняя конфигурация маршрута AI-запроса:
/// - либо прямой вызов Google Gemini API с личным ключом пользователя;
/// - либо безопасный вызов через серверный FastAPI-прокси (`POST /api/v1/ai/generate`, `GET /api/v1/ai/models`).
class _AiEndpoint {
  const _AiEndpoint.direct(this.apiKey)
      : serverUrl = '',
        jwtToken = '',
        isProxy = false;

  const _AiEndpoint.proxy({
    required this.serverUrl,
    required this.jwtToken,
  })  : apiKey = '',
        isProxy = true;

  final String apiKey;
  final String serverUrl;
  final String jwtToken;
  final bool isProxy;

  String get cacheIdentity =>
      isProxy ? 'proxy:$serverUrl' : 'direct:$apiKey';
}

/// Сервис интеграции с Google Gemini API (`gemini-3.8-flash`) через REST и Structured JSON Output.
///
/// Маршрутизация запросов (3 уровня приоритета):
/// 1. Личный API-ключ пользователя (прямой запрос в `generativelanguage.googleapis.com`).
/// 2. Авторизованная облачная сессия DigitalOcean (`POST /api/v1/ai/generate` и `GET /api/v1/ai/models` с Bearer JWT).
/// 3. Локальный `SmartInputParser` (для текста) либо понятная подсказка о входе в облако / настройке ключа.
class GeminiAiService {
  GeminiAiService({
    http.Client? httpClient,
    StorageService? storageService,
    this.apiKeyProvider,
    this.remoteVaultConfigProvider,
    String? initialModel,
    this.retryDelays = defaultRetryDelays,
  })  : _client = httpClient ?? http.Client(),
        _storage = storageService {
    final storedModel = initialModel ?? _storage?.loadGeminiModel();
    final sanitized = sanitizeModelName(storedModel);
    _activeModel = sanitized;
    if (_storage != null &&
        storedModel != null &&
        storedModel.trim().isNotEmpty &&
        storedModel.replaceFirst(RegExp(r'^models/'), '').trim() != sanitized) {
      _storage.saveGeminiModel(sanitized);
    }
  }

  /// Единое сообщение при отсутствии личного ключа и облачной сессии.
  static const String noAiAccessMessage =
      'Войдите в облачный аккаунт для встроенного AI или укажите свой Gemini API-ключ в настройках';

  final http.Client _client;
  final StorageService? _storage;
  final String Function()? apiKeyProvider;
  final RemoteVaultConfig Function()? remoteVaultConfigProvider;

  /// Задержки между автоматическими повторами при сетевых обрывах и `HTTP 503` / `HTTP 429`.
  final List<Duration> retryDelays;

  /// Стандартные паузы backoff: до 2 ретраев с задержками `1200 мс` и `2400 мс`.
  static const List<Duration> defaultRetryDelays = <Duration>[
    Duration(milliseconds: 1200),
    Duration(milliseconds: 2400),
  ];

  /// Максимальное количество изображений в одном мультимодальном батч-запросе CHAMP Vision.
  static const int maxVisionBatchChunkSize = 4;

  /// Минимальный интервал между тихими фоновыми прогревами соединения (`prewarmConnection`).
  static const Duration prewarmCooldown = Duration(seconds: 45);

  static const String modelName = 'gemini-3.8-flash';

  /// Приоритетный список универсальных мультимодальных моделей (точное совпадение в приоритете).
  static const List<String> fallbackModelPriority = <String>[
    'gemini-3.8-flash',
    'gemini-3.8-pro',
    'gemini-3.5-flash',
    'gemini-3.0-flash',
    'gemini-2.5-flash',
    'gemini-2.0-flash',
  ];

  /// Специализированные суффиксы/токены моделей, которые НЕ принимают изображения
  /// или не предназначены для универсального мультимодального Vision/JSON-разбора.
  static const List<String> excludedModelTokens = <String>[
    'tts',
    'audio',
    'native-audio',
    'embedding',
    'imagen',
    'veo',
    'bisociative',
    'aqa',
  ];

  static final Uri generateContentUri = buildGenerateContentUri(modelName);

  /// Кэшированная подтверждённая рабочая модель в рамках сессии.
  String _activeModel = modelName;

  /// Время последнего тихого прогрева соединения (`prewarmConnection`).
  DateTime? _lastPrewarmAt;

  /// Кэш доступных мультимодальных моделей текущей сессии (заполняется из `/v1beta/models` или `/api/v1/ai/models`).
  List<String> _cachedAvailableModels = const <String>[];
  String? _cachedModelsIdentity;

  /// Текущая активная модель Gemini (может автоматически обновиться при фолбэке).
  String get activeModel => _activeModel;

  /// Кэшированный отранжированный список доступных мультимодальных моделей текущей сессии.
  List<String> get cachedAvailableModels =>
      List<String>.unmodifiable(_cachedAvailableModels);

  /// Тихий фоновый «прогрев» DNS/TLS-соединения к Gemini API (или серверному AI-прокси)
  /// и кэша доступных моделей.
  ///
  /// Выполняется не чаще 1 раза в 45 секунд с коротким таймаутом `5 сек`.
  /// Полностью подавляет любые сетевые/HTTP-ошибки и никогда не нарушает работу UI.
  Future<void> prewarmConnection({
    String? apiKey,
    Duration timeout = const Duration(seconds: 5),
  }) async {
    final endpoint = _resolveEndpoint(overrideKey: apiKey);
    if (endpoint == null) return;

    final now = DateTime.now();
    if (_lastPrewarmAt != null &&
        _cachedModelsIdentity == endpoint.cacheIdentity &&
        now.difference(_lastPrewarmAt!) < prewarmCooldown) {
      return;
    }
    _lastPrewarmAt = now;

    try {
      final res = await _sendListModelsRequest(
        endpoint: endpoint,
        timeout: timeout,
      );
      if (res.statusCode != 200) return;

      final bodyText = utf8.decode(res.bodyBytes, allowMalformed: true);
      final ranked = selectRankedAvailableModels(bodyText);
      if (ranked.isNotEmpty) {
        _cachedAvailableModels = ranked;
        _cachedModelsIdentity = endpoint.cacheIdentity;
        if (isSpecializedOrDisallowedModel(_activeModel)) {
          final best = selectBestAvailableModel(bodyText);
          if (best != null && best.isNotEmpty) {
            _activeModel = best;
          }
        }
      }
    } catch (_) {
      // Тихое подавление ошибок прогрева — UI никогда не должен видеть сбой pre-warm.
    }
  }

  /// Возвращает `true`, если имя модели содержит специализированные токены
  /// (`tts`, `audio`, `native-audio`, `embedding`, `imagen`, `veo`, `bisociative`, `aqa`).
  static bool isSpecializedOrDisallowedModel(String rawModel) {
    final lower =
        rawModel.replaceFirst(RegExp(r'^models/'), '').trim().toLowerCase();
    if (lower.isEmpty) return true;
    for (final token in excludedModelTokens) {
      if (lower.contains(token)) {
        return true;
      }
    }
    return false;
  }

  /// Проверяет сохранённое имя модели и автоматически мигрирует специализированные
  /// (`-tts`, `-audio` и т.д.) и устаревшие/закрытые для новых ключей имена
  /// (`gemini-2.5-pro`, `gemini-2.5-flash`, `gemini-1.5-*`, `gemini-1.0-*`, `gemini-pro`)
  /// на актуальную мультимодальную модель `gemini-3.8-flash`.
  static String sanitizeModelName(String? rawModel) {
    final clean =
        (rawModel ?? '').replaceFirst(RegExp(r'^models/'), '').trim();
    if (clean.isEmpty) return modelName;
    final lower = clean.toLowerCase();
    if (isSpecializedOrDisallowedModel(lower) ||
        lower == 'gemini-2.5-pro' ||
        lower == 'gemini-2.5-flash' ||
        lower == 'gemini-pro' ||
        lower == 'gemini-pro-vision' ||
        lower.startsWith('gemini-1.0') ||
        lower.startsWith('gemini-1.5')) {
      return modelName;
    }
    return clean;
  }

  /// Извлекает рекомендованное сервером имя модели из текста ошибки HTTP 404
  /// (например: `Please update your code to use models/gemini-3.8-flash`).
  /// Исключает упавшую модель и модели с запрещёнными токенами (`tts`, `audio` и т.д.).
  static String? extractSuggestedModelFromError(
    http.Response response, {
    String? excludeModel,
  }) {
    final message = extractApiErrorMessage(response);
    if (message == null || message.isEmpty) return null;

    final normalizedExclude = (excludeModel ?? '')
        .replaceFirst(RegExp(r'^models/'), '')
        .trim()
        .toLowerCase();

    String? cleanCandidate(String raw) {
      final trimmed = raw.replaceAll(RegExp(r'[.,;:!?]+$'), '').trim();
      if (trimmed.isEmpty) return null;
      if (trimmed.toLowerCase() == normalizedExclude) return null;
      if (isSpecializedOrDisallowedModel(trimmed)) return null;
      return trimmed;
    }

    // 1. Сначала ищем явную рекомендацию вроде `use models/gemini-3.8-flash`.
    final directRegex = RegExp(
      r'(?:use|try|switch to|migrate to)\s+models/([a-zA-Z0-9._-]+)',
      caseSensitive: false,
    );
    for (final match in directRegex.allMatches(message)) {
      final candidate = cleanCandidate(match.group(1) ?? '');
      if (candidate != null) return candidate;
    }

    // 2. Затем проверяем все упоминания `models/<name>`, пропуская упавшую модель.
    final genericRegex = RegExp(r'models/([a-zA-Z0-9._-]+)');
    for (final match in genericRegex.allMatches(message)) {
      final candidate = cleanCandidate(match.group(1) ?? '');
      if (candidate != null) return candidate;
    }

    return null;
  }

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

  /// Формирует эндпоинт серверного AI-прокси `POST {serverUrl}/api/v1/ai/generate`.
  static Uri buildServerAiGenerateUri(String serverUrl) {
    final normalized = RemoteVaultService.normalizeServerUrl(serverUrl);
    return Uri.parse('$normalized/api/v1/ai/generate');
  }

  /// Формирует эндпоинт серверного списка моделей `GET {serverUrl}/api/v1/ai/models`.
  static Uri buildServerAiModelsUri(String serverUrl) {
    final normalized = RemoteVaultService.normalizeServerUrl(serverUrl);
    return Uri.parse('$normalized/api/v1/ai/models');
  }

  String _resolveApiKey([String? overrideKey]) {
    if (overrideKey != null) return overrideKey.trim();
    if (apiKeyProvider != null) return apiKeyProvider!().trim();
    return (_storage?.loadGeminiApiKey() ?? '').trim();
  }

  RemoteVaultConfig? _resolveRemoteConfig() {
    final cfg = remoteVaultConfigProvider?.call() ?? _storage?.loadRemoteVaultConfig();
    if (cfg == null || !cfg.isConnected) return null;
    final normalizedUrl = RemoteVaultService.normalizeServerUrl(cfg.serverUrl);
    if (normalizedUrl.isEmpty || cfg.jwtToken.trim().isEmpty) return null;
    return cfg.copyWith(serverUrl: normalizedUrl);
  }

  /// Определяет маршрут запроса по приоритету:
  /// 1) Личный API-ключ (`direct`);
  /// 2) Авторизованный сервер DigitalOcean (`proxy`);
  /// 3) `null`, если нет ни ключа, ни облачной сессии.
  _AiEndpoint? _resolveEndpoint({String? overrideKey}) {
    final localKey = _resolveApiKey(overrideKey);
    if (localKey.isNotEmpty) {
      return _AiEndpoint.direct(localKey);
    }
    final remote = _resolveRemoteConfig();
    if (remote != null) {
      return _AiEndpoint.proxy(
        serverUrl: remote.serverUrl,
        jwtToken: remote.jwtToken.trim(),
      );
    }
    return null;
  }

  /// Проверяет, задан ли пользовательский API-ключ Gemini.
  bool get hasApiKey => _resolveApiKey().isNotEmpty;

  /// Проверяет, доступен ли встроенный серверный AI-прокси через облачный аккаунт.
  bool get hasServerAiProxy => _resolveRemoteConfig() != null;

  /// Проверяет, есть ли любой способ обратиться к Gemini AI (личный ключ ИЛИ серверный прокси).
  bool get hasAiAccess => hasApiKey || hasServerAiProxy;

  Future<http.Response> _sendGenerateContentRequest({
    required String model,
    required Map<String, dynamic> payload,
    required _AiEndpoint endpoint,
    required Duration timeout,
  }) {
    if (endpoint.isProxy) {
      return _client
          .post(
            buildServerAiGenerateUri(endpoint.serverUrl),
            headers: <String, String>{
              'Content-Type': 'application/json',
              'Authorization': 'Bearer ${endpoint.jwtToken}',
            },
            body: jsonEncode(<String, dynamic>{
              'model': model.replaceFirst(RegExp(r'^models/'), '').trim(),
              'payload': payload,
            }),
          )
          .timeout(timeout);
    }

    return _client
        .post(
          buildGenerateContentUri(model, apiKey: endpoint.apiKey),
          headers: const <String, String>{
            'Content-Type': 'application/json',
          },
          body: jsonEncode(payload),
        )
        .timeout(timeout);
  }

  Future<http.Response> _sendListModelsRequest({
    required _AiEndpoint endpoint,
    required Duration timeout,
  }) {
    if (endpoint.isProxy) {
      return _client
          .get(
            buildServerAiModelsUri(endpoint.serverUrl),
            headers: <String, String>{
              'Authorization': 'Bearer ${endpoint.jwtToken}',
            },
          )
          .timeout(timeout);
    }
    return _client
        .get(buildListModelsUri(endpoint.apiKey))
        .timeout(timeout);
  }

  /// Извлекает точное сообщение об ошибке (`error.message` или FastAPI `detail`) из JSON-ответа.
  static String? extractApiErrorMessage(http.Response response) {
    try {
      final raw = utf8.decode(response.bodyBytes, allowMalformed: true).trim();
      if (raw.isEmpty) return null;
      final decoded = jsonDecode(raw);
      if (decoded is Map<String, dynamic>) {
        final err = decoded['error'];
        if (err is Map<String, dynamic>) {
          final msg = (err['message'] as String?)?.trim();
          if (msg != null && msg.isNotEmpty) {
            return _compactErrorMessage(msg);
          }
          final status = (err['status'] as String?)?.trim();
          if (status != null && status.isNotEmpty) {
            return _compactErrorMessage(status);
          }
        } else if (err is String && err.trim().isNotEmpty) {
          return _compactErrorMessage(err);
        }
        final detail = decoded['detail'];
        if (detail is String && detail.trim().isNotEmpty) {
          return _compactErrorMessage(detail);
        }
        final topMsg = (decoded['message'] as String?)?.trim();
        if (topMsg != null && topMsg.isNotEmpty) {
          return _compactErrorMessage(topMsg);
        }
      }
      return _compactErrorMessage(raw);
    } catch (_) {
      final fallback = response.body.trim();
      if (fallback.isEmpty) return null;
      return _compactErrorMessage(fallback);
    }
  }

  static String _compactErrorMessage(String message) {
    final singleLine = message.replaceAll(RegExp(r'\s+'), ' ').trim();
    if (singleLine.length <= 220) return singleLine;
    return '${singleLine.substring(0, 217)}...';
  }

  static String _formatHttpError(String serviceLabel, http.Response response) {
    final detail = extractApiErrorMessage(response);
    if (detail != null && detail.isNotEmpty) {
      return '$serviceLabel (HTTP ${response.statusCode}): $detail';
    }
    return '$serviceLabel недоступен (HTTP ${response.statusCode})';
  }

  static bool _isModelRelatedBadRequest(http.Response response) {
    final msg = (extractApiErrorMessage(response) ?? '').toLowerCase();
    return msg.contains('model') ||
        msg.contains('modality') ||
        msg.contains('not found') ||
        msg.contains('not supported') ||
        msg.contains('unsupported');
  }

  static bool _isTransientOverloadStatus(int statusCode) {
    return statusCode == 503 || statusCode == 429;
  }

  /// Определяет, является ли исключение временным сетевым сбоем, при котором нужен авто-ретрай
  /// (`ClientException`, `TimeoutException`, `Failed to fetch`, `SocketException`, разрыв TLS).
  static bool _isRetryableNetworkError(Object error) {
    if (error is TimeoutException || error is http.ClientException) {
      return true;
    }
    final msg = error.toString().toLowerCase();
    return msg.contains('failed to fetch') ||
        msg.contains('clientexception') ||
        msg.contains('socketexception') ||
        msg.contains('connection reset') ||
        msg.contains('connection closed') ||
        msg.contains('handshake') ||
        msg.contains('timed out') ||
        msg.contains('timeoutexception') ||
        msg.contains('network');
  }

  /// Выполняет POST к `generateContent` (напрямую или через серверный прокси) с авто-ретраем
  /// при сетевых сбоях и временной перегрузке (`HTTP 503` / `HTTP 429`).
  Future<http.Response> _postWithTransientRetries({
    required String model,
    required Map<String, dynamic> body,
    required _AiEndpoint endpoint,
    required Duration timeout,
  }) async {
    for (var attempt = 0; attempt <= retryDelays.length; attempt++) {
      if (attempt > 0) {
        final delay = retryDelays[attempt - 1];
        if (delay > Duration.zero) {
          await Future<void>.delayed(delay);
        }
      }
      try {
        final response = await _sendGenerateContentRequest(
          model: model,
          payload: body,
          endpoint: endpoint,
          timeout: timeout,
        );

        if (!_isTransientOverloadStatus(response.statusCode) ||
            attempt == retryDelays.length) {
          return response;
        }
      } catch (error) {
        if (!_isRetryableNetworkError(error) ||
            attempt == retryDelays.length) {
          rethrow;
        }
      }
    }

    // Недостижимая ветка: цикл всегда возвращает ответ или пробрасывает исключение на последней попытке.
    throw http.ClientException('Не удалось выполнить запрос к Gemini API');
  }

  /// Выполняет POST к `generateContent` для активной модели; устойчиво обрабатывает:
  /// 1. Сетевые обрывы (`ClientException` / `Failed to fetch` / таймаут) и перегрузку
  ///    (`HTTP 503` / `HTTP 429`): до 2 авто-ретраев (`1200 мс`, `2400 мс`),
  ///    а если основная модель всё ещё отдаёт `503`/`429` — временное переключение на следующую
  ///    доступную мультимодальную модель из `/v1beta/models` (без перезаписи дефолтной модели).
  /// 2. `HTTP 400` со схемой/моделью: повтор без `responseSchema` или подбор модели.
  /// 3. `HTTP 404`: извлечение рекомендованной сервером модели (`use models/<name>`) или подбор через `/v1beta/models`.
  Future<({http.Response response, String model})> _postWithModelFallback({
    required Map<String, dynamic> body,
    required _AiEndpoint endpoint,
    required Duration timeout,
  }) async {
    var currentModel = isSpecializedOrDisallowedModel(_activeModel)
        ? modelName
        : _activeModel;
    _activeModel = currentModel;

    var response = await _postWithTransientRetries(
      model: currentModel,
      body: body,
      endpoint: endpoint,
      timeout: timeout,
    );

    if (response.statusCode == 200) {
      return (response: response, model: currentModel);
    }

    // При сохраняющейся перегрузке (HTTP 503 / HTTP 429) временно пробуем следующие доступные
    // мультимодальные модели из списка моделей, НЕ перезаписывая дефолтную модель пользователя.
    if (_isTransientOverloadStatus(response.statusCode)) {
      final fallbackCandidates = await _discoverFallbackModels(
        endpoint: endpoint,
        excludeModels: <String>{currentModel},
        timeout: timeout,
      );
      var attempts = 0;
      for (final candidate in fallbackCandidates) {
        if (attempts >= 3) break;
        attempts++;
        try {
          final fallbackResponse = await _sendGenerateContentRequest(
            model: candidate,
            payload: body,
            endpoint: endpoint,
            timeout: timeout,
          );
          if (fallbackResponse.statusCode == 200) {
            return (response: fallbackResponse, model: candidate);
          }
          response = fallbackResponse;
        } catch (_) {
          // Если резервная модель временно оборвалась по сети, пробуем следующего кандидата.
        }
      }
      return (response: response, model: currentModel);
    }

    // При HTTP 400 сначала пробуем повторить без responseSchema (если она была в запросе).
    if (response.statusCode == 400 &&
        body['generationConfig'] is Map &&
        (body['generationConfig'] as Map).containsKey('responseSchema')) {
      final relaxedGenConfig = Map<String, dynamic>.from(
        body['generationConfig'] as Map<String, dynamic>,
      )..remove('responseSchema');
      final relaxedBody = <String, dynamic>{
        ...body,
        'generationConfig': relaxedGenConfig,
      };
      response = await _sendGenerateContentRequest(
        model: currentModel,
        payload: relaxedBody,
        endpoint: endpoint,
        timeout: timeout,
      );
      if (response.statusCode == 200) {
        return (response: response, model: currentModel);
      }
    }

    // При HTTP 404 сначала проверяем прямую подсказку модели в error.message (`use models/<name>`).
    if (response.statusCode == 404) {
      final suggested = extractSuggestedModelFromError(
        response,
        excludeModel: currentModel,
      );
      if (suggested != null && suggested.isNotEmpty) {
        currentModel = suggested;
        _activeModel = suggested;
        _storage?.saveGeminiModel(suggested);
        response = await _sendGenerateContentRequest(
          model: currentModel,
          payload: body,
          endpoint: endpoint,
          timeout: timeout,
        );
        if (response.statusCode == 200) {
          return (response: response, model: currentModel);
        }
      }
    }

    // При HTTP 404 или 400, связанном с самой моделью/модальностью, ищем безопасную модель через список моделей.
    if (response.statusCode == 404 ||
        (response.statusCode == 400 && _isModelRelatedBadRequest(response))) {
      final discovered = await _discoverFallbackModel(
        endpoint: endpoint,
        failedModel: currentModel,
        timeout: timeout,
      );
      if (discovered != null &&
          discovered.isNotEmpty &&
          !isSpecializedOrDisallowedModel(discovered)) {
        currentModel = discovered;
        _activeModel = discovered;
        if (discovered.startsWith('gemini-3.')) {
          _storage?.saveGeminiModel(discovered);
        }
        response = await _sendGenerateContentRequest(
          model: currentModel,
          payload: body,
          endpoint: endpoint,
          timeout: timeout,
        );
        if (response.statusCode == 200) {
          return (response: response, model: currentModel);
        }
      }
    }

    return (response: response, model: currentModel);
  }

  /// Возвращает отранжированный список доступных мультимодальных моделей
  /// (из прогретого кэша сессии или через `/v1beta/models` / `/api/v1/ai/models`).
  Future<List<String>> _discoverFallbackModels({
    required _AiEndpoint endpoint,
    required Set<String> excludeModels,
    required Duration timeout,
  }) async {
    final normalizedExcludes = excludeModels
        .map((m) => m.replaceFirst(RegExp(r'^models/'), '').trim())
        .where((m) => m.isNotEmpty)
        .toSet();

    if (_cachedAvailableModels.isNotEmpty &&
        _cachedModelsIdentity == endpoint.cacheIdentity) {
      return _cachedAvailableModels
          .where((m) => !normalizedExcludes.contains(m))
          .toList();
    }

    try {
      final res = await _sendListModelsRequest(
        endpoint: endpoint,
        timeout: timeout,
      );
      if (res.statusCode != 200) return const <String>[];
      final bodyText = utf8.decode(res.bodyBytes, allowMalformed: true);
      final allRanked = selectRankedAvailableModels(bodyText);
      if (allRanked.isNotEmpty) {
        _cachedAvailableModels = allRanked;
        _cachedModelsIdentity = endpoint.cacheIdentity;
      }
      return allRanked
          .where((m) => !normalizedExcludes.contains(m))
          .toList();
    } catch (_) {
      return const <String>[];
    }
  }

  /// Выбирает лучшую доступную мультимодальную модель с поддержкой `generateContent`.
  Future<String?> _discoverFallbackModel({
    required _AiEndpoint endpoint,
    required String failedModel,
    required Duration timeout,
  }) async {
    final normalizedFailed =
        failedModel.replaceFirst(RegExp(r'^models/'), '').trim();
    final candidates = await _discoverFallbackModels(
      endpoint: endpoint,
      excludeModels: normalizedFailed.isEmpty
          ? const <String>{}
          : <String>{normalizedFailed},
      timeout: timeout,
    );
    if (candidates.isNotEmpty) {
      return candidates.first;
    }
    if (_cachedAvailableModels.isNotEmpty &&
        _cachedModelsIdentity == endpoint.cacheIdentity) {
      return _cachedAvailableModels.first;
    }
    return null;
  }

  /// Возвращает отранжированный список универсальных мультимодальных моделей из `GET /v1beta/models`.
  ///
  /// 1. Жёстко исключает специализированные модели (`tts`, `audio`, `native-audio`,
  ///    `embedding`, `imagen`, `veo`, `bisociative`, `aqa`).
  /// 2. Сначала добавляет **точные совпадения** из `fallbackModelPriority`.
  /// 3. Затем — безопасные префиксные варианты из `fallbackModelPriority`.
  /// 4. Затем — любые доступные `gemini-3.*` и `gemini-2.*` модели (отдавая предпочтение `-flash`).
  static List<String> selectRankedAvailableModels(
    String rawModelsJson, {
    Set<String> excludeModels = const <String>{},
  }) {
    try {
      final decoded = jsonDecode(rawModelsJson);
      if (decoded is! Map<String, dynamic>) return const <String>[];
      final rawModels = decoded['models'];
      if (rawModels is! List<dynamic>) return const <String>[];

      final normalizedExcludes = excludeModels
          .map((m) => m.replaceFirst(RegExp(r'^models/'), '').trim())
          .where((m) => m.isNotEmpty)
          .toSet();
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
        if (shortName.isEmpty) continue;
        if (isSpecializedOrDisallowedModel(shortName)) continue;
        if (!available.contains(shortName)) {
          available.add(shortName);
        }
      }

      if (available.isEmpty) return const <String>[];

      final ranked = <String>[];
      void addCandidate(String candidate) {
        if (normalizedExcludes.contains(candidate)) return;
        if (!ranked.contains(candidate)) {
          ranked.add(candidate);
        }
      }

      // 1. Точные совпадения по приоритетному списку.
      for (final preferred in fallbackModelPriority) {
        for (final candidate in available) {
          if (candidate == preferred) addCandidate(candidate);
        }
      }

      // 2. Безопасные префиксные варианты.
      for (final preferred in fallbackModelPriority) {
        for (final candidate in available) {
          if (candidate.startsWith('$preferred-')) addCandidate(candidate);
        }
      }

      // 3. Динамический подбор: gemini-3.* (-flash), gemini-3.*, gemini-2.* (-flash), gemini-2.*, gemini-*.
      final dynamicMatchers = <bool Function(String)>[
        (c) => c.startsWith('gemini-3.') && c.contains('flash'),
        (c) => c.startsWith('gemini-3.'),
        (c) => c.startsWith('gemini-2.') && c.contains('flash'),
        (c) => c.startsWith('gemini-2.'),
        (c) => c.startsWith('gemini-'),
      ];
      for (final matches in dynamicMatchers) {
        for (final candidate in available) {
          if (matches(candidate)) addCandidate(candidate);
        }
      }

      return ranked;
    } catch (_) {
      return const <String>[];
    }
  }

  /// Выбирает оптимальную универсальную мультимодальную модель из ответа `GET /v1beta/models`.
  static String? selectBestAvailableModel(
    String rawModelsJson, {
    String? excludeModel,
  }) {
    final normalizedExclude =
        (excludeModel ?? '').replaceFirst(RegExp(r'^models/'), '').trim();
    final ranked = selectRankedAvailableModels(
      rawModelsJson,
      excludeModels: normalizedExclude.isEmpty
          ? const <String>{}
          : <String>{normalizedExclude},
    );
    if (ranked.isNotEmpty) {
      return ranked.first;
    }

    // Если единственная доступная модель совпала с excludeModel, возвращаем её как последний шанс.
    final fallbackAll = selectRankedAvailableModels(rawModelsJson);
    if (fallbackAll.isNotEmpty) {
      return fallbackAll.first;
    }
    return null;
  }

  /// Алиас для текстового умного ввода (`parseNaturalLanguageTransactions`).
  Future<AiParseResult> parseNaturalInput(
    String text,
    List<Account> accounts, {
    Map<String, List<String>>? categoryTree,
    Duration timeout = const Duration(seconds: 15),
  }) {
    return parseNaturalLanguageTransactions(
      text,
      accounts,
      categoryTree: categoryTree,
      timeout: timeout,
    );
  }

  /// Извлекает одну или несколько транзакций из текстовой фразы пользователя.
  /// При отсутствии API-ключа и облачной сессии или сбое сети автоматически откатывается на `SmartInputParser`.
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

    final endpoint = _resolveEndpoint();
    if (endpoint == null) {
      return _fallbackLocalParse(
        trimmed,
        accounts,
        reason: noAiAccessMessage,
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
        endpoint: endpoint,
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
        defaultAccountExplicitlySpecified:
            SmartInputParser.hasExplicitAccountMention(
          trimmed,
          accounts: accounts,
        ),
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

  /// Прямой AI-разбор голосовой записи (аудио base64) через `gemini-3.8-flash` (напрямую или через серверный прокси):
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

    final endpoint = _resolveEndpoint();
    if (endpoint == null) {
      return const AiParseResult(
        transactions: <GeminiParsedTransaction>[],
        usedGemini: false,
        fallbackReason: noAiAccessMessage,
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
        endpoint: endpoint,
        timeout: timeout,
      );

      if (call.response.statusCode != 200) {
        return AiParseResult(
          transactions: const <GeminiParsedTransaction>[],
          usedGemini: false,
          fallbackReason: _formatHttpError('Gemini Audio', call.response),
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

  /// Алиас для анализа фото чека, выписки или экрана баланса счёта (`CHAMP Vision`).
  Future<AiParseResult> analyzeReceiptOrStatement(
    Uint8List imageBytes,
    String mimeType,
    List<Account> accounts, {
    Map<String, List<String>>? categoryTree,
    Duration timeout = const Duration(seconds: 25),
  }) {
    return parseReceiptImage(
      imageBytes,
      mimeType,
      accounts,
      categoryTree: categoryTree,
      timeout: timeout,
    );
  }

  /// Мультимодально анализирует фото товарного чека, скриншот мобильного банкинга
  /// или экран баланса счёта через `gemini-3.8-flash` (напрямую или через серверный прокси).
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

    final endpoint = _resolveEndpoint();
    if (endpoint == null) {
      return const AiParseResult(
        transactions: <GeminiParsedTransaction>[],
        usedGemini: false,
        fallbackReason: noAiAccessMessage,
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
        endpoint: endpoint,
        timeout: timeout,
      );

      if (call.response.statusCode != 200) {
        return AiParseResult(
          transactions: const <GeminiParsedTransaction>[],
          usedGemini: false,
          fallbackReason: _formatHttpError('Gemini Vision', call.response),
        );
      }

      final bodyText =
          utf8.decode(call.response.bodyBytes, allowMalformed: true);
      final parsedDoc = parseReceiptDocumentResponseJson(
        bodyText,
        accounts,
        categoryTree: categoryTree,
      );
      if (parsedDoc.transactions.isEmpty &&
          parsedDoc.balanceSnapshots.isEmpty &&
          parsedDoc.balanceSnapshot == null) {
        return const AiParseResult(
          transactions: <GeminiParsedTransaction>[],
          usedGemini: false,
          fallbackReason:
              'Не удалось извлечь расходы или баланс с изображения. Попробуйте более четкое фото или скриншот.',
        );
      }

      return AiParseResult(
        transactions: parsedDoc.transactions,
        usedGemini: true,
        documentKind: parsedDoc.documentKind,
        balanceSnapshot: parsedDoc.balanceSnapshot,
        balanceSnapshots: parsedDoc.balanceSnapshots,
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

  /// Мультимодально анализирует пакет до **4 изображений** (`VisionChunkImage`) в одном HTTP-запросе
  /// к Gemini Vision (напрямую или через серверный прокси) с явной нумерацией файлов
  /// и авто-ретраем сетевых обрывов и `HTTP 503`/`429`.
  Future<AiParseResult> analyzeReceiptImagesChunk(
    List<VisionChunkImage> images,
    List<Account> accounts, {
    Map<String, List<String>>? categoryTree,
    String? apiKey,
    Duration timeout = const Duration(seconds: 45),
  }) async {
    final validImages = images
        .where((img) => img.bytes.isNotEmpty)
        .take(maxVisionBatchChunkSize)
        .toList();
    if (validImages.isEmpty) {
      return const AiParseResult(
        transactions: <GeminiParsedTransaction>[],
        usedGemini: false,
        fallbackReason: 'Пакет изображений пуст',
      );
    }

    final endpoint = _resolveEndpoint(overrideKey: apiKey);
    if (endpoint == null) {
      return const AiParseResult(
        transactions: <GeminiParsedTransaction>[],
        usedGemini: false,
        fallbackReason: noAiAccessMessage,
      );
    }

    try {
      final body = buildReceiptChunkRequestBody(
        validImages,
        accounts,
        categoryTree: categoryTree,
      );
      final call = await _postWithModelFallback(
        body: body,
        endpoint: endpoint,
        timeout: timeout,
      );

      if (call.response.statusCode != 200) {
        return AiParseResult(
          transactions: const <GeminiParsedTransaction>[],
          usedGemini: false,
          fallbackReason: _formatHttpError('Gemini Vision', call.response),
        );
      }

      final bodyText =
          utf8.decode(call.response.bodyBytes, allowMalformed: true);
      final parsedDoc = parseReceiptDocumentResponseJson(
        bodyText,
        accounts,
        categoryTree: categoryTree,
      );
      if (parsedDoc.transactions.isEmpty &&
          parsedDoc.balanceSnapshots.isEmpty &&
          parsedDoc.balanceSnapshot == null) {
        return const AiParseResult(
          transactions: <GeminiParsedTransaction>[],
          usedGemini: false,
          fallbackReason:
              'Не удалось извлечь операции или остаток из пачки изображений.',
        );
      }

      return AiParseResult(
        transactions: parsedDoc.transactions,
        usedGemini: true,
        documentKind: parsedDoc.documentKind,
        balanceSnapshot: parsedDoc.balanceSnapshot,
        balanceSnapshots: parsedDoc.balanceSnapshots,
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

  /// Проверяет работоспособность личного API-ключа Gemini или встроенного серверного AI-прокси.
  Future<AiConnectionCheckResult> testConnection(
    String apiKey, {
    Duration timeout = const Duration(seconds: 10),
  }) async {
    final trimmed = apiKey.trim();
    final endpoint = trimmed.isNotEmpty
        ? _AiEndpoint.direct(trimmed)
        : _resolveEndpoint(overrideKey: '');
    if (endpoint == null) {
      return const AiConnectionCheckResult(
        ok: false,
        message: noAiAccessMessage,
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
        endpoint: endpoint,
        timeout: timeout,
      );

      if (call.response.statusCode == 200) {
        final modeSuffix = endpoint.isProxy ? ' через серверный AI-прокси' : '';
        return AiConnectionCheckResult(
          ok: true,
          message: 'Подключение к ${call.model}$modeSuffix успешно установлено',
        );
      }
      if (call.response.statusCode == 400 ||
          call.response.statusCode == 401 ||
          call.response.statusCode == 403) {
        return AiConnectionCheckResult(
          ok: false,
          message: endpoint.isProxy
              ? _formatHttpError('Серверный AI', call.response)
              : 'Ключ отклонен API Gemini (HTTP ${call.response.statusCode})',
        );
      }
      return AiConnectionCheckResult(
        ok: false,
        message: _formatHttpError(
          endpoint.isProxy ? 'Серверный AI' : 'Сервер Gemini',
          call.response,
        ),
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
      defaultAccountExplicitlySpecified: transcript != null
          ? SmartInputParser.hasExplicitAccountMention(transcript)
          : true,
    );
    return (transcript: transcript, transactions: txs);
  }

  /// Разбирает полный JSON-ответ Gemini API с одной или несколькими транзакциями.
  static List<GeminiParsedTransaction> parseTransactionsResponseJson(
    String rawResponseBody,
    List<Account> accounts, {
    Map<String, List<String>>? categoryTree,
    bool? defaultAccountExplicitlySpecified,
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
        defaultAccountExplicitlySpecified: defaultAccountExplicitlySpecified,
      );
      if (parsed != null) {
        result.add(parsed);
      }
    }
    return result;
  }

  /// Проверяет, не является ли элемент списка транзакций ошибочно распознанной строкой
  /// остатка/баланса счёта («Залишок», «Баланс», «Остаток после операции», «Доступно»).
  static bool _isLikelyBalanceRow(
    Map<String, dynamic> item,
    DetectedBalanceSnapshot? snapshot,
  ) {
    final title = ((item['title'] as String?) ??
            (item['description'] as String?) ??
            (item['merchant'] as String?) ??
            '')
        .toLowerCase()
        .trim();

    final hasBalanceKeyword = title.contains('залишок') ||
        title.contains('остаток') ||
        title.contains('баланс') ||
        title.contains('на рахунку') ||
        title.contains('на счете') ||
        title.contains('на счёте') ||
        title == 'доступно' ||
        title.startsWith('доступно ') ||
        title == 'balance' ||
        title.startsWith('balance ') ||
        title.contains('remaining balance') ||
        title.contains('available balance');

    if (hasBalanceKeyword) return true;

    // Дополнительная защита: если найден balanceSnapshot, а сумма в item совпадает
    // с detectedBalance и название пустое или техническое — не добавляем как расход.
    if (snapshot != null) {
      final parsedAmount = _parseNumericValue(item['amount'])?.abs();
      if (parsedAmount != null &&
          (parsedAmount - snapshot.detectedBalance).abs() < 0.01 &&
          (title.isEmpty ||
              title == 'monobank' ||
              title == 'приват24' ||
              title == 'приватбанк' ||
              title == 'whitebit' ||
              title == 'счет' ||
              title == 'счёт' ||
              title == 'карта')) {
        return true;
      }
    }

    return false;
  }

  /// Безопасно парсит число из JSON (число или строка вида `"26 927,05 ₴"`).
  static double? _parseNumericValue(dynamic raw) {
    if (raw == null) return null;
    if (raw is num) return raw.toDouble();
    final cleaned = raw
        .toString()
        .replaceAll(RegExp(r'[\s\u00A0\u202F₴$€]'), '')
        .replaceAll(',', '.')
        .replaceAll(RegExp(r'[^0-9.\-]'), '');
    if (cleaned.isEmpty) return null;
    return double.tryParse(cleaned);
  }

  /// Извлекает снимок текущего остатка счёта (`balanceSnapshot`) из ответа Gemini Vision.
  static DetectedBalanceSnapshot? _parseBalanceSnapshot(
    Map<String, dynamic> decoded,
    List<Account> accounts,
  ) {
    Map<String, dynamic>? source;
    final nested = decoded['balanceSnapshot'] ?? decoded['balance_snapshot'];
    if (nested is Map<String, dynamic>) {
      source = nested;
    } else if (decoded.containsKey('detectedBalance') ||
        decoded.containsKey('detected_balance')) {
      source = decoded;
    }
    if (source == null) return null;

    final rawBalance = source['detectedBalance'] ??
        source['detected_balance'] ??
        source['balance'] ??
        source['amount'];
    final parsedBalance = _parseNumericValue(rawBalance);
    if (parsedBalance == null || parsedBalance < 0) return null;

    final rawCurrency = (source['balanceCurrency'] as String?) ??
        (source['balance_currency'] as String?) ??
        (source['currency'] as String?);
    final currency = ChampCurrency.fromCode(rawCurrency);

    final rawAccountHint = (source['balanceAccountId'] as String?) ??
        (source['balance_account_id'] as String?) ??
        (source['accountId'] as String?) ??
        (source['accountName'] as String?) ??
        (source['bank'] as String?);
    final resolvedAccount = _resolveAccount(
      hint: rawAccountHint,
      currency: currency,
      accounts: accounts,
    );

    return DetectedBalanceSnapshot(
      detectedBalance: double.parse(parsedBalance.toStringAsFixed(2)),
      balanceCurrency: currency,
      balanceAccountId: resolvedAccount.id,
    );
  }

  /// Извлекает все снимки балансов из ответа Gemini Vision:
  /// поддерживает как массив `balanceSnapshots: [...]` (для батча из 2–4 скринов),
  /// так и одиночный объект `balanceSnapshot`.
  static List<DetectedBalanceSnapshot> _parseBalanceSnapshots(
    Map<String, dynamic> decoded,
    List<Account> accounts,
  ) {
    final result = <DetectedBalanceSnapshot>[];
    final seenAccounts = <String, int>{};

    void addSnap(DetectedBalanceSnapshot? snap) {
      if (snap == null) return;
      final existingIdx = seenAccounts[snap.balanceAccountId];
      if (existingIdx != null) {
        result[existingIdx] = snap;
      } else {
        seenAccounts[snap.balanceAccountId] = result.length;
        result.add(snap);
      }
    }

    final rawList = decoded['balanceSnapshots'] ?? decoded['balance_snapshots'];
    if (rawList is List<dynamic>) {
      for (final item in rawList) {
        if (item is Map<String, dynamic>) {
          addSnap(_parseBalanceSnapshot(item, accounts));
        }
      }
    }

    addSnap(_parseBalanceSnapshot(decoded, accounts));
    return result;
  }

  /// Разбирает JSON-ответ Gemini Vision для товарного чека, банковской выписки,
  /// скриншота баланса счёта или пакетного чанка (до 4 фото) с извлечением
  /// `balanceSnapshot` / `balanceSnapshots` и массива операций.
  static ({
    ReceiptDocumentKind documentKind,
    List<GeminiParsedTransaction> transactions,
    DetectedBalanceSnapshot? balanceSnapshot,
    List<DetectedBalanceSnapshot> balanceSnapshots,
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
        balanceSnapshot: null,
        balanceSnapshots: const <DetectedBalanceSnapshot>[],
      );
    }

    final decoded = jsonDecode(structuredJson);

    // 1. Корневой JSON-массив: [{title, amount, currency, category, subCategory, date}]
    if (decoded is List<dynamic>) {
      final result = <GeminiParsedTransaction>[];
      for (final item in decoded) {
        if (item is! Map<String, dynamic>) continue;
        if (_isLikelyBalanceRow(item, null)) continue;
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
        balanceSnapshot: null,
        balanceSnapshots: const <DetectedBalanceSnapshot>[],
      );
    }

    if (decoded is Map<String, dynamic>) {
      final kind = ReceiptDocumentKind.fromRaw(
        (decoded['documentType'] as String?) ??
            (decoded['document_type'] as String?) ??
            (decoded['documentKind'] as String?),
      );
      final balanceSnapshots = _parseBalanceSnapshots(decoded, accounts);
      final balanceSnapshot =
          balanceSnapshots.isNotEmpty ? balanceSnapshots.last : null;

      bool isBalanceLikeItem(Map<String, dynamic> item) {
        if (balanceSnapshots.isEmpty) {
          return _isLikelyBalanceRow(item, null);
        }
        for (final snap in balanceSnapshots) {
          if (_isLikelyBalanceRow(item, snap)) return true;
        }
        return false;
      }

      // 2. Структурированный формат: {documentType, balanceSnapshot?, balanceSnapshots?, items: [...]}
      final listRaw = decoded['items'] ?? decoded['transactions'];
      if (listRaw is List<dynamic>) {
        final result = <GeminiParsedTransaction>[];
        for (final item in listRaw) {
          if (item is! Map<String, dynamic>) continue;
          if (isBalanceLikeItem(item)) continue;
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
        final resolvedKind = kind != ReceiptDocumentKind.unknown
            ? kind
            : (result.isEmpty && balanceSnapshot != null
                ? ReceiptDocumentKind.balanceScreen
                : ReceiptDocumentKind.receipt);
        return (
          documentKind: resolvedKind,
          transactions: result,
          balanceSnapshot: balanceSnapshot,
          balanceSnapshots: balanceSnapshots,
        );
      }

      // Если пришёл чистый снимок баланса без поля items/transactions.
      if (balanceSnapshot != null && decoded['amount'] == null) {
        return (
          documentKind: kind == ReceiptDocumentKind.unknown
              ? ReceiptDocumentKind.balanceScreen
              : kind,
          transactions: const <GeminiParsedTransaction>[],
          balanceSnapshot: balanceSnapshot,
          balanceSnapshots: balanceSnapshots,
        );
      }

      // 3. Обратная совместимость со старым одиночным форматом чека.
      if (isBalanceLikeItem(decoded)) {
        return (
          documentKind: balanceSnapshot != null
              ? ReceiptDocumentKind.balanceScreen
              : kind,
          transactions: const <GeminiParsedTransaction>[],
          balanceSnapshot: balanceSnapshot,
          balanceSnapshots: balanceSnapshots,
        );
      }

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
        balanceSnapshot: balanceSnapshot,
        balanceSnapshots: balanceSnapshots,
      );
    }

    return (
      documentKind: ReceiptDocumentKind.unknown,
      transactions: const <GeminiParsedTransaction>[],
      balanceSnapshot: null,
      balanceSnapshots: const <DetectedBalanceSnapshot>[],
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
    bool? defaultAccountExplicitlySpecified,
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

    final rawExplicit = map['isAccountExplicitlySpecified'] ??
        map['accountExplicitlySpecified'] ??
        map['account_explicitly_specified'];
    final isExplicit = rawExplicit is bool
        ? rawExplicit
        : (defaultAccountExplicitlySpecified ?? true);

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
      isAccountExplicitlySpecified: isExplicit,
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
- ВСЕГДА выбирай `accountId` строго из переданного выше списка «Доступные счета пользователя» (сопоставляй название, банк, платформу и валюту — например: Revolut, Wise, Binance, Monobank, ПриватБанк, WhiteBIT, Наличные и любые пользовательские названия).
- «приват выплат», «карта для выплат», «для выплат», «дебетовая приват», «зарплатная приват» -> дебетовая карта ПриватБанка (если есть в списке).
- «приват кредитка», «универсальная», «с кредитной приват», «кредитка приват» -> кредитная карта ПриватБанка (если есть в списке).
- Если сказано просто «приват» / «приватбанк» без упоминания кредита или конверта -> дебетовая карта ПриватБанка (если есть в списке).
- «конверт» / «копилка» -> накопительный конверт (если есть в списке).
- «моно черная» / «моно блэк» / просто «моно» -> Monobank Black (если есть в списке).
- «моно белая» / «белая карта» -> Monobank White (если есть в списке).
- «наличные» / «нал» / «кеш» -> наличный счёт соответствующей валюты (если есть в списке).
- «whitebit» / «вайтбит» / «binance» / «бинанс» / «usdt» / «крипта» -> соответствующий криптокошелёк пользователя.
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

      // 2. Динамическое сопоставление по названию, банку, заметке и транслитерациям (Revolut, Binance, Wise и др.).
      final dynamicMatch = SmartInputParser.matchExplicitAccount(
        normalized,
        accounts,
        detectedCurrency: currency,
      );
      if (dynamicMatch != null) {
        return dynamicMatch;
      }

      // 3. Точные синонимы ПриватБанка (для стандартного UA-шаблона).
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
        final payout = _findAccountById(accounts, 'privat_payout');
        if (payout != null) return payout;
        final credit = _findAccountById(accounts, 'privat_credit');
        if (credit != null) return credit;
      }

      // 4. Частичное совпадение по названию счета или банка.
      for (final acc in accounts) {
        final nameLower = acc.name.toLowerCase();
        final bankLower = acc.bank.toLowerCase();
        if (nameLower.contains(normalized) ||
            normalized.contains(nameLower) ||
            (normalized.length >= 3 && bankLower.contains(normalized))) {
          return acc;
        }
      }
    }

    // 5. Подбор по валюте (например EUR -> Revolut EUR / Наличные EUR, USDT -> Binance / WhiteBIT USDT).
    for (final acc in accounts) {
      if (acc.currency == currency) return acc;
    }

    // 6. Счет по умолчанию.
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
    if (accounts.isEmpty) {
      return const AiParseResult(
        transactions: <GeminiParsedTransaction>[],
        usedGemini: false,
        fallbackReason: 'Сначала добавьте хотя бы один кошелёк',
      );
    }

    final segments = text
        .split(RegExp(r'[;\n]+'))
        .map((s) => s.trim())
        .where((s) => s.isNotEmpty)
        .toList();

    final items = <GeminiParsedTransaction>[];
    for (final segment in segments) {
      final parsed = SmartInputParser.parse(segment, accounts: accounts);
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
          isAccountExplicitlySpecified: parsed.isAccountExplicitlySpecified,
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
- Выбирай accountId строго из списка доступных счетов. Если счет не указан явно, используй mono_black для UAH, cash_eur для EUR, whitebit_usdt для USDT и укажи isAccountExplicitlySpecified: false. Если пользователь явно назвал карту/банк/наличные — укажи isAccountExplicitlySpecified: true.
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
                  'isAccountExplicitlySpecified': <String, dynamic>{
                    'type': 'BOOLEAN',
                  },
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
  /// для распознавания фото бумажных чеков, скриншотов мобильного банкинга (Monobank, Приват24, WhiteBIT)
  /// и экранов текущего остатка счёта (`balanceSnapshot`).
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
Проанализируй прикреплённое изображение (base64) и верни строгий JSON: отдельно список расходов (`items`) и отдельно снимок остатка счёта (`balanceSnapshot`), если на экране показан текущий баланс карты/кошелька.
Сегодняшняя дата: $today.

Доступные счета пользователя:
$accountsDesc

Текущие разделы и подразделы расходов пользователя:
$categoriesDesc

$_accountSynonymsPromptRules
Инструкции по типу документа (`documentType`):
1. `receipt` — фото/скан бумажного или электронного товарного/фискального чека (супермаркет, аптека, кофейня, АЗС и т.д.).
   Разбери товарные позиции чека и СГРУППИРУЙ однородные товары по подразделам внутри раздела (например: «Продукты» -> «Мясо и птица», «Продукты» -> «Кофе и напитки», «Продукты» -> «Молочные продукты»), учитывая скидки так, чтобы сумма групп соответствовала итогу чека. В поле `title` укажи краткое название магазина и группы товаров (например: «Сільпо: курица, говядина»).
2. `bank_statement` — скриншот мобильного банкинга, ленты выписки или экрана деталей операции (Monobank, Приват24, WhiteBIT, Revolut и др.).
   Извлеки КАЖДУЮ расходную операцию отдельной записью в `items`: дату (`YYYY-MM-DD`), сумму (положительным числом), валюту (`UAH`/`USD`/`EUR`/`USDT`), название мерчанта/операции (`title`), раздел (`category`), подраздел (`subCategory`) и подходящую карту/счёт (`accountId`).
3. `balance_screen` — скриншот главного экрана карты/кошелька или баланса без новых расходных операций (в этом случае `items` должен быть пустым массивом `[]`, а `balanceSnapshot` — заполнен).

Снимок баланса счёта (`balanceSnapshot`):
- Если на скриншоте экрана банка (главный экран карты, выписка или экран деталей одной операции с блоком «Залишок» / «Баланс» / «Доступно» / «На рахунку» / «Остаток после операции») показан текущий остаток средств на счёте, ОБЯЗАТЕЛЬНО заполни объект `balanceSnapshot`:
  - `detectedBalance`: число (`number`), например `26927.05` (из поля «Залишок» / «Баланс» / «Доступно»);
  - `balanceCurrency`: строка (`UAH`, `USD`, `EUR`, `USDT`);
  - `balanceAccountId`: ID кошелька из списка доступных счетов, определённый по интерфейсу банка:
    * чёрный интерфейс / чёрная карта Monobank -> `mono_black`;
    * белый интерфейс / белая карта Monobank -> `mono_white`;
    * Приват24 карта «Для выплат» / дебетовая -> `privat_payout`;
    * Приват24 карта «Универсальная» / кредитный лимит -> `privat_credit`;
    * Приват24 «Конверт» -> `privat_envelope`;
    * WhiteBIT / USDT -> `whitebit_usdt`.
- Если на изображении (например, на бумажном чеке супермаркета) нет информации о текущем остатке на банковском счёте, НЕ включай `balanceSnapshot` (или оставь его null).

КРИТИЧЕСКОЕ ПРАВИЛО (ЗАПРЕТ ЛОЖНЫХ СПИСАНИЙ):
- НИКОГДА не записывай сумму из поля «Залишок» / «Баланс» / «Доступно» / «На рахунку» / «Остаток после операции» как расход или доход в массив `items`!
- Если на скриншоте открыт экран деталей одной операции (где сверху сумма самой операции, например оплата Apple Pay `-450.00 ₴`, а ниже блок «Залишок 26 927.05 ₴»):
  * в `items` добавь ТОЛЬКО саму расходную операцию (`450.00`), если она есть;
  * в `balanceSnapshot` запиши `detectedBalance: 26927.05`, `balanceCurrency: "UAH"`, `balanceAccountId: "mono_black"`.
- Если на скриншоте виден только остаток («Залишок 26 927.05 ₴») без расходной операции — верни `documentType: "balance_screen"`, `items: []` и заполненный `balanceSnapshot`.

Правила категоризации:
- В первую очередь используй существующие разделы и подразделы пользователя из списка выше.
- Если среди существующих нет подходящего подраздела, создай новый лаконичный и логичный подраздел на русском языке (1–3 слова).
- Дату приводи строго к формату `YYYY-MM-DD`; если год не указан, используй текущий год из сегодняшней даты ($today).

Верни ТОЛЬКО валидный JSON-объект (без Markdown-блоков и пояснений) строго по следующей структуре:
{
  "documentType": "receipt" | "bank_statement" | "balance_screen",
  "balanceSnapshot": {
    "detectedBalance": 26927.05,
    "balanceCurrency": "UAH" | "USD" | "EUR" | "USDT",
    "balanceAccountId": "mono_black"
  } | null,
  "items": [
    {
      "title": "Краткое название магазина или операции",
      "amount": 450.0,
      "currency": "UAH" | "USD" | "EUR" | "USDT",
      "category": "Раздел расходов",
      "subCategory": "Подраздел расходов",
      "date": "$today",
      "accountId": "mono_black"
    }
  ]
}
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
      },
    };
  }

  /// Формирует тело мультимодального батч-запроса в Gemini Vision для анализа **до 4 изображений**
  /// за один HTTP-запрос (`parts` содержит системный промпт + пронумерованные пары
  /// `[Файл #k: имя]` и `inlineData` для каждого скриншота).
  static Map<String, dynamic> buildReceiptChunkRequestBody(
    List<VisionChunkImage> images,
    List<Account> accounts, {
    Map<String, List<String>>? categoryTree,
  }) {
    final chunk = images.take(maxVisionBatchChunkSize).toList();
    final today = MoneyFormatter.formatIsoDate(DateTime.now());
    final accountsDesc = accounts
        .map(
          (a) =>
              'id="${a.id}", name="${a.name}", bank="${a.bank}", currency="${a.currency.code}", type="${a.type.name}"',
        )
        .join('\n');
    final categoriesDesc = _formatCategoryTreeForPrompt(categoryTree);

    final filesIndex = StringBuffer();
    for (var i = 0; i < chunk.length; i++) {
      filesIndex.writeln('[Файл #${i + 1}: ${chunk[i].fileName}]');
    }

    final prompt = '''
Ты высокоточный финансовый AI-аналитик изображений приложения CHAMP Finance.
К этому запросу прикреплено ${chunk.length} изображений (чеки, скриншоты выписок или экранов баланса банка):
${filesIndex.toString().trim()}
Сегодняшняя дата: $today.

Доступные счета пользователя:
$accountsDesc

Текущие разделы и подразделы расходов пользователя:
$categoriesDesc

$_accountSynonymsPromptRules
ОБЯЗАТЕЛЬНЫЕ ПРАВИЛА ПАКЕТНОГО РАЗБОРА:
1. Проанализируй КАЖДЫЙ прикреплённый скриншот строго по порядку от [Файл #1] до [Файл #${chunk.length}], НЕ пропуская ни одного файла и ни одной операции.
2. Извлекай для КАЖДОЙ операции в массиве `items`:
   - `title`: точное название магазина / мерчанта / операции;
   - `amount`: точная сумма операции положительным числом;
   - `currency`: валюта (`UAH` | `USD` | `EUR` | `USDT`);
   - `type`: `"expense"` (расход) или `"income"` (пополнение/доход);
   - `category`: раздел из дерева пользователя;
   - `subCategory`: подходящий подраздел (или лаконичный новый на русском 1–3 слова);
   - `date`: дата в формате `YYYY-MM-DD` (если год не указан, используй год из $today);
   - `accountId`: ID счёта/карты списания или зачисления из списка пользователя (определяй по интерфейсу банка: чёрный Monobank -> `mono_black`, белый Monobank -> `mono_white`, Приват24 «Для выплат» -> `privat_payout`, Приват24 «Универсальная» -> `privat_credit`, Конверт -> `privat_envelope`, WhiteBIT -> `whitebit_usdt`).
3. Если два соседних скриншота ленты перекрываются, не дублируй идентичную операцию дважды, но сохраняй все реальные отдельные покупки.
4. Отдельно извлекай остатки счетов («Залишок» / «Баланс» / «Доступно» / «На рахунку» / «Остаток после операции»):
   - запиши последний/самый свежий остаток по КАЖДОЙ карте в массив `balanceSnapshots` (а также в `balanceSnapshot`, если карта одна);
   - КРИТИЧЕСКОЕ ПРАВИЛО: НИКОГДА не записывай сумму из поля «Залишок» / «Баланс» / «Доступно» как расход или доход в `items`!

Верни ТОЛЬКО валидный JSON-объект (без Markdown-блоков и пояснений) строго по структуре:
{
  "documentType": "receipt" | "bank_statement" | "balance_screen",
  "balanceSnapshot": {
    "detectedBalance": 26927.05,
    "balanceCurrency": "UAH" | "USD" | "EUR" | "USDT",
    "balanceAccountId": "mono_black"
  } | null,
  "balanceSnapshots": [
    {
      "detectedBalance": 26927.05,
      "balanceCurrency": "UAH" | "USD" | "EUR" | "USDT",
      "balanceAccountId": "mono_black"
    }
  ],
  "items": [
    {
      "title": "Краткое название магазина или операции",
      "amount": 450.0,
      "currency": "UAH" | "USD" | "EUR" | "USDT",
      "type": "expense",
      "category": "Раздел расходов",
      "subCategory": "Подраздел расходов",
      "date": "$today",
      "accountId": "mono_black"
    }
  ]
}
''';

    final parts = <Map<String, dynamic>>[
      <String, dynamic>{'text': prompt},
    ];
    for (var i = 0; i < chunk.length; i++) {
      final img = chunk[i];
      parts.add(<String, dynamic>{
        'text': '[Файл #${i + 1}: ${img.fileName}]',
      });
      parts.add(<String, dynamic>{
        'inlineData': <String, dynamic>{
          'mimeType': img.mimeType,
          'data': base64Encode(img.bytes),
        },
      });
    }

    return <String, dynamic>{
      'contents': <Map<String, dynamic>>[
        <String, dynamic>{
          'parts': parts,
        },
      ],
      'generationConfig': <String, dynamic>{
        'temperature': 0.1,
        'responseMimeType': 'application/json',
      },
    };
  }

  /// Формирует нормализованный ключ операции для мягкой дедупликации
  /// перекрывающихся скриншотов выписок (дата + сумма + валюта + нормализованный мерчант).
  static String buildTransactionDedupKey(GeminiParsedTransaction tx) {
    final normDate = (tx.date ?? '').trim();
    final normAmount = tx.amount.toStringAsFixed(2);
    final normCurrency = tx.currency.code;
    final normMerchant = tx.description
        .toLowerCase()
        .replaceAll(RegExp(r'[^\p{L}\p{N}\s]+', unicode: true), ' ')
        .replaceAll(RegExp(r'\s+'), ' ')
        .trim();
    return '$normDate|$normAmount|$normCurrency|$normMerchant';
  }

  /// Объединяет результаты пакетного анализа нескольких файлов CHAMP Vision:
  /// - собирает все транзакции в единый список с мягкой кросс-файловой дедупликацией
  ///   (две одинаковые операции внутри одного чека сохраняются, а перекрытия между
  ///   двумя скриншотами ленты выписки схлопываются);
  /// - группирует `balanceSnapshot` / `balanceSnapshots` по `balanceAccountId`,
  ///   сохраняя самый свежий/последний остаток по каждой карте;
  /// - собирает предупреждения по проблемным файлам, не обрывая успешные результаты пачки.
  static VisionBatchMergeResult mergeBatchResults(
    List<VisionBatchFileOutcome> outcomes, {
    List<GeminiParsedTransaction> existingTransactions =
        const <GeminiParsedTransaction>[],
    Map<String, DetectedBalanceSnapshot> existingBalances =
        const <String, DetectedBalanceSnapshot>{},
  }) {
    final mergedTransactions = <GeminiParsedTransaction>[...existingTransactions];
    final balanceMap = <String, DetectedBalanceSnapshot>{...existingBalances};
    final warnings = <String>[];
    var duplicatesRemoved = 0;
    var usedGemini = false;
    var hasStatement = false;
    var hasReceipt = false;
    var hasBalanceScreen = false;

    // Считаем сколько раз каждый ключ уже встречался в предыдущих файлах пачки.
    final committedKeyCounts = <String, int>{};
    for (final tx in existingTransactions) {
      final key = buildTransactionDedupKey(tx);
      committedKeyCounts[key] = (committedKeyCounts[key] ?? 0) + 1;
    }

    for (final outcome in outcomes) {
      final res = outcome.result;
      if (res.usedGemini) usedGemini = true;

      if (!res.hasAnyResult) {
        final reason = (res.fallbackReason ?? '').trim();
        warnings.add(
          reason.isNotEmpty
              ? '«${outcome.fileName}»: $reason'
              : '«${outcome.fileName}»: не удалось распознать операции или баланс',
        );
        continue;
      }

      if (res.documentKind == ReceiptDocumentKind.bankStatement) {
        hasStatement = true;
      } else if (res.documentKind == ReceiptDocumentKind.receipt) {
        hasReceipt = true;
      } else if (res.documentKind == ReceiptDocumentKind.balanceScreen) {
        hasBalanceScreen = true;
      }

      // Кросс-файловая мягкая дедупликация с сохранением легитимных повторов внутри одного файла/чанка.
      final seenInThisFile = <String, int>{};
      for (final tx in res.transactions) {
        final key = buildTransactionDedupKey(tx);
        final inFileOrdinal = (seenInThisFile[key] ?? 0) + 1;
        seenInThisFile[key] = inFileOrdinal;

        final alreadyCommitted = committedKeyCounts[key] ?? 0;
        if (inFileOrdinal <= alreadyCommitted) {
          duplicatesRemoved++;
          continue;
        }
        mergedTransactions.add(tx);
      }

      // Обновляем максимальную кратность каждого ключа после текущего файла/чанка.
      for (final entry in seenInThisFile.entries) {
        final prev = committedKeyCounts[entry.key] ?? 0;
        if (entry.value > prev) {
          committedKeyCounts[entry.key] = entry.value;
        }
      }

      // Группируем все снимки балансов по счетам: последний скрин карты перезаписывает более ранний.
      for (final snap in res.effectiveBalanceSnapshots) {
        balanceMap[snap.balanceAccountId] = snap;
      }
    }

    final ReceiptDocumentKind kind;
    if (hasStatement) {
      kind = ReceiptDocumentKind.bankStatement;
    } else if (hasReceipt) {
      kind = ReceiptDocumentKind.receipt;
    } else if (hasBalanceScreen || balanceMap.isNotEmpty) {
      kind = ReceiptDocumentKind.balanceScreen;
    } else {
      kind = ReceiptDocumentKind.unknown;
    }

    return VisionBatchMergeResult(
      transactions: mergedTransactions,
      balanceSnapshotsByAccount: balanceMap,
      warnings: warnings,
      duplicatesRemoved: duplicatesRemoved,
      usedGemini: usedGemini,
      documentKind: kind,
    );
  }

  void dispose() {
    _client.close();
  }
}
