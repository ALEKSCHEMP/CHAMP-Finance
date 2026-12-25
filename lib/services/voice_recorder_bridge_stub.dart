import 'dart:typed_data';

/// Режим активной голосовой записи.
enum VoiceCaptureMode {
  mediaRecorder,
  speechRecognition,
  unsupported,
}

/// Результат запуска записи голоса.
class VoiceStartResult {
  const VoiceStartResult({
    required this.ok,
    this.mode = VoiceCaptureMode.unsupported,
    this.mimeType,
    this.errorCode,
    this.errorMessage,
  });

  final bool ok;
  final VoiceCaptureMode mode;
  final String? mimeType;
  final String? errorCode;
  final String? errorMessage;
}

/// Результат остановки записи голоса: либо бинарное аудио для Gemini 2.5 Flash,
/// либо текстовая расшифровка от браузерного SpeechRecognition.
class VoiceStopResult {
  const VoiceStopResult({
    required this.ok,
    this.audioBytes,
    this.mimeType,
    this.transcript,
    this.errorCode,
    this.errorMessage,
  });

  final bool ok;
  final Uint8List? audioBytes;
  final String? mimeType;
  final String? transcript;
  final String? errorCode;
  final String? errorMessage;

  bool get hasAudio => audioBytes != null && audioBytes!.isNotEmpty;
  bool get hasTranscript =>
      transcript != null && transcript!.trim().isNotEmpty;
}

/// Базовый/stub мост голосовой записи (для VM-тестов и платформ без Web MediaRecorder).
class VoiceRecorderBridge {
  const VoiceRecorderBridge();

  Future<VoiceStartResult> startRecording({
    bool preferSpeechOnly = true,
  }) async {
    return const VoiceStartResult(
      ok: false,
      mode: VoiceCaptureMode.unsupported,
      errorCode: 'UnsupportedPlatform',
      errorMessage:
          'Запись голоса через микрофон доступна в Web / iOS Safari PWA. Введите операцию текстом.',
    );
  }

  /// Возвращает текущий промежуточный текст потокового распознавания речи.
  String getLiveTranscript() => '';

  Future<VoiceStopResult> stopRecording() async {
    return const VoiceStopResult(
      ok: false,
      errorCode: 'NotRecording',
      errorMessage: 'Запись не активна.',
    );
  }

  void cancelRecording() {}
}
