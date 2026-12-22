import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:local_auth/local_auth.dart';

import 'champ_state_provider.dart';
import 'remote_vault_service.dart';
import 'webauthn_bridge.dart';

/// Сервис биометрической и PIN-аутентификации CHAMP Finance:
/// - iOS / macOS / Android: `local_auth` (Face ID / Touch ID / системный биометрический датчик);
/// - Safari PWA (iPhone Web): WebAuthn / Passkey (`navigator.credentials.create/get`) + 4-значный PIN.
class BiometricAuthService {
  BiometricAuthService({
    LocalAuthentication? localAuth,
    WebAuthnBridge? webAuthnBridge,
  })  : _localAuth = localAuth ?? LocalAuthentication(),
        _webAuthn = webAuthnBridge ?? const WebAuthnBridge();

  final LocalAuthentication _localAuth;
  final WebAuthnBridge _webAuthn;

  static const String _pinSalt = 'champ_finance_oled_pin_v1_salt';

  /// Вычисляет необратимый солёный хеш 4-значного PIN-кода (без хранения в открытом виде).
  static String hashPin(String pin) {
    final normalized = pin.trim();
    if (normalized.isEmpty) return '';
    var h1 = 0x811c9dc5;
    var h2 = 0x9e3779b9;
    final seedBytes = utf8.encode('$_pinSalt::$normalized::champ');
    for (var round = 0; round < 2048; round++) {
      for (final b in seedBytes) {
        h1 ^= (b + round) & 0xff;
        h1 = (h1 * 0x01000193) & 0xffffffff;
        h2 ^= ((b << 3) ^ (round * 31)) & 0xff;
        h2 = ((h2 * 0x85ebca6b) ^ (h1 >> 13)) & 0xffffffff;
      }
      h1 ^= (h2 >> 7);
      h2 ^= (h1 << 5) & 0xffffffff;
    }
    return '${h1.toRadixString(16).padLeft(8, '0')}'
        '${h2.toRadixString(16).padLeft(8, '0')}';
  }

  /// Проверяет, что PIN состоит ровно из 4 цифр.
  static bool isValidPinFormat(String pin) {
    return RegExp(r'^\d{4}$').hasMatch(pin.trim());
  }

  /// Проверяет доступность биометрии (Face ID / Touch ID или WebAuthn Passkey на Web).
  Future<bool> isBiometricAvailable() async {
    if (kIsWeb) {
      return _webAuthn.isSupported();
    }
    try {
      final supported = await _localAuth.isDeviceSupported();
      final canCheck = await _localAuth.canCheckBiometrics;
      return supported || canCheck;
    } catch (_) {
      return false;
    }
  }

  /// Регистрирует WebAuthn Passkey (Face ID / Touch ID в Safari PWA на iPhone).
  /// Возвращает структурированный `WebAuthnResult` с `credentialId` или точной ошибкой.
  Future<WebAuthnResult> registerWebPasskey(
    String userLabel, {
    String? challengeBase64Url,
  }) {
    if (!kIsWeb) {
      return Future<WebAuthnResult>.value(
        const WebAuthnResult(
          ok: false,
          errorCode: 'NotWebPlatform',
          errorMessage: 'WebAuthn Passkey используется только в браузере / PWA.',
        ),
      );
    }
    // Вызываем сразу без лишних await, чтобы Safari iOS сохранил user-gesture!
    return _webAuthn.registerPasskey(
      userLabel,
      challengeBase64Url: challengeBase64Url,
    );
  }

