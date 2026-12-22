/// Структурированный результат вызова WebAuthn / Passkey (Safari iOS PWA).
class WebAuthnResult {
  const WebAuthnResult({
    required this.ok,
    this.credentialId,
    this.rpId,
    this.errorCode,
    this.errorMessage,
  });

  final bool ok;
  final String? credentialId;
  final String? rpId;
  final String? errorCode;
  final String? errorMessage;
}

/// Заглушка WebAuthn для нативных платформ (iOS, macOS, Android) и VM-тестов.
class WebAuthnBridge {
  const WebAuthnBridge();

  Future<bool> isSupported() async => false;

  Future<WebAuthnResult> registerPasskey(
    String userLabel, {
    String? challengeBase64Url,
  }) async {
    return const WebAuthnResult(
      ok: false,
      errorCode: 'NotSupportedError',
      errorMessage: 'WebAuthn Passkey доступен только в Safari / Web PWA.',
    );
  }

  Future<WebAuthnResult> authenticatePasskey(
    String credentialId, {
    String? challengeBase64Url,
    int timeoutMs = 20000,
  }) async {
    return const WebAuthnResult(
      ok: false,
      errorCode: 'NotSupportedError',
      errorMessage: 'WebAuthn Passkey доступен только в Safari / Web PWA.',
    );
  }
}
