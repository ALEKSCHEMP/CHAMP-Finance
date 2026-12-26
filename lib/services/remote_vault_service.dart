import 'dart:convert';

import 'package:http/http.dart' as http;

import '../models/models.dart';

/// Конфигурация подключения к собственному серверу DigitalOcean.
class RemoteVaultConfig {
  const RemoteVaultConfig({
    this.serverUrl = '',
    this.jwtToken = '',
    this.username = '',
    this.userId = '',
    this.lastSyncedAt,
  });

  final String serverUrl;
  final String jwtToken;
  final String username;
  final String userId;
  final DateTime? lastSyncedAt;

  bool get isConnected =>
      serverUrl.trim().isNotEmpty && jwtToken.trim().isNotEmpty;

  RemoteVaultConfig copyWith({
    String? serverUrl,
    String? jwtToken,
    String? username,
    String? userId,
    DateTime? lastSyncedAt,
    bool clearLastSyncedAt = false,
  }) {
    return RemoteVaultConfig(
      serverUrl: serverUrl ?? this.serverUrl,
      jwtToken: jwtToken ?? this.jwtToken,
      username: username ?? this.username,
      userId: userId ?? this.userId,
      lastSyncedAt:
          clearLastSyncedAt ? null : (lastSyncedAt ?? this.lastSyncedAt),
    );
  }

  Map<String, dynamic> toJson() => <String, dynamic>{
        'serverUrl': serverUrl,
        'jwtToken': jwtToken,
        'username': username,
        'userId': userId,
        if (lastSyncedAt != null)
          'lastSyncedAt': lastSyncedAt!.toUtc().toIso8601String(),
      };

  factory RemoteVaultConfig.fromJson(Map<String, dynamic> json) {
    final rawSynced = json['lastSyncedAt'] as String?;
    return RemoteVaultConfig(
      serverUrl: (json['serverUrl'] as String? ?? '').trim(),
      jwtToken: (json['jwtToken'] as String? ?? '').trim(),
      username: (json['username'] as String? ?? '').trim(),
      userId: (json['userId'] as String? ?? '').trim(),
      lastSyncedAt: rawSynced != null ? DateTime.tryParse(rawSynced) : null,
    );
  }
}

/// Конверт синхронизируемого снимка данных пользователя (счета, транзакции с subCategory, цели, категории).
class VaultSnapshotEnvelope {
  const VaultSnapshotEnvelope({
    required this.updatedAt,
    required this.data,
    this.version = 1,
  });

  final DateTime updatedAt;
  final ChampAppState data;
  final int version;

  Map<String, dynamic> toJson() => <String, dynamic>{
        'updatedAt': updatedAt.toUtc().toIso8601String(),
        'version': version,
        'data': data.toJson(),
      };

  factory VaultSnapshotEnvelope.fromJson(Map<String, dynamic> json) {
    final rawUpdated = json['updatedAt'] as String?;
    final parsedUpdated = rawUpdated != null
        ? DateTime.tryParse(rawUpdated)?.toUtc()
        : null;
    final rawData = json['data'];
    if (rawData is! Map<String, dynamic>) {
      throw const FormatException(
        'В ответе сервера отсутствует объект данных снимка (data)',
      );
    }
    return VaultSnapshotEnvelope(
      updatedAt: parsedUpdated ?? DateTime.now().toUtc(),
      version: (json['version'] as num?)?.toInt() ?? 1,
      data: ChampAppState.fromJson(rawData),
    );
  }
}

/// Результат авторизации или регистрации на сервере DigitalOcean.
class RemoteAuthResult {
  const RemoteAuthResult({
    required this.ok,
    required this.message,
    this.config,
  });

  final bool ok;
  final String message;
  final RemoteVaultConfig? config;
}

/// Результат загрузки снимка с сервера (`GET /api/v1/vault`).
class VaultPullResult {
  const VaultPullResult({
    required this.ok,
    required this.exists,
    required this.message,
    this.envelope,
    this.unauthorized = false,
  });

  final bool ok;
  final bool exists;
  final String message;
  final VaultSnapshotEnvelope? envelope;
  final bool unauthorized;
}

/// Результат отправки снимка на сервер (`POST /api/v1/vault`).
class VaultPushResult {
  const VaultPushResult({
    required this.ok,
    required this.message,
    this.updatedAt,
    this.unauthorized = false,
  });

  final bool ok;
  final String message;
  final DateTime? updatedAt;
  final bool unauthorized;
}

