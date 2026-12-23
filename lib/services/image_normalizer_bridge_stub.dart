import 'dart:typed_data';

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

/// Базовый/stub мост нормализации изображений (для VM-тестов и нативных платформ).
///
/// Определяет реальный MIME-тип по сигнатуре (magic bytes), чтобы избежать
/// передачи некорректного `application/octet-stream` или ошибочного заголовка.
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
    return NormalizedImage(
      bytes: bytes,
      mimeType: detectMimeTypeFromBytes(bytes, fallback: mimeType),
      converted: false,
    );
  }
}
