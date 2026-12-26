import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/theme/champ_theme.dart';
import '../../core/theme/champ_widgets.dart';
import '../../core/utils/money_formatter.dart';
import '../../models/models.dart';
import '../../services/champ_state_provider.dart';
import '../../services/gemini_ai_service.dart';
import '../../services/voice_recorder_bridge.dart';
import 'receipt_scanner_dialog.dart';

/// Запись для блока-квитанции о только что созданной операции в CHAMP AI.
class _SmartReceiptEntry {
  _SmartReceiptEntry({
    required this.txId,
    required this.isAccountExplicitlySpecified,
    required this.engineLabel,
  });

  final String txId;
  bool isAccountExplicitlySpecified;
  final String engineLabel;
}

/// Карточка CHAMP AI Smart Input с поддержкой:
/// - приоритетного потокового голосового ввода (`SpeechRecognition` ru-RU + live-текст);
/// - резервного сжатого `MediaRecorder` (24 kbps -> `gemini-3.8-flash`);
/// - текстовых мульти-транзакций с бесшовным локальным fallback;
/// - явного блока-квитанции «Списано с: ...» с переключением кошелька в 1 тап;
/// - сканера чеков и выписок CHAMP Vision.
class SmartInputCard extends ConsumerStatefulWidget {
  const SmartInputCard({
    super.key,
    required this.onNotify,
    required this.onOpenAiSettings,
    this.onAddAccount,
  });

  final ValueChanged<String> onNotify;
  final VoidCallback onOpenAiSettings;
  final VoidCallback? onAddAccount;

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
  String _liveTranscript = '';
  Timer? _recordingTimer;
  Timer? _liveTranscriptTimer;