  /// Запускает системную проверку Face ID / Touch ID / WebAuthn Passkey.
  Future<({bool ok, String? errorMessage})> authenticate({
    String? passkeyCredentialId,
    String? challengeBase64Url,
    String reason = 'Подтвердите вход в CHAMP Finance',
    Duration timeout = const Duration(seconds: 4),
  }) async {
    if (kIsWeb) {
      final credId = (passkeyCredentialId ?? '').trim();
      if (credId.isEmpty) {
        return (
          ok: false,
          errorMessage:
              'Face ID ещё не привязан к Safari PWA. Включите его в меню или введите PIN.',
        );
      }
      try {
        final res = await _webAuthn
            .authenticatePasskey(
              credId,
              challengeBase64Url: challengeBase64Url,
              timeoutMs: timeout.inMilliseconds,
            )
            .timeout(
              timeout,
              onTimeout: () => const WebAuthnResult(
                ok: false,
                errorCode: 'TimeoutError',
                errorMessage:
                    'Коснитесь «C» для подтверждения Face ID или введите PIN.',
              ),
            );
        return res.ok
            ? (ok: true, errorMessage: null)
            : (
                ok: false,
                errorMessage: res.errorMessage ??
                    'Коснитесь «C» для подтверждения Face ID или введите PIN.',
              );
      } catch (_) {
        return (
          ok: false,
          errorMessage:
              'Коснитесь «C» для подтверждения Face ID или введите PIN.',
        );
      }
    }

    try {
      final ok = await _localAuth
          .authenticate(
            localizedReason: reason,
            options: const AuthenticationOptions(
              biometricOnly: false,
              stickyAuth: true,
            ),
          )
          .timeout(timeout, onTimeout: () => false);
      return ok
          ? (ok: true, errorMessage: null)
          : (
              ok: false,
              errorMessage:
                  'Проверка Face ID отменена. Коснитесь «C» или введите PIN.',
            );
    } catch (_) {
      return (
        ok: false,
        errorMessage:
            'Биометрия временно недоступна на этом устройстве. Используйте PIN.',
      );
    }
  }
}

final biometricAuthServiceProvider = Provider<BiometricAuthService>((ref) {
  return BiometricAuthService();
});

/// Состояние экрана блокировки и настроек защиты входа.
class SecurityLockState {
  const SecurityLockState({
    required this.isEnabled,
    required this.isLocked,
    required this.hasPin,
    required this.hasPasskey,
    this.isAuthenticating = false,
    this.errorMessage,
  });

  final bool isEnabled;
  final bool isLocked;
  final bool hasPin;
  final bool hasPasskey;
  final bool isAuthenticating;
  final String? errorMessage;

  SecurityLockState copyWith({
    bool? isEnabled,
    bool? isLocked,
    bool? hasPin,
    bool? hasPasskey,
    bool? isAuthenticating,
    String? errorMessage,
    bool clearError = false,
  }) {
    return SecurityLockState(
      isEnabled: isEnabled ?? this.isEnabled,
      isLocked: isLocked ?? this.isLocked,
      hasPin: hasPin ?? this.hasPin,
      hasPasskey: hasPasskey ?? this.hasPasskey,
      isAuthenticating: isAuthenticating ?? this.isAuthenticating,
      errorMessage: clearError ? null : (errorMessage ?? this.errorMessage),
    );
  }
}

class SecurityLockNotifier extends Notifier<SecurityLockState> {
  String? _prefetchedChallenge;

  @override
  SecurityLockState build() {
    final storage = ref.read(storageServiceProvider);
    final enabled = storage.loadSecurityLockEnabled();
    final hasPin = storage.loadSecurityPinHash().isNotEmpty;
    final hasPasskey = storage.loadPasskeyCredentialId().isNotEmpty;
    return SecurityLockState(
      isEnabled: enabled,
      isLocked: enabled,
      hasPin: hasPin,
      hasPasskey: hasPasskey,
    );
  }

  /// В фоне предзагружает криптографический challenge с сервера DigitalOcean
  /// (`https://46-101-145-20.sslip.io` или пользовательского URL), чтобы в момент
  /// касания пользователя `navigator.credentials.create/get` вызывался синхронно
  /// без потери user-gesture в Safari iOS PWA.
  Future<void> prefetchPasskeyChallenge() async {
    if (!kIsWeb) return;
    try {
      final vaultService = ref.read(remoteVaultServiceProvider);
      final config = ref.read(vaultSyncStateProvider).config;
      final serverUrl = config.serverUrl.trim().isNotEmpty
          ? config.serverUrl
          : RemoteVaultService.defaultServerUrl;
      final challenge = await vaultService.requestPasskeyChallenge(
        serverUrl: serverUrl,
      );
      if (challenge != null && challenge.isNotEmpty) {
        _prefetchedChallenge = challenge;
      }
    } catch (_) {
      // В оффлайн-режиме WebAuthn-мост использует локальный крипто-challenge
    }
  }