/// Клиентский сервис синхронизации CHAMP Finance с собственным FastAPI-сервером на DigitalOcean.
///
/// Поддерживает:
/// - регистрацию (`POST /auth/register`) и вход (`POST /auth/login`) с получением JWT;
/// - загрузку изолированного снимка (`GET /api/v1/vault`) и отправку (`POST /api/v1/vault`);
/// - проверку доступности сервера (`GET /health`).
class RemoteVaultService {
  RemoteVaultService({http.Client? httpClient})
      : _client = httpClient ?? http.Client();

  /// Основной сервер CHAMP Finance на DigitalOcean (SSL + WebAuthn challenge).
  static const String defaultServerUrl = 'https://46-101-145-20.sslip.io';

  final http.Client _client;

  /// Нормализует URL сервера: убирает хвостовой `/` и подставляет `https://` при отсутствии схемы.
  static String normalizeServerUrl(String raw) {
    var cleaned = raw.trim();
    if (cleaned.isEmpty) return '';
    while (cleaned.endsWith('/')) {
      cleaned = cleaned.substring(0, cleaned.length - 1);
    }
    final lower = cleaned.toLowerCase();
    if (!lower.startsWith('http://') && !lower.startsWith('https://')) {
      final isLocal = lower.startsWith('localhost') ||
          lower.startsWith('127.0.0.1') ||
          lower.startsWith('10.') ||
          lower.startsWith('192.168.');
      cleaned = '${isLocal ? 'http' : 'https'}://$cleaned';
    }
    return cleaned;
  }

  /// Проверяет доступность сервера (`GET /health`).
  Future<({bool ok, String message})> checkHealth(
    String rawServerUrl, {
    Duration timeout = const Duration(seconds: 8),
  }) async {
    final baseUrl = normalizeServerUrl(rawServerUrl);
    if (baseUrl.isEmpty) {
      return (ok: false, message: 'Укажите URL сервера DigitalOcean');
    }
    try {
      final uri = Uri.parse('$baseUrl/health');
      final response = await _client.get(uri).timeout(timeout);
      if (response.statusCode == 200) {
        return (ok: true, message: 'Сервер CHAMP Vault доступен');
      }
      return (
        ok: false,
        message: 'Сервер ответил кодом HTTP ${response.statusCode}',
      );
    } catch (_) {
      return (
        ok: false,
        message: 'Не удалось подключиться к серверу. Проверьте URL и HTTPS.',
      );
    }
  }

  /// Регистрирует нового пользователя (`POST /auth/register`) и возвращает JWT-сессию.
  Future<RemoteAuthResult> register({
    required String serverUrl,
    required String username,
    required String password,
    String? inviteCode,
    Duration timeout = const Duration(seconds: 12),
  }) {
    return _authenticate(
      endpoint: '/auth/register',
      serverUrl: serverUrl,
      username: username,
      password: password,
      inviteCode: inviteCode,
      timeout: timeout,
      successMessage: 'Аккаунт создан и подключен к серверу',
    );
  }

  /// Выполняет вход существующего пользователя (`POST /auth/login`) и возвращает JWT-сессию.
  Future<RemoteAuthResult> login({
    required String serverUrl,
    required String username,
    required String password,
    Duration timeout = const Duration(seconds: 12),
  }) {
    return _authenticate(
      endpoint: '/auth/login',
      serverUrl: serverUrl,
      username: username,
      password: password,
      timeout: timeout,
      successMessage: 'Вход выполнен, сервер подключен',
    );
  }

