import 'dart:convert';
import 'dart:js_interop';
import 'dart:typed_data';

@JS('champVoiceRecorder')
external _ChampVoiceRecorderJs? get _champVoiceRecorder;

extension type _ChampVoiceRecorderJs(JSObject _) implements JSObject {
  external JSPromise<JSString> startRecording(JSBoolean preferSpeechOnly);
  external JSPromise<JSString> stopRecording();
  external JSString getLiveTranscript();
  external void cancelRecording();
}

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

/// Результат остановки записи голоса: либо текстовая расшифровка от потокового
/// SpeechRecognition (приоритетный быстрый режим), либо сжатое аудио для Gemini (fallback).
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

/// Web-реализация моста голосовой записи (iOS Safari PWA / Chrome / Desktop)
/// через `dart:js_interop` и `window.champVoiceRecorder`.
class VoiceRecorderBridge {
  const VoiceRecorderBridge();

  Future<VoiceStartResult> startRecording({
    bool preferSpeechOnly = true,
  }) async {
    final bridge = _champVoiceRecorder;
    if (bridge == null) {
      return const VoiceStartResult(
        ok: false,
        mode: VoiceCaptureMode.unsupported,
        errorCode: 'BridgeUnavailable',
        errorMessage:
            'Модуль микрофона не загружен. Обновите страницу PWA и повторите попытку.',
      );
    }

    try {
      final raw = await bridge.startRecording(preferSpeechOnly.toJS).toDart;
      final decoded = jsonDecode(raw.toDart);
      if (decoded is! Map<String, dynamic>) {
        return const VoiceStartResult(
          ok: false,
          errorCode: 'InvalidResponse',
          errorMessage: 'Не удалось запустить запись голоса.',
        );
      }
      final ok = decoded['ok'] == true;
      final modeRaw = (decoded['mode'] as String? ?? '').trim();
      final mode = modeRaw == 'media_recorder'
          ? VoiceCaptureMode.mediaRecorder
          : modeRaw == 'speech_recognition'
              ? VoiceCaptureMode.speechRecognition
              : VoiceCaptureMode.unsupported;

      return VoiceStartResult(
        ok: ok,
        mode: mode,
        mimeType: (decoded['mimeType'] as String?)?.trim(),
        errorCode: (decoded['errorCode'] as String?)?.trim(),
        errorMessage: (decoded['errorMessage'] as String?)?.trim(),
      );
    } catch (_) {
      return const VoiceStartResult(
        ok: false,
        errorCode: 'JsError',
        errorMessage:
            'Не удалось получить доступ к микрофону. Проверьте разрешения в Safari.',
      );
    }
  }

  /// Возвращает текущий промежуточный текст потокового распознавания речи в реальном времени.
  String getLiveTranscript() {
    final bridge = _champVoiceRecorder;
    if (bridge == null) return '';
    try {
      return bridge.getLiveTranscript().toDart.trim();
    } catch (_) {
      return '';
    }
  }

  Future<VoiceStopResult> stopRecording() async {
    final bridge = _champVoiceRecorder;
    if (bridge == null) {
      return const VoiceStopResult(
        ok: false,
        errorCode: 'BridgeUnavailable',
        errorMessage: 'Модуль микрофона недоступен.',
      );
    }

    try {
      final raw = await bridge.stopRecording().toDart;
      final decoded = jsonDecode(raw.toDart);
      if (decoded is! Map<String, dynamic>) {
        return const VoiceStopResult(
          ok: false,
          errorCode: 'InvalidResponse',
          errorMessage: 'Не удалось получить результат записи голоса.',
        );
      }
      final ok = decoded['ok'] == true;
      if (!ok) {
        return VoiceStopResult(
          ok: false,
          errorCode: (decoded['errorCode'] as String?)?.trim(),
          errorMessage: (decoded['errorMessage'] as String?)?.trim() ??
              'Не удалось распознать голосовую команду.',
        );
      }

      final mode = (decoded['mode'] as String? ?? '').trim();
      if (mode == 'audio') {
        final b64 = (decoded['audioBase64'] as String? ?? '').trim();
        final bytes = b64.isNotEmpty ? base64Decode(b64) : Uint8List(0);
        return VoiceStopResult(
          ok: bytes.isNotEmpty,
          audioBytes: bytes,
          mimeType: (decoded['mimeType'] as String?)?.trim() ?? 'audio/mp4',
          errorMessage: bytes.isEmpty ? 'Аудиозапись оказалась пустой.' : null,
        );
      }

      final transcript = (decoded['transcript'] as String? ?? '').trim();
      return VoiceStopResult(
        ok: transcript.isNotEmpty,
        transcript: transcript,
        errorMessage: transcript.isEmpty ? 'Речь не распознана.' : null,
      );
    } catch (_) {
      return const VoiceStopResult(
        ok: false,
        errorCode: 'StopError',
        errorMessage: 'Ошибка обработки голосовой записи.',
      );
    }
  }

  void cancelRecording() {
    final bridge = _champVoiceRecorder;
    if (bridge == null) return;
    try {
      bridge.cancelRecording();
    } catch (_) {}
  }
}