  String? _consumeChallenge() {
    final value = _prefetchedChallenge;
    _prefetchedChallenge = null;
    return value;
  }

  /// Включает или отключает защиту входа при запуске и возврате из фона.
  /// На Web / iOS PWA при включении без привязанного Passkey сразу запускает
  /// реальную регистрацию WebAuthn Passkey (`navigator.credentials.create`).
  Future<({bool ok, String message})> setLockEnabled(
    bool enabled, {
    String? pin,
    String userLabel = 'CHAMP Finance',
  }) async {
    final storage = ref.read(storageServiceProvider);
    final authService = ref.read(biometricAuthServiceProvider);

    if (!enabled) {
      await storage.saveSecurityLockEnabled(false);
      state = state.copyWith(
        isEnabled: false,
        isLocked: false,
        clearError: true,
      );
      return (ok: true, message: 'Блокировка входа отключена');
    }

    // ВАЖНО для Safari iOS PWA: если на Web включают Face ID и Passkey ещё не привязан,
    // запускаем navigator.credentials.create ДО любых await, чтобы не потерять user-gesture!
    if (kIsWeb && storage.loadPasskeyCredentialId().isEmpty) {
      final usedChallenge = _consumeChallenge();
      final regRes = await authService.registerWebPasskey(
        userLabel,
        challengeBase64Url: usedChallenge,
      );

      // Если пользователь передал PIN — сохраним его параллельно как резервный.
      if (pin != null && pin.trim().isNotEmpty) {
        if (!BiometricAuthService.isValidPinFormat(pin)) {
          return (ok: false, message: 'PIN-код должен состоять ровно из 4 цифр');
        }
        await storage.saveSecurityPinHash(BiometricAuthService.hashPin(pin));
      }

      if (regRes.ok &&
          regRes.credentialId != null &&
          regRes.credentialId!.isNotEmpty) {
        await storage.savePasskeyCredentialId(regRes.credentialId!);
        await storage.saveSecurityLockEnabled(true);
        final hasPin = storage.loadSecurityPinHash().isNotEmpty;
        state = state.copyWith(
          isEnabled: true,
          isLocked: false,
          hasPin: hasPin,
          hasPasskey: true,
          clearError: true,
        );
        unawaited(_syncPasskeyToServer(
          credentialId: regRes.credentialId!,
          rpId: regRes.rpId ?? 'alekschemp.github.io',
          challenge: usedChallenge,
        ));
        unawaited(prefetchPasskeyChallenge());
        final domainHint =
            (regRes.rpId != null && regRes.rpId!.isNotEmpty)
                ? ' (${regRes.rpId})'
                : '';
        return (
          ok: true,
          message: 'Face ID / Passkey успешно активирован$domainHint',
        );
      }

      // Если Passkey отклонён или недоступен — сообщаем точную причину ошибки.
      unawaited(prefetchPasskeyChallenge());
      final exactReason = regRes.errorMessage ??
          'Не удалось привязать Face ID / Passkey в Safari PWA.';
      return (ok: false, message: exactReason);
    }

    // Если передан 4-значный PIN — сохраняем его хеш.
    if (pin != null && pin.trim().isNotEmpty) {
      if (!BiometricAuthService.isValidPinFormat(pin)) {
        return (ok: false, message: 'PIN-код должен состоять ровно из 4 цифр');
      }
      await storage.saveSecurityPinHash(BiometricAuthService.hashPin(pin));
    }

    final hasPin = storage.loadSecurityPinHash().isNotEmpty;
    final hasPasskey = storage.loadPasskeyCredentialId().isNotEmpty;

    // На нативных платформах проверяем доступность биометрии или наличие PIN.
    if (!kIsWeb) {
      final bioAvailable = await authService.isBiometricAvailable();
      if (!bioAvailable && !hasPin) {
        return (
          ok: false,
          message:
              'Биометрия не настроена на устройстве. Задайте 4-значный PIN-код.',
        );
      }
    }

    await storage.saveSecurityLockEnabled(true);
    state = state.copyWith(
      isEnabled: true,
      isLocked: false,
      hasPin: hasPin,
      hasPasskey: hasPasskey,
      clearError: true,
    );
    return (ok: true, message: 'Защита входа Face ID / PIN активирована');
  }