  Future<RemoteAuthResult> _authenticate({
    required String endpoint,
    required String serverUrl,
    required String username,
    required String password,
    String? inviteCode,
    required Duration timeout,
    required String successMessage,
  }) async {
    final baseUrl = normalizeServerUrl(serverUrl);
    final cleanUser = username.trim();
    if (baseUrl.isEmpty) {
      return const RemoteAuthResult(
        ok: false,
        message: 'Укажите URL сервера (например, https://api.yourdomain.com)',
      );
    }
    if (cleanUser.length < 3) {
      return const RemoteAuthResult(
        ok: false,
        message: 'Логин должен содержать минимум 3 символа',
      );
    }
    if (password.length < 6) {
      return const RemoteAuthResult(
        ok: false,
        message: 'Пароль должен содержать минимум 6 символов',
      );
    }

    final cleanInvite = (inviteCode ?? '').trim();

    try {
      final uri = Uri.parse('$baseUrl$endpoint');
      final response = await _client
          .post(
            uri,
            headers: const <String, String>{
              'Content-Type': 'application/json',
            },
            body: jsonEncode(<String, dynamic>{
              'username': cleanUser,
              'password': password,
              if (cleanInvite.isNotEmpty) 'invite_code': cleanInvite,
            }),
          )
          .timeout(timeout);

      final bodyText = utf8.decode(response.bodyBytes, allowMalformed: true);
      final decoded = _tryDecodeMap(bodyText);

      if (response.statusCode == 200 || response.statusCode == 201) {
        final token = (decoded?['access_token'] as String? ?? '').trim();
        final userId = (decoded?['user_id'] as String? ?? '').trim();
        final resolvedUsername =
            (decoded?['username'] as String? ?? cleanUser).trim();
        if (token.isEmpty) {
          return const RemoteAuthResult(
            ok: false,
            message: 'Сервер не вернул JWT-токен',
          );
        }
        return RemoteAuthResult(
          ok: true,
          message: successMessage,
          config: RemoteVaultConfig(
            serverUrl: baseUrl,
            jwtToken: token,
            username: resolvedUsername,
            userId: userId,
          ),
        );
      }

      final serverDetail = _extractErrorDetail(decoded);
      return RemoteAuthResult(
        ok: false,
        message: serverDetail ??
            'Ошибка авторизации (HTTP ${response.statusCode})',
      );
    } catch (_) {
      return const RemoteAuthResult(
        ok: false,
        message: 'Нет связи с сервером DigitalOcean. Проверьте URL и интернет.',
      );
    }
  }

  /// Загружает изолированный снимок пользователя с сервера (`GET /api/v1/vault`).
  Future<VaultPullResult> pullVault(
    RemoteVaultConfig config, {
    Duration timeout = const Duration(seconds: 15),
  }) async {
    if (!config.isConnected) {
      return const VaultPullResult(
        ok: false,
        exists: false,
        message: 'Сервер не подключен',
      );
    }

    try {
      final baseUrl = normalizeServerUrl(config.serverUrl);
      final uri = Uri.parse('$baseUrl/api/v1/vault');
      final response = await _client
          .get(
            uri,
            headers: <String, String>{
              'Authorization': 'Bearer ${config.jwtToken}',
            },
          )
          .timeout(timeout);

      if (response.statusCode == 401) {
        return const VaultPullResult(
          ok: false,
          exists: false,
          unauthorized: true,
          message: 'Сессия JWT истекла. Выполните вход повторно.',
        );
      }

      final bodyText = utf8.decode(response.bodyBytes, allowMalformed: true);
      final decoded = _tryDecodeMap(bodyText);

      if (response.statusCode != 200 || decoded == null) {
        return VaultPullResult(
          ok: false,
          exists: false,
          message: _extractErrorDetail(decoded) ??
              'Ошибка загрузки данных (HTTP ${response.statusCode})',
        );
      }

      final exists = decoded['exists'] == true && decoded['data'] is Map;
      if (!exists) {
        return const VaultPullResult(
          ok: true,
          exists: false,
          message: 'На сервере пока нет снимка данных',
        );
      }

      final envelope = VaultSnapshotEnvelope.fromJson(decoded);
      return VaultPullResult(
        ok: true,
        exists: true,
        envelope: envelope,
        message: 'Данные получены с сервера DigitalOcean',
      );
    } catch (_) {
      return const VaultPullResult(
        ok: false,
        exists: false,
        message: 'Оффлайн-режим: сервер временно недоступен',
      );
    }
  }

