/// Заглушка WebAuthn для нативных платформ (iOS, macOS, Android) и VM-тестов.
class WebAuthnBridge {
  const WebAuthnBridge();

  Future<bool> isSupported() async => false;

  Future<String?> registerPasskey(String userLabel) async => null;

  Future<bool> authenticatePasskey(String credentialId) async => false;
}