  /// Сохраняет новый 4-значный резервный PIN-код.
  Future<({bool ok, String message})> setBackupPin(String pin) async {
    if (!BiometricAuthService.isValidPinFormat(pin)) {
      return (ok: false, message: 'Введите ровно 4 цифры для PIN-кода');
    }
    final storage = ref.read(storageServiceProvider);
    await storage.saveSecurityPinHash(BiometricAuthService.hashPin(pin));
    state = state.copyWith(hasPin: true, clearError: true);
    return (ok: true, message: 'Резервный 4-значный PIN-код сохранён');
  }

  /// Регистрирует или перепривязывает WebAuthn Passkey (Face ID на iPhone Safari PWA)
  /// и синхронизирует привязку с сервером DigitalOcean.
  Future<({bool ok, String message})> setupWebPasskey({
    String userLabel = 'CHAMP Finance',
    bool enableLockOnSuccess = true,
  }) async {
    final authService = ref.read(biometricAuthServiceProvider);
    final storage = ref.read(storageServiceProvider);
    final usedChallenge = _consumeChallenge();

    // Вызываем сразу без предварительных сетевых await, чтобы Safari сохранил user-gesture.
    final regRes = await authService.registerWebPasskey(
      userLabel,
      challengeBase64Url: usedChallenge,
    );

    unawaited(prefetchPasskeyChallenge());

    if (!regRes.ok ||
        regRes.credentialId == null ||
        regRes.credentialId!.isEmpty) {
      return (
        ok: false,
        message: regRes.errorMessage ??
            'Не удалось привязать Face ID / Passkey. Проверьте HTTPS-домен или используйте PIN.',
      );
    }

    await storage.savePasskeyCredentialId(regRes.credentialId!);
    if (enableLockOnSuccess) {
      await storage.saveSecurityLockEnabled(true);
    }
    state = state.copyWith(
      hasPasskey: true,
      isEnabled: enableLockOnSuccess ? true : state.isEnabled,
      isLocked: false,
      clearError: true,
    );

    final syncResult = await _syncPasskeyToServer(
      credentialId: regRes.credentialId!,
      rpId: regRes.rpId ?? 'alekschemp.github.io',
      challenge: usedChallenge,
    );

    final domainText =
        (regRes.rpId != null && regRes.rpId!.isNotEmpty)
            ? ' • ${regRes.rpId}'
            : '';
    if (syncResult.ok) {
      return (
        ok: true,
        message: 'Face ID / Passkey привязан$domainText и синхронизирован с сервером',
      );
    }
    return (
      ok: true,
      message: 'Face ID / Passkey успешно привязан к PWA$domainText',
    );
  }

  Future<({bool ok, String message})> _syncPasskeyToServer({
    required String credentialId,
    required String rpId,
    String? challenge,
  }) async {
    try {
      final config = ref.read(vaultSyncStateProvider).config;
      if (!config.isConnected) {
        return (ok: false, message: 'Локальный режим');
      }
      final vaultService = ref.read(remoteVaultServiceProvider);
      return await vaultService.registerPasskeyOnServer(
        config: config,
        credentialId: credentialId,
        rpId: rpId,
        challenge: challenge,
      );
    } catch (_) {
      return (ok: false, message: 'Нет связи с сервером');
    }
  }