  /// Отправляет локальный снимок пользователя на сервер (`POST /api/v1/vault`).
  Future<VaultPushResult> pushVault(
    RemoteVaultConfig config,
    ChampAppState state, {
    DateTime? updatedAt,
    Duration timeout = const Duration(seconds: 15),
  }) async {
    if (!config.isConnected) {
      return const VaultPushResult(
        ok: false,
        message: 'Сервер не подключен',
      );
    }

    final timestamp = (updatedAt ?? DateTime.now()).toUtc();
    final envelope = VaultSnapshotEnvelope(
      updatedAt: timestamp,
      data: state,
    );

    try {
      final baseUrl = normalizeServerUrl(config.serverUrl);
      final uri = Uri.parse('$baseUrl/api/v1/vault');
      final response = await _client
          .post(
            uri,
            headers: <String, String>{
              'Content-Type': 'application/json',
              'Authorization': 'Bearer ${config.jwtToken}',
            },
            body: jsonEncode(envelope.toJson()),
          )
          .timeout(timeout);

      if (response.statusCode == 401) {
        return const VaultPushResult(
          ok: false,
          unauthorized: true,
          message: 'Сессия JWT истекла. Выполните вход повторно.',
        );
      }

      final bodyText = utf8.decode(response.bodyBytes, allowMalformed: true);
      final decoded = _tryDecodeMap(bodyText);

      if (response.statusCode == 200 || response.statusCode == 201) {
        final rawUpdated = decoded?['updatedAt'] as String?;
        final confirmedAt = rawUpdated != null
            ? (DateTime.tryParse(rawUpdated)?.toUtc() ?? timestamp)
            : timestamp;
        return VaultPushResult(
          ok: true,
          updatedAt: confirmedAt,
          message: 'Изменения синхронизированы с сервером',
        );
      }

      return VaultPushResult(
        ok: false,
        message: _extractErrorDetail(decoded) ??
            'Ошибка отправки данных (HTTP ${response.statusCode})',
      );
    } catch (_) {
      return const VaultPushResult(
        ok: false,
        message: 'Нет связи с сервером: данные сохранены локально',
      );
    }
  }

  /// Запрашивает одноразовый криптографический challenge у сервера DigitalOcean
  /// для WebAuthn / Passkey (возвращает `null` в оффлайне без выброса исключений).
  Future<String?> requestPasskeyChallenge({
    String? serverUrl,
    Duration timeout = const Duration(seconds: 4),
  }) async {
    final target = normalizeServerUrl(
      (serverUrl != null && serverUrl.trim().isNotEmpty)
          ? serverUrl
          : defaultServerUrl,
    );
    if (target.isEmpty) return null;
    try {
      final uri = Uri.parse('$target/auth/passkey/challenge');
      final response = await _client
          .post(
            uri,
            headers: const <String, String>{
              'Content-Type': 'application/json',
            },
          )
          .timeout(timeout);
      if (response.statusCode == 200 || response.statusCode == 201) {
        final body = utf8.decode(response.bodyBytes, allowMalformed: true);
        final decoded = _tryDecodeMap(body);
        final challenge = (decoded?['challenge'] as String?)?.trim();
        if (challenge != null && challenge.isNotEmpty) {
          return challenge;
        }
      }
    } catch (_) {
      return null;
    }
    return null;
  }

  /// Регистрирует привязанный WebAuthn credential_id в профиле пользователя на сервере.
  Future<({bool ok, String message})> registerPasskeyOnServer({
    required RemoteVaultConfig config,
    required String credentialId,
    required String rpId,
    String? challenge,
    Duration timeout = const Duration(seconds: 6),
  }) async {
    if (!config.isConnected) {
      return (ok: false, message: 'Локальный режим без облачного профиля');
    }
    try {
      final baseUrl = normalizeServerUrl(config.serverUrl);
      final uri = Uri.parse('$baseUrl/api/v1/passkey/register');
      final response = await _client
          .post(
            uri,
            headers: <String, String>{
              'Content-Type': 'application/json',
              'Authorization': 'Bearer ${config.jwtToken}',
            },
            body: jsonEncode(<String, dynamic>{
              'credential_id': credentialId,
              'rp_id': rpId,
              if (challenge != null && challenge.isNotEmpty)
                'challenge': challenge,
            }),
          )
          .timeout(timeout);
      final body = utf8.decode(response.bodyBytes, allowMalformed: true);
      final decoded = _tryDecodeMap(body);
      if (response.statusCode == 200 || response.statusCode == 201) {
        return (
          ok: true,
          message: (decoded?['message'] as String?) ??
              'Passkey синхронизирован с сервером',
        );
      }
      return (
        ok: false,
        message: _extractErrorDetail(decoded) ??
            'Сервер вернул HTTP ${response.statusCode}',
      );
    } catch (_) {
      return (ok: false, message: 'Нет связи с сервером (ключ сохранён локально)');
    }
  }

  static Map<String, dynamic>? _tryDecodeMap(String body) {
    if (body.trim().isEmpty) return null;
    try {
      final decoded = jsonDecode(body);
      if (decoded is Map<String, dynamic>) return decoded;
    } catch (_) {
      return null;
    }
    return null;
  }

  static String? _extractErrorDetail(Map<String, dynamic>? decoded) {
    if (decoded == null) return null;
    final detail = decoded['detail'];
    if (detail is String && detail.trim().isNotEmpty) {
      return detail.trim();
    }
    return null;
  }

  void dispose() {
    _client.close();
  }
}
