import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/theme/champ_theme.dart';
import '../../core/theme/champ_widgets.dart';
import '../../models/models.dart';
import '../../services/champ_state_provider.dart';
import 'receipt_scanner_dialog.dart';
import 'smart_input_parser.dart';

/// CHAMP AI Smart Input & Receipt Scanner card with preset examples and AI advisor insight.
class SmartInputCard extends ConsumerStatefulWidget {
  const SmartInputCard({
    super.key,
    required this.onNotify,
  });

  final ValueChanged<String> onNotify;

  @override
  ConsumerState<SmartInputCard> createState() => _SmartInputCardState();
}

class _SmartInputCardState extends ConsumerState<SmartInputCard> {
  final TextEditingController _controller = TextEditingController();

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
      label: '«Такси 210 грн приват»',
      prompt: 'Такси 210 грн приват',
    ),
  ];

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  void _submitText(String raw) {
    final text = raw.trim();
    if (text.isEmpty) return;

    final parsed = SmartInputParser.parse(text);
    if (parsed == null) {
      widget.onNotify('AI: Не удалось распознать сумму. Укажите число.');
      return;
    }

    final notifier = ref.read(champStateProvider.notifier);
    final feedback = notifier.addTransaction(
      type: parsed.type,
      accountId: parsed.accountId,
      toAccountId: parsed.toAccountId,
      amount: parsed.amount,
      category: parsed.category,
      description: parsed.description,
    );

    _controller.clear();

    if (feedback != null) {
      final msg = feedback.autoSaveMessage != null
          ? 'AI: ${feedback.primaryMessage} • ${feedback.autoSaveMessage}'
          : 'AI: ${feedback.primaryMessage} (${parsed.category})';
      widget.onNotify(msg);
    }
  }

  Future<void> _handleScanReceipt() async {
    final completed = await ReceiptScannerDialog.show(context);
    if (!completed || !mounted) return;

    final feedback = ref.read(champStateProvider.notifier).addTransaction(
          type: TransactionType.expense,
          accountId: 'mono_black',
          amount: 276.50,
          category: 'Продукты',
          description: 'Скан чека: Сільпо (Кофе, сыр, хлеб)',
        );

    final suffix = feedback?.autoSaveMessage != null
        ? ' • ${feedback!.autoSaveMessage}'
        : '';
    widget.onNotify(
      'Чек Сільпо (276,50 ₴) добавлен на Monobank Black$suffix',
    );
  }

  @override
  Widget build(BuildContext context) {
    final c = context.champColors;
    // Watch state so advisor insight stays reactive.
    ref.watch(champStateProvider);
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
              // Header row + Scan receipt button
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
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: ChampTypography.mono(
                        fontSize: 11,
                        fontWeight: FontWeight.w700,
                        letterSpacing: 0.6,
                        color: c.textPrimary,
                      ),
                    ),
                  ),
                  const SizedBox(width: 8),
                  ChampOutlineButton(
                    onPressed: _handleScanReceipt,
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

              // Input bar + Submit button
              LayoutBuilder(
                builder: (context, constraints) {
                  final isCompact = constraints.maxWidth < 430;
                  final inputField = TextField(
                    controller: _controller,
                    textInputAction: TextInputAction.send,
                    onSubmitted: _submitText,
                    style: TextStyle(fontSize: 14, color: c.textPrimary),
                    decoration: const InputDecoration(
                      hintText:
                          'Например: Кофе 125 грн с моно черной или Зарплата 1500 USDT на WhiteBIT...',
                    ),
                  );
                  final submitButton = ChampPrimaryButton(
                    onPressed: () => _submitText(_controller.text),
                    padding: const EdgeInsets.symmetric(
                      horizontal: 20,
                      vertical: 12,
                    ),
                    child: const Text('Распознать'),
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

              // Preset chips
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
                      onPressed: () {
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

          // AI Financial Advisor dynamic insight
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