  /// Блокирует экран (например, при возврате приложения из фона).
  void lockIfEnabled() {
    if (!state.isEnabled || state.isAuthenticating) return;
    if (!state.isLocked) {
      state = state.copyWith(isLocked: true, clearError: true);
    }
  }

  /// Принудительно блокирует экран для проверки пользователем.
  void lockNow() {
    if (!state.isEnabled) return;
    state = state.copyWith(isLocked: true, clearError: true);
  }

  /// Выполняет проверку Face ID / Touch ID / WebAuthn Passkey без мгновенного
  /// снятия `isLocked`, чтобы экран блокировки успел проиграть анимацию `C -> CHAMP FINANCE`.
  /// - При `userInitiated: true` (тап по `C`) даёт 25 секунд для прохождения системного Face ID.
  /// - При `userInitiated: false` (авто-триггер) ограничивает ожидание 4 секундами.
  Future<bool> verifyBiometricsOnly({
    bool userInitiated = false,
    Duration? timeout,
  }) async {
    if (state.isAuthenticating) return false;
    final effectiveTimeout = timeout ??
        (userInitiated
            ? const Duration(seconds: 25)
            : const Duration(seconds: 4));

    state = state.copyWith(isAuthenticating: true, clearError: true);

    try {
      final storage = ref.read(storageServiceProvider);
      final authService = ref.read(biometricAuthServiceProvider);
      final usedChallenge = _consumeChallenge();
      final res = await authService
          .authenticate(
            passkeyCredentialId: storage.loadPasskeyCredentialId(),
            challengeBase64Url: usedChallenge,
            timeout: effectiveTimeout,
          )
          .timeout(
            effectiveTimeout,
            onTimeout: () => (
              ok: false,
              errorMessage:
                  'Коснитесь «C» для подтверждения Face ID или введите PIN.',
            ),
          );

      unawaited(prefetchPasskeyChallenge());

      if (res.ok) {
        state = state.copyWith(
          isAuthenticating: false,
          clearError: true,
        );
        return true;
      }

      state = state.copyWith(
        isAuthenticating: false,
        errorMessage: res.errorMessage,
      );
      return false;
    } catch (_) {
      state = state.copyWith(
        isAuthenticating: false,
        errorMessage: 'Коснитесь «C» для подтверждения Face ID или введите PIN.',
      );
      return false;
    }
  }

  /// Проверяет введённый 4-значный PIN-код без мгновенного снятия `isLocked`
  /// (для запуска кинетической анимации разблокировки перед показом дашборда).
  bool verifyPinOnly(String pin) {
    final storage = ref.read(storageServiceProvider);
    final expectedHash = storage.loadSecurityPinHash();
    if (expectedHash.isEmpty) {
      state = state.copyWith(
        errorMessage: 'Резервный PIN-код не задан',
      );
      return false;
    }
    final actualHash = BiometricAuthService.hashPin(pin);
    if (actualHash == expectedHash) {
      state = state.copyWith(clearError: true);
      return true;
    }
    state = state.copyWith(errorMessage: 'Неверный PIN-код. Попробуйте снова.');
    return false;
  }

  /// Завершает разблокировку после окончания анимации растворения экрана блокировки.
  void completeUnlock() {
    state = state.copyWith(
      isLocked: false,
      isAuthenticating: false,
      clearError: true,
    );
  }

  /// Пытается разблокировать приложение через Face ID / Touch ID / WebAuthn Passkey.
  Future<bool> unlockWithBiometrics({bool userInitiated = true}) async {
    final ok = await verifyBiometricsOnly(userInitiated: userInitiated);
    if (ok) {
      completeUnlock();
    }
    return ok;
  }

  /// Проверяет введённый 4-значный PIN-код и разблокирует приложение при совпадении.
  bool unlockWithPin(String pin) {
    final ok = verifyPinOnly(pin);
    if (ok) {
      completeUnlock();
    }
    return ok;
  }
}

final securityLockProvider =
    NotifierProvider<SecurityLockNotifier, SecurityLockState>(
  SecurityLockNotifier.new,
);
