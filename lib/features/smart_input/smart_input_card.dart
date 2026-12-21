import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter/material.dart';

import '../../core/theme/champ_theme.dart';
import '../../core/theme/champ_widgets.dart';
import '../../services/champ_state_provider.dart';
import '../../services/gemini_ai_service.dart';
import 'receipt_scanner_dialog.dart';

/// Карточка CHAMP AI Smart Input с поддержкой Gemini 2.5 Flash (мульти-транзакции),
/// бесшовным локальным fallback, настройкой API-ключа и сканером чеков Vision OCR.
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

class _SmartInputCardState extends ConsumerState<SmartInputCard> {
  final TextEditingController _controller = TextEditingController();
  bool _isParsing = false;

  static const List<({String label, String prompt})> _presets =
      <({String label, String prompt})>[
    (
      label: '«Кофе 125 грн с моно черной»',
      prompt: 'Кофе 125 грн с моно черной',
    ),
    (
      label: '«Сильпо 845 грн моно белая»',
      prompt: 'Продукты Сильпо 845 грн моно белая',
    ),
    (
      label: '«Зарплата 1200 USDT на WhiteBIT»',
      prompt: 'Зарплата 1200 USDT на WhiteBIT',
    ),
    (
      label: '«Кофе 125 грн моно; Такси 210 грн приват»',
      prompt: 'Кофе 125 грн с моно черной; Такси 210 грн приват',
    ),
  ];

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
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
    if (scanResult == null || !mounted || scanResult.transactions.isEmpty) {
      return;
    }

    final added = ref.read(champStateProvider.notifier).addBatchTransactions(
          scanResult.transactions,
          overrideAccountId: scanResult.selectedAccountId,
        );
    if (added > 0) {
      final prefix =
          scanResult.usedGeminiVision ? 'Gemini Vision' : 'Скан документа';
      widget.onNotify(
        '$prefix: добавлено расходов ($added) • ${scanResult.documentKind.label}',
      );
    }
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
                        ? 'Gemini 2.5 Flash активен (настройки)'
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
                    onPressed: _isParsing ? null : _handleScanReceipt,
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

              // Поле ввода и кнопка запуска распознавания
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
                          'Например: Кофе 125 грн моно черная и такси 210 грн приват...',
                    ),
                  );
                  final submitButton = ChampPrimaryButton(
                    onPressed:
                        _isParsing ? null : () => _submitText(_controller.text),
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
                        inputField,
                        const SizedBox(height: 8),
                        submitButton,
                      ],
                    );
                  }
                  return Row(
                    children: <Widget>[
                      Expanded(child: inputField),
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
                      onPressed: _isParsing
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
