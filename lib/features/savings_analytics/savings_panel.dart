import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/theme/champ_theme.dart';
import '../../core/theme/champ_widgets.dart';
import '../../core/utils/money_formatter.dart';
import '../../models/models.dart';
import '../../services/champ_state_provider.dart';

/// Auto-savings rules panel (round-up expenses + % of income -> PrivatBank Envelope).
class SavingsPanel extends ConsumerWidget {
  const SavingsPanel({
    super.key,
    required this.onNotify,
  });

  final ValueChanged<String> onNotify;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final c = context.champColors;
    final appState = ref.watch(champStateProvider);
    final notifier = ref.read(champStateProvider.notifier);
    final rules = appState.savingsRule;
    final envelope = appState.accountById('privat_envelope');
    final envBalance = envelope?.balance ?? 0;
    final envGoal = envelope?.goal ?? 50000;
    final envPct = envelope?.goalProgressPercent ?? 0;

    return ChampCard(
      padding: const EdgeInsets.all(20),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        children: <Widget>[
          Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: <Widget>[
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: <Widget>[
                  Expanded(
                    child: Text(
                      'АВТОНАКОПЛЕНИЯ И КОНВЕРТ',
                      style: ChampTypography.mono(
                        fontSize: 11,
                        fontWeight: FontWeight.w700,
                        letterSpacing: 0.6,
                        color: c.textPrimary,
                      ),
                    ),
                  ),
                  const ChampBadge(label: 'АВТО-ПРАВИЛА'),
                ],
              ),
              const SizedBox(height: 6),
              Text(
                'Автоматическое пополнение «ПриватБанк Конверт» при тратах и доходах.',
                style: TextStyle(fontSize: 12, color: c.textSecondary),
              ),
              const SizedBox(height: 16),

              // Envelope Goal Progress Card
              Container(
                padding: const EdgeInsets.all(14),
                decoration: BoxDecoration(
                  color: c.bgSecondary,
                  borderRadius: BorderRadius.circular(8),
                  border: Border.all(color: c.border),
                ),
                child: Column(
                  children: <Widget>[
                    Row(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: <Widget>[
                        Expanded(
                          child: Text(
                            'Цель: Резервный фонд',
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              fontSize: 12,
                              fontWeight: FontWeight.w600,
                              color: c.textPrimary,
                            ),
                          ),
                        ),
                        const SizedBox(width: 8),
                        Text(
                          '$envPct%',
                          style: ChampTypography.mono(
                            fontSize: 12,
                            fontWeight: FontWeight.w700,
                            color: c.textPrimary,
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 8),
                    ClipRRect(
                      borderRadius: BorderRadius.circular(999),
                      child: Container(
                        height: 8,
                        width: double.infinity,
                        color: c.border,
                        alignment: Alignment.centerLeft,
                        child: AnimatedFractionallySizedBox(
                          duration: const Duration(milliseconds: 300),
                          curve: Curves.easeOutCubic,
                          widthFactor: (envPct / 100).clamp(0.0, 1.0),
                          child: Container(color: c.textPrimary),
                        ),
                      ),
                    ),
                    const SizedBox(height: 8),
                    Row(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: <Widget>[
                        Flexible(
                          child: Text(
                            MoneyFormatter.format(envBalance, ChampCurrency.uah),
                            overflow: TextOverflow.ellipsis,
                            style: ChampTypography.mono(
                              fontSize: 11,
                              color: c.textSecondary,
                            ),
                          ),
                        ),
                        const SizedBox(width: 8),
                        Flexible(
                          child: Text(
                            'Цель: ${MoneyFormatter.format(envGoal, ChampCurrency.uah)}',
                            overflow: TextOverflow.ellipsis,
                            textAlign: TextAlign.right,
                            style: ChampTypography.mono(
                              fontSize: 11,
                              color: c.textSecondary,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 14),

              // Rule 1: Round-up expenses
              _RuleToggleTile(
                title: 'Округление карточных трат',
                subtitle: 'Сдача с покупок UAH идет в Конверт',
                value: rules.roundUpEnabled,
                onChanged: (enabled) {
                  notifier.updateSavingsRule(
                    rules.copyWith(roundUpEnabled: enabled),
                  );
                  onNotify('Правила автонакоплений сохранены');
                },
              ),
              const SizedBox(height: 8),
              AnimatedOpacity(
                duration: const Duration(milliseconds: 180),
                opacity: rules.roundUpEnabled ? 1.0 : 0.45,
                child: _RuleDropdownTile<int>(
                  label: 'Шаг округления:',
                  value: rules.roundUpStep,
                  enabled: rules.roundUpEnabled,
                  items: SavingsRule.allowedRoundUpSteps,
                  itemLabel: (step) => 'до $step ₴',
                  onChanged: (step) {
                    notifier.updateSavingsRule(
                      rules.copyWith(roundUpStep: step),
                    );
                    onNotify('Шаг округления обновлен: до $step ₴');
                  },
                ),
              ),
              const SizedBox(height: 12),

              // Rule 2: % of income
              _RuleToggleTile(
                title: 'Откладывать % с доходов',
                subtitle: 'Автоперевод при поступлении средств',
                value: rules.incomeSaveEnabled,
                onChanged: (enabled) {
                  notifier.updateSavingsRule(
                    rules.copyWith(incomeSaveEnabled: enabled),
                  );
                  onNotify('Правила автонакоплений сохранены');
                },
              ),
              const SizedBox(height: 8),
              AnimatedOpacity(
                duration: const Duration(milliseconds: 180),
                opacity: rules.incomeSaveEnabled ? 1.0 : 0.45,
                child: _RuleDropdownTile<int>(
                  label: 'Процент отчислений:',
                  value: rules.incomeSavePercent,
                  enabled: rules.incomeSaveEnabled,
                  items: SavingsRule.allowedIncomePercents,
                  itemLabel: (pct) => '$pct% от дохода',
                  onChanged: (pct) {
                    notifier.updateSavingsRule(
                      rules.copyWith(incomeSavePercent: pct),
                    );
                    onNotify('Отчисления с дохода: $pct%');
                  },
                ),
              ),
            ],
          ),

          // Footer total auto-saved
          Container(
            margin: const EdgeInsets.only(top: 16),
            padding: const EdgeInsets.only(top: 12),
            decoration: BoxDecoration(
              border: Border(top: BorderSide(color: c.border)),
            ),
            child: Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: <Widget>[
                Expanded(
                  child: Text(
                    'Накоплено правилами:',
                    overflow: TextOverflow.ellipsis,
                    style: ChampTypography.mono(
                      fontSize: 12,
                      color: c.textSecondary,
                    ),
                  ),
                ),
                const SizedBox(width: 8),
                Text(
                  '+${MoneyFormatter.format(rules.totalAutoSavedUah, ChampCurrency.uah)}',
                  style: ChampTypography.mono(
                    fontSize: 12,
                    fontWeight: FontWeight.w700,
                    color: c.textPrimary,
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

class _RuleToggleTile extends StatelessWidget {
  const _RuleToggleTile({
    required this.title,
    required this.subtitle,
    required this.value,
    required this.onChanged,
  });

  final String title;
  final String subtitle;
  final bool value;
  final ValueChanged<bool> onChanged;

  @override
  Widget build(BuildContext context) {
    final c = context.champColors;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(8),
        border: Border.all(color: c.border),
      ),
      child: Row(
        children: <Widget>[
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                Text(
                  title,
                  style: TextStyle(
                    fontSize: 12.5,
                    fontWeight: FontWeight.w600,
                    color: c.textPrimary,
                  ),
                ),
                const SizedBox(height: 2),
                Text(
                  subtitle,
                  style: TextStyle(
                    fontSize: 11,
                    color: c.textSecondary,
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(width: 8),
          Switch(
            value: value,
            onChanged: onChanged,
          ),
        ],
      ),
    );
  }
}

class _RuleDropdownTile<T> extends StatelessWidget {
  const _RuleDropdownTile({
    required this.label,
    required this.value,
    required this.enabled,
    required this.items,
    required this.itemLabel,
    required this.onChanged,
  });

  final String label;
  final T value;
  final bool enabled;
  final List<T> items;
  final String Function(T) itemLabel;
  final ValueChanged<T> onChanged;

  @override
  Widget build(BuildContext context) {
    final c = context.champColors;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(8),
        border: Border.all(color: c.border),
      ),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        children: <Widget>[
          Expanded(
            child: Text(
              label,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(fontSize: 12, color: c.textSecondary),
            ),
          ),
          const SizedBox(width: 8),
          DropdownButtonHideUnderline(
            child: DropdownButton<T>(
              value: value,
              isDense: true,
              dropdownColor: c.bgPrimary,
              style: ChampTypography.mono(
                fontSize: 12,
                color: c.textPrimary,
              ),
              items: items
                  .map(
                    (e) => DropdownMenuItem<T>(
                      value: e,
                      child: Text(itemLabel(e)),
                    ),
                  )
                  .toList(),
              onChanged: enabled
                  ? (val) {
                      if (val != null) onChanged(val);
                    }
                  : null,
            ),
          ),
        ],
      ),
    );
  }
}
