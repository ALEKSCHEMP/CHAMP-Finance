import 'dart:js_interop';

@JS('champWebAuthn')
external _ChampWebAuthnJs? get _champWebAuthn;

extension type _ChampWebAuthnJs(JSObject _) implements JSObject {
  external JSPromise<JSBoolean> isSupported();
  external JSPromise<JSString> registerPasskey(JSString userLabel);
  external JSPromise<JSBoolean> authenticatePasskey(JSString credentialId);
}

/// Web-реализация моста WebAuthn / Passkey (Safari Face ID / Touch ID на iPhone PWA).
class WebAuthnBridge {
  const WebAuthnBridge();

  Future<bool> isSupported() async {
    final bridge = _champWebAuthn;
    if (bridge == null) return false;
    try {
      final supported = await bridge.isSupported().toDart;
      return supported.toDart;
    } catch (_) {
      return false;
    }
  }

  Future<String?> registerPasskey(String userLabel) async {
    final bridge = _champWebAuthn;
    if (bridge == null) return null;
    try {
      final raw = await bridge.registerPasskey(userLabel.toJS).toDart;
      final id = raw.toDart.trim();
      return id.isEmpty ? null : id;
    } catch (_) {
      return null;
    }
  }

  Future<bool> authenticatePasskey(String credentialId) async {
    final bridge = _champWebAuthn;
    if (bridge == null || credentialId.trim().isEmpty) return false;
    try {
      final ok =
          await bridge.authenticatePasskey(credentialId.trim().toJS).toDart;
      return ok.toDart;
    } catch (_) {
      return false;
    }
  }
}