  // Последние созданные через голосовой / умный ввод операции (для блока-квитанции и смены счёта).
  final List<_SmartReceiptEntry> _recentReceipts = <_SmartReceiptEntry>[];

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
    _liveTranscriptTimer?.cancel();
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
    _liveTranscriptTimer?.cancel();
    _liveTranscriptTimer = null;
    _recordPulseController.stop();
    _recordPulseController.value = 0.0;
    if (mounted) {
      setState(() {
        _isRecording = false;
        _recordingSeconds = 0;
        _liveTranscript = '';
        _captureMode = VoiceCaptureMode.unsupported;
      });
    }
  }

  Future<void> _startVoiceRecording() async {
    if (_isParsing || _isRecording) return;
    if (ref.read(champStateProvider).accounts.isEmpty) {
      widget.onNotify('Сначала добавьте хотя бы один кошелёк');
      widget.onAddAccount?.call();
      return;
    }

    final recorder = ref.read(voiceRecorderBridgeProvider);

    // Приоритетный быстрый режим — потоковый SpeechRecognition (ru-RU),
    // резервный fallback — сжатый MediaRecorder (24 kbps -> Gemini).
    final startRes = await recorder.startRecording(preferSpeechOnly: true);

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
      _liveTranscript = '';
      _captureMode = startRes.mode;
    });
    _recordPulseController.repeat(reverse: true);
    _recordingTimer?.cancel();
    _recordingTimer = Timer.periodic(const Duration(seconds: 1), (_) {
      if (!mounted || !_isRecording) return;
      setState(() => _recordingSeconds++);
    });

    // В потоковом режиме SpeechRecognition обновляем промежуточный текст в реальном времени.
    _liveTranscriptTimer?.cancel();
    if (startRes.mode == VoiceCaptureMode.speechRecognition) {
      _liveTranscriptTimer =
          Timer.periodic(const Duration(milliseconds: 180), (_) {
        if (!mounted || !_isRecording) return;
        final live = recorder.getLiveTranscript().trim();
        if (live.isNotEmpty && live != _liveTranscript) {
          setState(() {
            _liveTranscript = live;
            _controller.text = live;
          });
        }
      });
    }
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
    final cachedLive = _liveTranscript.trim();
    _stopLocalRecordingUi();

    setState(() => _isParsing = true);
    try {
      final stopRes = await recorder.stopRecording();
      if (!mounted) return;

      if (!stopRes.ok) {
        if (cachedLive.isNotEmpty) {
          _controller.text = cachedLive;
          setState(() => _isParsing = false);
          await _submitText(cachedLive, fromVoice: true);
          return;
        }
        widget.onNotify(
          stopRes.errorMessage ??
              'Не удалось записать голосовую команду. Попробуйте снова.',
        );
        return;
      }

      // 1. Приоритетный быстрый режим: текст от SpeechRecognition -> прямой текстовый парсинг (доля секунды).
      if (stopRes.hasTranscript) {
        final recognized = stopRes.transcript!.trim();
        _controller.text = recognized;
        setState(() => _isParsing = false);
        await _submitText(recognized, fromVoice: true);
        return;
      }

      // 2. Резервный режим: сжатое аудио (24 kbps) -> прямой разбор через gemini-3.8-flash.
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
    final createdReceipts = <_SmartReceiptEntry>[];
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
        if (feedback.transaction != null) {
          createdReceipts.add(
            _SmartReceiptEntry(
              txId: feedback.transaction!.id,
              isAccountExplicitlySpecified: tx.isAccountExplicitlySpecified,
              engineLabel: engineLabel,
            ),
          );
        }
        if (feedback.hasPendingGoalSuggestion) {
          hasGoalSuggestion = true;
        }
      }
    }

    if (messages.isEmpty) return;

    if (createdReceipts.isNotEmpty && mounted) {
      setState(() {
        _recentReceipts
          ..clear()
          ..addAll(createdReceipts);
      });
    }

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

  Future<void> _submitText(String raw, {bool fromVoice = false}) async {
    final text = raw.trim();
    if (text.isEmpty || _isParsing) return;
    if (ref.read(champStateProvider).accounts.isEmpty) {
      widget.onNotify('Сначала добавьте хотя бы один кошелёк');
      widget.onAddAccount?.call();
      return;
    }

    setState(() => _isParsing = true);
    try {
      final appState = ref.read(champStateProvider);
      final gemini = ref.read(geminiAiServiceProvider);
      final result = await gemini.parseNaturalInput(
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
        engineLabel: fromVoice
            ? (result.usedGemini ? 'Голос • Gemini AI' : 'Голосовой AI')
            : (result.usedGemini ? 'Gemini AI' : 'Локальный AI'),
      );
    } finally {
      if (mounted) {
        setState(() => _isParsing = false);
      }
    }
  }

  void _reassignReceiptAccount(
    _SmartReceiptEntry entry,
    Account targetAccount,
  ) {
    final updated = ref.read(champStateProvider.notifier).reassignTransactionAccount(
          txId: entry.txId,
          newAccountId: targetAccount.id,
        );
    if (updated == null) return;
    setState(() {
      entry.isAccountExplicitlySpecified = true;
    });
    widget.onNotify('Операция перенесена на «${targetAccount.name}»');
  }

  Future<void> _handleScanReceipt() async {
    if (ref.read(champStateProvider).accounts.isEmpty) {
      widget.onNotify('Сначала добавьте хотя бы один кошелёк');
      widget.onAddAccount?.call();
      return;
    }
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
        ? 'Аудио (24 kbps) → Gemini AI'
        : 'Потоковый голос (ru-RU)';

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

    final livePreviewWidget = _liveTranscript.isNotEmpty
        ? Container(
            key: const ValueKey<String>('smart_input_live_transcript'),
            margin: const EdgeInsets.only(top: 8),
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 7),
            decoration: BoxDecoration(
              color: c.bgPrimary,
              borderRadius: BorderRadius.circular(6),
              border: Border.all(color: c.border),
            ),
            child: Text(
              '«$_liveTranscript»',
              style: TextStyle(
                fontSize: 12.5,
                height: 1.3,
                color: c.textPrimary,
              ),
            ),
          )
        : null;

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
                if (livePreviewWidget != null) livePreviewWidget,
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

          return Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: <Widget>[
              Row(
                children: <Widget>[
                  Expanded(child: statusRow),
                  const SizedBox(width: 8),
                  cancelButton,
                  const SizedBox(width: 6),
                  doneButton,
                ],
              ),
              if (livePreviewWidget != null) livePreviewWidget,
            ],
          );
        },
      ),
    );
  }

  /// Монохромный блок-квитанция о последней выполненной операции через голосовой / умный ввод
  /// с крупным указанием кошелька списания и быстрой сменой карты в 1 тап.
  Widget _buildReceiptsSection(ChampColors c, ChampAppState state) {
    final activeEntries = <({_SmartReceiptEntry entry, Transaction tx})>[];
    for (final entry in _recentReceipts) {
      final idx = state.transactions.indexWhere((t) => t.id == entry.txId);
      if (idx != -1) {
        activeEntries.add((entry: entry, tx: state.transactions[idx]));
      }
    }
    if (activeEntries.isEmpty) return const SizedBox.shrink();

    return Padding(
      padding: const EdgeInsets.only(top: 12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: <Widget>[
          for (var i = 0; i < activeEntries.length; i++) ...[
            _buildSingleReceiptCard(
              c: c,
              state: state,
              entry: activeEntries[i].entry,
              tx: activeEntries[i].tx,
              isPrimary: i == 0,
            ),
            if (i < activeEntries.length - 1) const SizedBox(height: 8),
          ],
        ],
      ),
    );
  }

  Widget _buildSingleReceiptCard({
    required ChampColors c,
    required ChampAppState state,
    required _SmartReceiptEntry entry,
    required Transaction tx,
    required bool isPrimary,
  }) {
    final account = state.accountById(tx.accountId);
    final sign = switch (tx.type) {
      TransactionType.expense => '−',
      TransactionType.income => '+',
      TransactionType.transfer => '⇄ ',
    };
    final actionVerb = switch (tx.type) {
      TransactionType.expense => 'Списано с:',
      TransactionType.income => 'Зачислено на:',
      TransactionType.transfer => 'Перевод с:',
    };

    final sub = tx.subCategory?.trim();
    final catLabel =
        (sub != null && sub.isNotEmpty) ? '${tx.category} → $sub' : tx.category;
    final availableTargets = state.accounts
        .where(
          (a) => tx.type != TransactionType.transfer || a.id != tx.toAccountId,
        )
        .toList();

    return Container(
      key: isPrimary
          ? const ValueKey<String>('smart_input_receipt_card')
          : ValueKey<String>('smart_input_receipt_card_${tx.id}'),
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: c.bgSecondary,
        borderRadius: BorderRadius.circular(8),
        border: Border.all(color: c.borderStrong),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: <Widget>[
          // Верхняя строка: бейдж «ЗАПИСАНО» + источник + закрыть
          Row(
            children: <Widget>[
              const ChampBadge(label: 'ЗАПИСАНО', inverted: true),
              const SizedBox(width: 6),
              Expanded(
                child: Text(
                  entry.engineLabel,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: ChampTypography.mono(
                    fontSize: 10,
                    color: c.textSecondary,
                  ),
                ),
              ),
              InkWell(
                onTap: () {
                  setState(() {
                    _recentReceipts.removeWhere((e) => e.txId == entry.txId);
                  });
                },
                borderRadius: BorderRadius.circular(4),
                child: Padding(
                  padding: const EdgeInsets.all(4),
                  child: Icon(
                    Icons.close_rounded,
                    size: 15,
                    color: c.textSecondary,
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 8),

          // Сумма и описание операции
          Text(
            '$sign${MoneyFormatter.format(tx.amount, tx.currency)} • ${tx.description}',
            key: isPrimary
                ? const ValueKey<String>('smart_input_receipt_summary')
                : null,
            style: ChampTypography.mono(
              fontSize: 13.5,
              fontWeight: FontWeight.w700,
              color: c.textPrimary,
            ),
          ),
          const SizedBox(height: 3),
          Text(
            catLabel,
            style: ChampTypography.mono(
              fontSize: 10.5,
              color: c.textSecondary,
            ),
          ),

          const SizedBox(height: 10),

          // Явный блок кошелька списания/зачисления + пометка «по умолчанию» + актуальный остаток
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
            decoration: BoxDecoration(
              color: c.bgPrimary,
              borderRadius: BorderRadius.circular(6),
              border: Border.all(color: c.border),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                Text(
                  '$actionVerb ${account?.name ?? tx.accountId}',
                  key: isPrimary
                      ? const ValueKey<String>(
                          'smart_input_receipt_account_label',
                        )
                      : null,
                  style: ChampTypography.mono(
                    fontSize: 12.5,
                    fontWeight: FontWeight.w700,
                    color: c.textPrimary,
                  ),
                ),
                if (!entry.isAccountExplicitlySpecified) ...[
                  const SizedBox(height: 2),
                  Text(
                    '(по умолчанию — счёт не был указан)',
                    key: isPrimary
                        ? const ValueKey<String>(
                            'smart_input_receipt_default_hint',
                          )
                        : null,
                    style: ChampTypography.mono(
                      fontSize: 10,
                      color: c.textSecondary,
                    ),
                  ),
                ],
                if (account != null) ...[
                  const SizedBox(height: 4),
                  Text(
                    'Остаток: ${MoneyFormatter.format(account.balance, account.currency)}',
                    key: isPrimary
                        ? const ValueKey<String>(
                            'smart_input_receipt_balance_after',
                          )
                        : null,
                    style: ChampTypography.mono(
                      fontSize: 11,
                      color: c.textSecondary,
                    ),
                  ),
                ],
              ],
            ),
          ),

          const SizedBox(height: 10),

          // Быстрая смена кошелька в 1 тап
          Text(
            'Сменить кошелёк в один тап:',
            style: ChampTypography.mono(
              fontSize: 10,
              color: c.textSecondary,
            ),
          ),
          const SizedBox(height: 6),
          SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            child: Row(
              children: <Widget>[
                for (var idx = 0; idx < availableTargets.length; idx++) ...[
                  _buildAccountSwitchChip(
                    c: c,
                    account: availableTargets[idx],
                    isSelected: availableTargets[idx].id == tx.accountId,
                    isPrimaryReceipt: isPrimary,
                    onTap: () => _reassignReceiptAccount(
                      entry,
                      availableTargets[idx],
                    ),
                  ),
                  if (idx < availableTargets.length - 1)
                    const SizedBox(width: 6),
                ],
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildAccountSwitchChip({
    required ChampColors c,
    required Account account,
    required bool isSelected,
    required bool isPrimaryReceipt,
    required VoidCallback onTap,
  }) {
    return InkWell(
      key: isPrimaryReceipt
          ? ValueKey<String>('receipt_switch_account_${account.id}')
          : null,
      onTap: isSelected ? null : onTap,
      borderRadius: BorderRadius.circular(6),
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 160),
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
        decoration: BoxDecoration(
          color: isSelected ? c.accentBg : c.bgPrimary,
          borderRadius: BorderRadius.circular(6),
          border: Border.all(color: isSelected ? c.accentBg : c.border),
        ),
        child: Text(
          account.name,
          style: ChampTypography.mono(
            fontSize: 10.5,
            fontWeight: isSelected ? FontWeight.w700 : FontWeight.w500,
            color: isSelected ? c.accentText : c.textPrimary,
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final c = context.champColors;
    final state = ref.watch(champStateProvider);
    final hasGeminiKey = ref.watch(geminiApiKeyProvider).isNotEmpty;
    final isCloudConnected = ref.watch(vaultSyncStateProvider).isConnected;
    final hasServerAi = !hasGeminiKey && isCloudConnected;
    final hasNoAccounts = state.accounts.isEmpty;
    final advisorText =
        ref.read(champStateProvider.notifier).buildAiAdvisorInsight();

    final badgeLabel = hasGeminiKey
        ? 'GEMINI'
        : hasServerAi
            ? 'CLOUD AI'
            : 'LOCAL';
    final badgeTooltip = hasGeminiKey
        ? 'Личный ключ Gemini активен (настройки)'
        : hasServerAi
            ? 'Встроенный серверный AI активен (настройки)'
            : 'Войти в облако или указать ключ Gemini AI';

    return ChampCard(
      padding: const EdgeInsets.all(20),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        children: <Widget>[
          Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: <Widget>[
              // Заголовок + бейдж режима Gemini / Cloud AI / настройки + кнопка сканера чека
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
                    message: badgeTooltip,
                    child: InkWell(
                      onTap: widget.onOpenAiSettings,
                      borderRadius: BorderRadius.circular(5),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: <Widget>[
                          ChampBadge(
                            label: badgeLabel,
                            inverted: hasGeminiKey || hasServerAi,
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

              if (hasNoAccounts) ...[
                Container(
                  key: const ValueKey<String>('smart_input_no_accounts_banner'),
                  padding: const EdgeInsets.all(12),
                  decoration: BoxDecoration(
                    color: c.bgSecondary,
                    borderRadius: BorderRadius.circular(8),
                    border: Border.all(color: c.borderStrong),
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: <Widget>[
                      Text(
                        'Сначала добавьте хотя бы один кошелёк',
                        style: ChampTypography.mono(
                          fontSize: 11.5,
                          fontWeight: FontWeight.w700,
                          color: c.textPrimary,
                        ),
                      ),
                      const SizedBox(height: 4),
                      Text(
                        'После добавления вашей карты или счёта умный ввод, голос и сканер чеков будут автоматически привязывать операции к вашим кошелькам.',
                        style: TextStyle(
                          fontSize: 11.5,
                          height: 1.4,
                          color: c.textSecondary,
                        ),
                      ),
                      if (widget.onAddAccount != null) ...[
                        const SizedBox(height: 10),
                        Align(
                          alignment: Alignment.centerLeft,
                          child: ChampPrimaryButton(
                            key: const ValueKey<String>(
                              'smart_input_quick_add_account_button',
                            ),
                            onPressed: widget.onAddAccount,
                            minHeight: 38,
                            padding: const EdgeInsets.symmetric(
                              horizontal: 12,
                              vertical: 7,
                            ),
                            child: Text(
                              '+ Добавить кошелёк',
                              style: ChampTypography.mono(
                                fontSize: 11.5,
                                fontWeight: FontWeight.w700,
                                color: c.accentText,
                              ),
                            ),
                          ),
                        ),
                      ],
                    ],
                  ),
                ),
                const SizedBox(height: 12),
              ],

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
                      onSubmitted: (v) => _submitText(v),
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

              // Монохромный блок-квитанция о выполненной операции со сменой кошелька в 1 тап
              _buildReceiptsSection(c, state),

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
