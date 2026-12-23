import 'dart:convert';
import 'dart:js_interop';
import 'dart:typed_data';

@JS('champImageNormalizer')
external _ChampImageNormalizerJs? get _champImageNormalizer;

extension type _ChampImageNormalizerJs(JSObject _) implements JSObject {
  external JSPromise<JSString> normalizeToJpegBase64(
    JSString base64Input,
    JSString mimeType,
    JSNumber maxSide,
    JSNumber quality,
  );
}

/// Результат нормализации изображения перед отправкой в Gemini Vision.
class NormalizedImage {
  const NormalizedImage({
    required this.bytes,
    required this.mimeType,
    this.converted = false,
  });

  final Uint8List bytes;
  final String mimeType;
  final bool converted;
}

/// Web-реализация нормализации изображений через HTML5 `<canvas>` (`window.champImageNormalizer`).
///
/// Принудительно перекодирует любые скриншоты iPhone (`HEIC`, тяжёлый `PNG 1290×2796`,
/// `WEBP`, `JPEG`) в чистый валидный `image/jpeg` с ограничением максимальной стороны
/// (`maxSide = 1600 px`) и качеством `0.88`, устраняя ошибки `HTTP 400` в Gemini Vision.
class ImageNormalizerBridge {
  const ImageNormalizerBridge();

  static String detectMimeTypeFromBytes(
    Uint8List bytes, {
    String fallback = 'image/jpeg',
  }) {
    if (bytes.length >= 3 &&
        bytes[0] == 0xFF &&
        bytes[1] == 0xD8 &&
        bytes[2] == 0xFF) {
      return 'image/jpeg';
    }
    if (bytes.length >= 8 &&
        bytes[0] == 0x89 &&
        bytes[1] == 0x50 &&
        bytes[2] == 0x4E &&
        bytes[3] == 0x47) {
      return 'image/png';
    }
    if (bytes.length >= 12 &&
        bytes[0] == 0x52 &&
        bytes[1] == 0x49 &&
        bytes[2] == 0x46 &&
        bytes[3] == 0x46 &&
        bytes[8] == 0x57 &&
        bytes[9] == 0x45 &&
        bytes[10] == 0x42 &&
        bytes[11] == 0x50) {
      return 'image/webp';
    }
    final normalized = fallback.trim().toLowerCase();
    if (normalized == 'image/jpeg' ||
        normalized == 'image/png' ||
        normalized == 'image/webp') {
      return normalized;
    }
    return 'image/jpeg';
  }

  Future<NormalizedImage> normalizeToJpeg(
    Uint8List bytes,
    String mimeType, {
    int maxSide = 1600,
    double quality = 0.88,
  }) async {
    final fallbackMime = detectMimeTypeFromBytes(bytes, fallback: mimeType);
    final bridge = _champImageNormalizer;
    if (bridge == null || bytes.isEmpty) {
      return NormalizedImage(
        bytes: bytes,
        mimeType: fallbackMime,
        converted: false,
      );
    }

    try {
      final rawResult = await bridge
          .normalizeToJpegBase64(
            base64Encode(bytes).toJS,
            mimeType.toJS,
            maxSide.toJS,
            quality.toJS,
          )
          .toDart;
      final decoded = jsonDecode(rawResult.toDart);
      if (decoded is Map<String, dynamic> && decoded['ok'] == true) {
        final b64 = (decoded['base64'] as String? ?? '').trim();
        if (b64.isNotEmpty) {
          final jpegBytes = base64Decode(b64);
          if (jpegBytes.isNotEmpty) {
            return NormalizedImage(
              bytes: jpegBytes,
              mimeType: 'image/jpeg',
              converted: true,
            );
          }
        }
      }
    } catch (_) {
      // Безопасный fallback на исходные байты с корректным MIME-типом по magic bytes.
    }

    return NormalizedImage(
      bytes: bytes,
      mimeType: fallbackMime,
      converted: false,
    );
  }
}
