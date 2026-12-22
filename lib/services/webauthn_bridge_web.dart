import 'dart:convert';
import 'dart:js_interop';

@JS('champWebAuthn')
external _ChampWebAuthnJs? get _champWebAuthn;

extension type _ChampWebAuthnJs(JSObject _) implements JSObject {
  external JSPromise<JSBoolean> isSupported();
  external JSPromise<JSString> registerPasskey(
    JSString userLabel,
    JSString challengeBase64Url,
  );
  external JSPromise<JSString> authenticatePasskey(
    JSString credentialId,
    JSString challengeBase64Url,
    JSNumber timeoutMs,
  );
}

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

  WebAuthnResult _parseJsonResult(String raw, String fallbackError) {
    final trimmed = raw.trim();
    if (trimmed.isEmpty) {
      return WebAuthnResult(
        ok: false,
        errorCode: 'EmptyResponse',
        errorMessage: fallbackError,
      );
    }
    try {
      final decoded = jsonDecode(trimmed);
      if (decoded is Map<String, dynamic>) {
        final ok = decoded['ok'] == true;
        final credId = (decoded['credentialId'] as String?)?.trim();
        final rpId = (decoded['rpId'] as String?)?.trim();
        final errCode = (decoded['errorCode'] as String?)?.trim();
        final errMsg = (decoded['errorMessage'] as String?)?.trim();
        return WebAuthnResult(
          ok: ok,
          credentialId: (credId != null && credId.isNotEmpty) ? credId : null,
          rpId: (rpId != null && rpId.isNotEmpty) ? rpId : null,
          errorCode: errCode,
          errorMessage: (errMsg != null && errMsg.isNotEmpty)
              ? errMsg
              : (ok ? null : fallbackError),
        );
      }
    } catch (_) {
      // Обратная совместимость со старым форматом, возвращавшим голый credentialId
      return WebAuthnResult(ok: true, credentialId: trimmed);
    }
    return WebAuthnResult(
      ok: false,
      errorCode: 'ParseError',
      errorMessage: fallbackError,
    );
  }

  Future<WebAuthnResult> registerPasskey(
    String userLabel, {
    String? challengeBase64Url,
  }) async {
    final bridge = _champWebAuthn;
    if (bridge == null) {
      return const WebAuthnResult(
        ok: false,
        errorCode: 'BridgeUnavailable',
        errorMessage:
            'Мост WebAuthn не загружен. Обновите страницу PWA и повторите привязку Face ID.',
      );
    }
    try {
      final raw = await bridge
          .registerPasskey(
            userLabel.toJS,
            (challengeBase64Url ?? '').toJS,
          )
          .toDart;
      return _parseJsonResult(
        raw.toDart,
        'Не удалось привязать Face ID / Passkey в Safari.',
      );
    } catch (e) {
      return WebAuthnResult(
        ok: false,
        errorCode: 'JsInteropError',
        errorMessage: 'Ошибка вызова Face ID / Passkey: $e',
      );
    }
  }

  Future<WebAuthnResult> authenticatePasskey(
    String credentialId, {
    String? challengeBase64Url,
    int timeoutMs = 20000,
  }) async {
    final bridge = _champWebAuthn;
    if (bridge == null) {
      return const WebAuthnResult(
        ok: false,
        errorCode: 'BridgeUnavailable',
        errorMessage: 'Мост WebAuthn не загружен. Используйте PIN-код.',
      );
    }
    final cleanId = credentialId.trim();
    if (cleanId.isEmpty) {
      return const WebAuthnResult(
        ok: false,
        errorCode: 'NoCredential',
        errorMessage:
            'Face ID ещё не привязан. Включите Face ID в меню или введите PIN.',
      );
    }
    try {
      final raw = await bridge
          .authenticatePasskey(
            cleanId.toJS,
            (challengeBase64Url ?? '').toJS,
            timeoutMs.toJS,
          )
          .toDart;
      return _parseJsonResult(
        raw.toDart,
        'Коснитесь «C» для подтверждения Face ID или введите PIN.',
      );
    } catch (_) {
      return const WebAuthnResult(
        ok: false,
        errorCode: 'JsInteropError',
        errorMessage: 'Коснитесь «C» для подтверждения Face ID или введите PIN.',
      );
    }
  }
}
