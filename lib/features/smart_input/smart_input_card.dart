import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/theme/champ_theme.dart';
import '../../core/theme/champ_widgets.dart';
import '../../services/champ_state_provider.dart';
import '../../services/gemini_ai_service.dart';
import '../../services/voice_recorder_bridge.dart';
import 'receipt_scanner_dialog.dart';

/// Карточка CHAMP AI Smart Input с поддержкой:
/// - Gemini 2.5 Flash (текстовые мульти-транзакции и прямой разбор голоса);
/// - двухступенчатого голосового ввода (MediaRecorder -> Gemini Audio, fallback SpeechRecognition);
/// - бесшовного локального fallback, настройки API-ключа и сканера чеков Vision OCR.
class SmartInputCard extends ConsumerStatefulWidget {
  const SmartInputCard({
    super.key,
    required this.onNotify,
    required this.onOpenAiSettings,
  });

  final ValueChanged<String> onNotify;
  final VoidCallback onOpenAiSettings;

  @override
  ConsumerState<SmartInputCard> createState() => _SmartInputCardState();
}

class _SmartInputCardState extends ConsumerState<SmartInputCard>
    with SingleTickerProviderStateMixin {
  final TextEditingController _controller = TextEditingController();
  late final AnimationController _recordPulseController;

  bool _isParsing = false;
  bool _isRecording = false;
  VoiceCaptureMode _captureMode = VoiceCaptureMode.unsupported;
  int _recordingSeconds = 0;
  Timer? _recordingTimer;

  static const List<({String label, String prompt})> _presets =
      <({String label, String prompt})>[
    (
      label: '«Кофе 125 грн с моно черной»',
      prompt: 'Кофе 125 грн с моно черной',
    ),
    (
      label: '«Такси 210 грн приват выплат»',
      prompt: 'Такси 210 грн с карты для выплат приват',
    ),
    (
      label: '«Зарплата 1200 USDT на WhiteBIT»',
      prompt: 'Зарплата 1200 USDT на WhiteBIT',
    ),
    (
      label: '«Кофе 125 грн моно; Продукты 640 грн приват»',
      prompt: 'Кофе 125 грн с моно черной; Продукты 640 грн приват',
    ),
  ];

  @override
  void initState() {
    super.initState();
    _recordPulseController = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 850),
    );
  }

  @override
  void dispose() {
    _recordingTimer?.cancel();
    if (_isRecording) {
      ref.read(voiceRecorderBridgeProvider).cancelRecording();
    }
    _recordPulseController.dispose();
    _controller.dispose();
    super.dispose();
  }

  String _formatRecordingTimer(int totalSeconds) {
    final mins = totalSeconds ~/ 60;
    final secs = (totalSeconds % 60).toString().padLeft(2, '0');
    return '$mins:$secs';
  }

  void _stopLocalRecordingUi() {
    _recordingTimer?.cancel();
    _recordingTimer = null;
    _recordPulseController.stop();
    _recordPulseController.value = 0.0;
    if (mounted) {
      setState(() {
        _isRecording = false;
        _recordingSeconds = 0;
        _captureMode = VoiceCaptureMode.unsupported;
      });
    }
  }

  Future<void> _startVoiceRecording() async {
    if (_isParsing || _isRecording) return;

    final hasGeminiKey = ref.read(geminiApiKeyProvider).isNotEmpty;
    final recorder = ref.read(voiceRecorderBridgeProvider);

    // Если ключ Gemini задан — используем основной режим MediaRecorder (прямой аудио-разбор);
    // если ключа нет — сразу запускаем браузерное SpeechRecognition с локальным AI-парсером.
    final startRes = await recorder.startRecording(
      preferSpeechOnly: !hasGeminiKey,
    );

    if (!mounted) return;

    if (!startRes.ok) {
      widget.onNotify(
        startRes.errorMessage ??
            'Не удалось запустить микрофон. Проверьте разрешения браузера.',
      );
      return;
    }

    setState(() {
      _isRecording = true;
      _recordingSeconds = 0;
      _captureMode = startRes.mode;
    });
    _recordPulseController.repeat(reverse: true);
    _recordingTimer?.cancel();
    _recordingTimer = Timer.periodic(const Duration(seconds: 1), (_) {
      if (!mounted || !_isRecording) return;
      setState(() => _recordingSeconds++);
    });
  }

  void _cancelVoiceRecording() {
    if (!_isRecording) return;
    ref.read(voiceRecorderBridgeProvider).cancelRecording();
    _stopLocalRecordingUi();
    widget.onNotify('Голосовая запись отменена');
  }

  Future<void> _finishVoiceRecording() async {
    if (!_isRecording || _isParsing) return;

    final recorder = ref.read(voiceRecorderBridgeProvider);
    _stopLocalRecordingUi();

    setState(() => _isParsing = true);
    try {
      final stopRes = await recorder.stopRecording();
      if (!mounted) return;

      if (!stopRes.ok) {
        widget.onNotify(
          stopRes.errorMessage ??
              'Не удалось записать голосовую команду. Попробуйте снова.',
        );
        return;
      }

      // 1. Основной режим: бинарное аудио -> прямой AI-разбор через gemini-2.5-flash.
      if (stopRes.hasAudio) {
        final appState = ref.read(champStateProvider);
        final gemini = ref.read(geminiAiServiceProvider);
        final result = await gemini.parseVoiceAudio(
          stopRes.audioBytes!,
          stopRes.mimeType ?? 'audio/mp4',
          appState.accounts,
          categoryTree: appState.expenseCategories,
        );

        if (!mounted) return;

        final transcript = result.transcript?.trim() ?? '';
        if (transcript.isNotEmpty) {
          _controller.text = transcript;
        }

        if (result.isEmpty) {
          widget.onNotify(
            result.fallbackReason ??
                'AI не распознал сумму в голосовой команде. Попробуйте ещё раз.',
          );
          return;
        }

        _applyParsedTransactions(
          result.transactions,
          engineLabel: result.usedGemini ? 'Gemini Voice' : 'Голосовой AI',
        );
        return;
      }

      // 2. Резервный режим: SpeechRecognition -> подстановка текста и AI-парсинг.
      if (stopRes.hasTranscript) {
        final recognized = stopRes.transcript!.trim();
        _controller.text = recognized;
        setState(() => _isParsing = false);
        await _submitText(recognized);
        return;
      }

      widget.onNotify('Речь не распознана. Попробуйте говорить чуть чётче.');
    } finally {
      if (mounted) {
        setState(() => _isParsing = false);
      }
    }
  }

  void _applyParsedTransactions(
    List<GeminiParsedTransaction> items, {
    required String engineLabel,
  }) {
    final notifier = ref.read(champStateProvider.notifier);
    final messages = <String>[];
    var hasGoalSuggestion = false;

    for (final tx in items) {
      final feedback = notifier.addTransaction(
        type: tx.type,
        accountId: tx.accountId,
        toAccountId: tx.toAccountId,
        amount: tx.amount,
        category: tx.category,
        subCategory: tx.subCategory,
        description: tx.description,
        date: tx.date,
      );
      if (feedback != null) {
        messages.add(feedback.primaryMessage);
        if (feedback.hasPendingGoalSuggestion) {
          hasGoalSuggestion = true;
        }
      }
    }

    if (messages.isEmpty) return;

    final goalHint = hasGoalSuggestion ? ' • Доступно отложение по целям' : '';
    if (messages.length == 1) {
      final first = items.first;
      final catLabel =
          (first.subCategory != null && first.subCategory!.isNotEmpty)
              ? '${first.category} • ${first.subCategory}'
              : first.category;
      widget.onNotify(
        '$engineLabel: ${messages.first} ($catLabel)$goalHint',
      );
    } else {
      widget.onNotify(
        '$engineLabel: добавлено операций (${messages.length})$goalHint',
      );
    }
  }

  Future<void> _submitText(String raw) async {
    final text = raw.trim();
    if (text.isEmpty || _isParsing) return;

    setState(() => _isParsing = true);
    try {
      final appState = ref.read(champStateProvider);
      final gemini = ref.read(geminiAiServiceProvider);
      final result = await gemini.parseNaturalLanguageTransactions(
        text,
        appState.accounts,
        categoryTree: appState.expenseCategories,
      );

      if (!mounted) return;

      if (result.isEmpty) {
        widget.onNotify('AI: Не удалось распознать сумму. Укажите число.');
        return;
      }

      _controller.clear();
      _applyParsedTransactions(
        result.transactions,
        engineLabel: result.usedGemini ? 'Gemini AI' : 'Локальный AI',
      );
    } finally {
      if (mounted) {
        setState(() => _isParsing = false);
      }
    }
  }

  Future<void> _handleScanReceipt() async {
    final scanResult = await ReceiptScannerDialog.show(
      context,
      onOpenAiSettings: widget.onOpenAiSettings,
    );
    if (scanResult == null || !mounted || !scanResult.hasChanges) {
      return;
    }

    final notifier = ref.read(champStateProvider.notifier);
    var added = 0;
    if (scanResult.transactions.isNotEmpty) {
      added = notifier.addBatchTransactions(
        scanResult.transactions,
        overrideAccountId: scanResult.selectedAccountId,
      );
    }

    // Применяем все сгруппированные снимки балансов («Залишок» / «Баланс» по каждой карте)
    // после записи операций, чтобы итоговые остатки кошельков точно совпадали со скринами.
    final balanceSnaps = scanResult.effectiveBalanceSnapshots;
    for (final snap in balanceSnaps) {
      notifier.setAccountBalance(
        accountId: snap.balanceAccountId,
        balance: snap.detectedBalance,
      );
    }

    final prefix =
        scanResult.usedGeminiVision ? 'Gemini Vision' : 'Скан документа';
    if (added > 0 && balanceSnaps.isNotEmpty) {
      final balanceText = balanceSnaps.length == 1
          ? 'обновлён баланс счёта'
          : 'обновлено балансов (${balanceSnaps.length})';
      widget.onNotify(
        '$prefix: добавлено операций ($added) и $balanceText',
      );
    } else if (balanceSnaps.isNotEmpty) {
      widget.onNotify('$prefix: ${scanResult.statusMessage}');
    } else if (added > 0) {
      widget.onNotify(
        '$prefix: добавлено операций ($added) • ${scanResult.documentKind.label}',
      );
    }
  }

  Widget _buildMicButton(ChampColors c) {
    return Tooltip(
      message: 'Голосовой AI-ввод',
      child: SizedBox(
        width: 44,
        height: 44,
        child: Material(
          key: const ValueKey<String>('smart_input_mic_button'),
          color: c.bgPrimary,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(8),
            side: BorderSide(color: c.border),
          ),
          child: InkWell(
            onTap: _isParsing ? null : _startVoiceRecording,
            borderRadius: BorderRadius.circular(8),
            child: Center(
              child: Icon(
                Icons.mic_none_rounded,
                size: 20,
                color: _isParsing ? c.textSecondary : c.textPrimary,
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildRecordingBar(ChampColors c) {
    final modeHint = _captureMode == VoiceCaptureMode.mediaRecorder
        ? 'Голос → Gemini AI'
        : 'Распознавание речи';

    final statusRow = Row(
      children: <Widget>[
        // Пульсирующий монохромный индикатор записи
        AnimatedBuilder(
          animation: _recordPulseController,
          builder: (context, _) {
            final scale = 0.85 + 0.30 * _recordPulseController.value;
            final opacity = 0.45 + 0.55 * _recordPulseController.value;
            return Transform.scale(
              scale: scale,
              child: Container(
                width: 10,
                height: 10,
                decoration: BoxDecoration(
                  color: c.textPrimary.withOpacity(opacity),
                  shape: BoxShape.circle,
                ),
              ),
            );
          },
        ),
        const SizedBox(width: 10),
        Text(
          _formatRecordingTimer(_recordingSeconds),
          key: const ValueKey<String>('smart_input_recording_timer'),
          style: ChampTypography.mono(
            fontSize: 13,
            fontWeight: FontWeight.w700,
            color: c.textPrimary,
          ),
        ),
        const SizedBox(width: 10),
        Expanded(
          child: Text(
            modeHint,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: ChampTypography.mono(
              fontSize: 11,
              color: c.textSecondary,
            ),
          ),
        ),
      ],
    );

    final cancelButton = ChampOutlineButton(
      onPressed: _cancelVoiceRecording,
      minHeight: 38,
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
      child: Text(
        'Отмена',
        style: ChampTypography.mono(
          fontSize: 11,
          color: c.textPrimary,
        ),
      ),
    );

    final doneButton = ChampPrimaryButton(
      onPressed: _finishVoiceRecording,
      minHeight: 38,
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        mainAxisAlignment: MainAxisAlignment.center,
        children: <Widget>[
          Icon(Icons.stop_rounded, size: 15, color: c.accentText),
          const SizedBox(width: 4),
          Text(
            'Готово',
            style: ChampTypography.mono(
              fontSize: 11,
              fontWeight: FontWeight.w700,
              color: c.accentText,
            ),
          ),
        ],
      ),
    );

    return Container(
      key: const ValueKey<String>('smart_input_recording_bar'),
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
      decoration: BoxDecoration(
        color: c.bgSecondary,
        borderRadius: BorderRadius.circular(8),
        border: Border.all(color: c.textPrimary, width: 1),
      ),
      child: LayoutBuilder(
        builder: (context, constraints) {
          // На узких мобильных экранах (iPhone SE / 375 px) располагаем кнопки отдельной строкой без overflow.
          if (constraints.maxWidth < 340) {
            return Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: <Widget>[
                statusRow,
                const SizedBox(height: 10),
                Row(
                  children: <Widget>[
                    Expanded(child: cancelButton),
                    const SizedBox(width: 8),
                    Expanded(child: doneButton),
                  ],
                ),
              ],
            );
          }

          return Row(
            children: <Widget>[
              Expanded(child: statusRow),
              const SizedBox(width: 8),
              cancelButton,
              const SizedBox(width: 6),
              doneButton,
            ],
          );
        },
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final c = context.champColors;
    ref.watch(champStateProvider);
    final hasGeminiKey = ref.watch(geminiApiKeyProvider).isNotEmpty;
    final advisorText =
        ref.read(champStateProvider.notifier).buildAiAdvisorInsight();

    return ChampCard(
      padding: const EdgeInsets.all(20),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        children: <Widget>[
          Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: <Widget>[
              // Заголовок + бейдж режима Gemini / настройки + кнопка сканера чека
              Row(
                crossAxisAlignment: CrossAxisAlignment.center,
                children: <Widget>[
                  Container(
                    width: 8,
                    height: 8,
                    decoration: BoxDecoration(
                      color: c.textPrimary,
                      shape: BoxShape.circle,
                    ),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      'CHAMP AI — УМНЫЙ ВВОД',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: ChampTypography.mono(
                        fontSize: 11,
                        fontWeight: FontWeight.w700,
                        letterSpacing: 0.6,
                        color: c.textPrimary,
                      ),
                    ),
                  ),
                  const SizedBox(width: 6),
                  Tooltip(
                    message: hasGeminiKey
                        ? 'Gemini 3.8 Flash активен (настройки)'
                        : 'Настроить ключ Gemini AI',
                    child: InkWell(
                      onTap: widget.onOpenAiSettings,
                      borderRadius: BorderRadius.circular(5),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: <Widget>[
                          ChampBadge(
                            label: hasGeminiKey ? 'GEMINI' : 'LOCAL',
                            inverted: hasGeminiKey,
                          ),
                          const SizedBox(width: 4),
                          Icon(
                            Icons.settings_outlined,
                            size: 15,
                            color: c.textSecondary,
                          ),
                        ],
                      ),
                    ),
                  ),
                  const SizedBox(width: 8),
                  ChampOutlineButton(
                    onPressed:
                        (_isParsing || _isRecording) ? null : _handleScanReceipt,
                    minHeight: 34,
                    padding: const EdgeInsets.symmetric(
                      horizontal: 10,
                      vertical: 6,
                    ),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: <Widget>[
                        const Icon(Icons.document_scanner_outlined, size: 15),
                        const SizedBox(width: 6),
                        Text(
                          'Скан чека',
                          style: ChampTypography.mono(
                            fontSize: 11,
                            color: c.textPrimary,
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 14),

              // Панель активной голосовой записи либо поле ввода + микрофон + кнопка «Распознать»
              if (_isRecording)
                _buildRecordingBar(c)
              else
                LayoutBuilder(
                  builder: (context, constraints) {
                    final isCompact = constraints.maxWidth < 430;
                    final inputField = TextField(
                      controller: _controller,
                      enabled: !_isParsing,
                      textInputAction: TextInputAction.send,
                      onSubmitted: _submitText,
                      style: TextStyle(fontSize: 14, color: c.textPrimary),
                      decoration: const InputDecoration(
                        hintText:
                            'Например: Кофе 125 грн моно или такси 210 грн приват выплат...',
                      ),
                    );
                    final micButton = _buildMicButton(c);
                    final submitButton = ChampPrimaryButton(
                      onPressed: _isParsing
                          ? null
                          : () => _submitText(_controller.text),
                      padding: const EdgeInsets.symmetric(
                        horizontal: 20,
                        vertical: 12,
                      ),
                      child: _isParsing
                          ? SizedBox(
                              width: 16,
                              height: 16,
                              child: CircularProgressIndicator(
                                strokeWidth: 2,
                                color: c.accentText,
                              ),
                            )
                          : const Text('Распознать'),
                    );

                    if (isCompact) {
                      return Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: <Widget>[
                          Row(
                            children: <Widget>[
                              Expanded(child: inputField),
                              const SizedBox(width: 8),
                              micButton,
                            ],
                          ),
                          const SizedBox(height: 8),
                          submitButton,
                        ],
                      );
                    }
                    return Row(
                      children: <Widget>[
                        Expanded(child: inputField),
                        const SizedBox(width: 8),
                        micButton,
                        const SizedBox(width: 8),
                        submitButton,
                      ],
                    );
                  },
                ),
              const SizedBox(height: 12),

              // Быстрые пресеты для проверки AI-парсинга
              Wrap(
                spacing: 6,
                runSpacing: 6,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: <Widget>[
                  Text(
                    'Примеры:',
                    style: ChampTypography.mono(
                      fontSize: 11,
                      color: c.textSecondary,
                    ),
                  ),
                  for (final preset in _presets)
                    ChampOutlineButton(
                      onPressed: (_isParsing || _isRecording)
                          ? null
                          : () {
                              _controller.text = preset.prompt;
                              _submitText(preset.prompt);
                            },
                      minHeight: 30,
                      padding: const EdgeInsets.symmetric(
                        horizontal: 8,
                        vertical: 4,
                      ),
                      child: Text(
                        preset.label,
                        style: ChampTypography.mono(
                          fontSize: 10.5,
                          color: c.textPrimary,
                        ),
                      ),
                    ),
                ],
              ),
            ],
          ),

          // Динамический инсайт AI Финансового Советника
          Container(
            margin: const EdgeInsets.only(top: 16),
            padding: const EdgeInsets.only(top: 12),
            decoration: BoxDecoration(
              border: Border(top: BorderSide(color: c.border)),
            ),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                const Padding(
                  padding: EdgeInsets.only(top: 1),
                  child: ChampBadge(label: 'AI', inverted: true),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: Text(
                    advisorText,
                    style: TextStyle(
                      fontSize: 12,
                      height: 1.45,
                      color: c.textSecondary,
                    ),
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}
