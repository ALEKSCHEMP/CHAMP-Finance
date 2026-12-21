import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:local_auth/local_auth.dart';

import 'champ_state_provider.dart';
import 'webauthn_bridge.dart';

/// Сервис биометрической и PIN-аутентификации CHAMP Finance:
/// - iOS / macOS / Android: `local_auth` (Face ID / Touch ID / системный биометрический датчик);
/// - Safari PWA (iPhone Web): WebAuthn / Passkey + резервный 4-значный PIN-код.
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
  Future<String?> registerWebPasskey(String userLabel) async {
    if (!kIsWeb) return null;
    return _webAuthn.registerPasskey(userLabel);
  }

  /// Запускает системную проверку Face ID / Touch ID / WebAuthn Passkey
  /// с безопасным таймаутом (4 сек.), чтобы iOS PWA не зависал без user-gesture.
  Future<({bool ok, String? errorMessage})> authenticate({
    String? passkeyCredentialId,
    String reason = 'Подтвердите вход в CHAMP Finance',
    Duration timeout = const Duration(seconds: 4),
  }) async {
    if (kIsWeb) {
      final credId = (passkeyCredentialId ?? '').trim();
      if (credId.isEmpty) {
        return (
          ok: false,
          errorMessage: 'Нажмите «Войти с Face ID» или введите PIN-код',
        );
      }
      try {
        final ok = await _webAuthn.authenticatePasskey(credId).timeout(
              timeout,
              onTimeout: () => false,
            );
        return ok
            ? (ok: true, errorMessage: null)
            : (
                ok: false,
                errorMessage:
                    'Коснитесь «C» или кнопки ниже для входа по Face ID / PIN',
              );
      } catch (_) {
        return (
          ok: false,
          errorMessage:
              'Коснитесь «C» или кнопки ниже для входа по Face ID / PIN',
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
                  'Биометрическая проверка не пройдена. Повторите или введите PIN.',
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

  /// Включает или отключает защиту входа при запуске и возврате из фона.
  Future<({bool ok, String message})> setLockEnabled(
    bool enabled, {
    String? pin,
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

    // Если передан 4-значный PIN — сохраняем его хеш.
    if (pin != null && pin.trim().isNotEmpty) {
      if (!BiometricAuthService.isValidPinFormat(pin)) {
        return (ok: false, message: 'PIN-код должен состоять ровно из 4 цифр');
      }
      await storage.saveSecurityPinHash(BiometricAuthService.hashPin(pin));
    }

    final hasPin = storage.loadSecurityPinHash().isNotEmpty;
    final hasPasskey = storage.loadPasskeyCredentialId().isNotEmpty;

    if (kIsWeb && !hasPin && !hasPasskey) {
      return (
        ok: false,
        message: 'Для iPhone PWA сначала задайте 4-значный резервный PIN-код',
      );
    }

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

  /// Регистрирует WebAuthn Passkey (Face ID на iPhone Safari PWA).
  Future<({bool ok, String message})> setupWebPasskey({
    String userLabel = 'CHAMP Finance',
  }) async {
    final authService = ref.read(biometricAuthServiceProvider);
    final storage = ref.read(storageServiceProvider);
    final credId = await authService.registerWebPasskey(userLabel);
    if (credId == null || credId.isEmpty) {
      return (
        ok: false,
        message:
            'Passkey недоступен в этом браузере. Используйте резервный 4-значный PIN.',
      );
    }
    await storage.savePasskeyCredentialId(credId);
    state = state.copyWith(hasPasskey: true, clearError: true);
    return (ok: true, message: 'Face ID / Passkey успешно привязан к PWA');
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
  /// Оборачивает вызов в 4-секундный таймаут и `try/catch`, чтобы на iOS PWA
  /// никогда не возникало зависание на чёрном экране.
  Future<bool> verifyBiometricsOnly({
    Duration timeout = const Duration(seconds: 4),
  }) async {
    if (state.isAuthenticating) return false;
    state = state.copyWith(isAuthenticating: true, clearError: true);

    try {
      final storage = ref.read(storageServiceProvider);
      final authService = ref.read(biometricAuthServiceProvider);
      final res = await authService
          .authenticate(
            passkeyCredentialId: storage.loadPasskeyCredentialId(),
            timeout: timeout,
          )
          .timeout(
            timeout,
            onTimeout: () => (
              ok: false,
              errorMessage:
                  'Коснитесь «C» или кнопки ниже для входа по Face ID / PIN',
            ),
          );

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
        errorMessage: 'Коснитесь «C» или кнопки ниже для входа по Face ID / PIN',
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
  Future<bool> unlockWithBiometrics() async {
    final ok = await verifyBiometricsOnly();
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
