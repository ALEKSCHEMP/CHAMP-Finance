import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/theme/champ_theme.dart';
import '../../core/theme/champ_widgets.dart';
import '../../core/utils/money_formatter.dart';
import '../../models/models.dart';
import '../../services/champ_state_provider.dart';
import '../dashboard/widgets/champ_modals.dart';

/// Интерактивный монохромный баннер-предложение при добавлении дохода:
/// «Отложить по целям: X ₴» с подтверждением в один клик (без скрытых списаний).
class IncomeGoalPromptBanner extends ConsumerWidget {
  const IncomeGoalPromptBanner({
    super.key,
    required this.onNotify,
  });

  final ValueChanged<String> onNotify;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final pending = ref.watch(pendingIncomeAllocationProvider);
    if (pending == null || pending.items.isEmpty) {
      return const SizedBox.shrink();
    }

    final c = context.champColors;
    final notifier = ref.read(champStateProvider.notifier);

    final summaryDetails = pending.items.map((item) {
      final pctText = item.percent % 1 == 0
          ? item.percent.toStringAsFixed(0)
          : item.percent.toStringAsFixed(1);
      return '${item.goalTitle} ($pctText%)';
    }).join(' • ');

    return Container(
      margin: const EdgeInsets.only(bottom: 16),
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: c.bgSecondary,
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: c.borderStrong, width: 1),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: <Widget>[
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: <Widget>[
              const Padding(
                padding: EdgeInsets.only(top: 1),
                child: ChampBadge(label: 'ЦЕЛИ', inverted: true),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: <Widget>[
                    Text(
                      'Отложить по целям: ${MoneyFormatter.format(pending.totalSuggestedInUah, ChampCurrency.uah)}',
                      style: ChampTypography.mono(
                        fontSize: 12.5,
                        fontWeight: FontWeight.w700,
                        color: c.textPrimary,
                      ),
                    ),
                    const SizedBox(height: 3),
                    Text(
                      'Доход +${MoneyFormatter.format(pending.incomeAmount, pending.incomeCurrency)} (${pending.sourceAccountName}) → $summaryDetails',
                      style: TextStyle(
                        fontSize: 11.5,
                        height: 1.35,
                        color: c.textSecondary,
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
          const SizedBox(height: 12),
          Row(
            mainAxisAlignment: MainAxisAlignment.end,
            children: <Widget>[
              ChampOutlineButton(
                onPressed: () {
                  notifier.dismissPendingIncomeAllocation();
                },
                minHeight: 36,
                padding: const EdgeInsets.symmetric(
                  horizontal: 12,
                  vertical: 7,
                ),
                child: Text(
                  'Пропустить',
                  style: ChampTypography.mono(
                    fontSize: 11,
                    color: c.textSecondary,
                  ),
                ),
              ),
              const SizedBox(width: 8),
              ChampPrimaryButton(
                onPressed: () {
                  final count = notifier.applyPendingIncomeAllocation();
                  if (count > 0) {
                    onNotify(
                      'Отложено по целям ($count): ${MoneyFormatter.format(pending.totalSuggestedInUah, ChampCurrency.uah)}',
                    );
                  }
                },
                minHeight: 36,
                padding: const EdgeInsets.symmetric(
                  horizontal: 14,
                  vertical: 7,
                ),
                child: Text(
                  'Отложить в 1 клик',
                  style: ChampTypography.mono(
                    fontSize: 11,
                    fontWeight: FontWeight.w700,
                    color: c.accentText,
                  ),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

/// Раздел «ЦЕЛИ» в строгом OLED-монохроме: создание, редактирование, удаление
/// и ручное пополнение финансовых целей с добровольным % от дохода.
class GoalsPanel extends ConsumerWidget {
  const GoalsPanel({
    super.key,
    required this.onNotify,
  });

  final ValueChanged<String> onNotify;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final c = context.champColors;
    final state = ref.watch(champStateProvider);
    final goals = state.goals;

    // Суммарно накоплено по всем целям в базовой валюте.
    final totalSavedInBase = goals.fold<double>(
      0.0,
      (sum, g) =>
          sum + state.rates.convert(g.currentAmount, g.currency, state.baseCurrency),
    );

    return ChampCard(
      padding: const EdgeInsets.all(20),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: <Widget>[
          Row(
            children: <Widget>[
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: <Widget>[
                    Text(
                      'ЦЕЛИ (${goals.length})',
                      style: ChampTypography.mono(
                        fontSize: 11.5,
                        fontWeight: FontWeight.w700,
                        letterSpacing: 0.7,
                        color: c.textPrimary,
                      ),
                    ),
                    const SizedBox(height: 3),
                    Text(
                      'Осознанные накопления без скрытых списаний',
                      style: TextStyle(fontSize: 11.5, color: c.textSecondary),
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 8),
              ChampPrimaryButton(
                onPressed: () => showGoalFormModal(
                  context,
                  onNotify: onNotify,
                ),
                minHeight: 34,
                padding: const EdgeInsets.symmetric(
                  horizontal: 11,
                  vertical: 7,
                ),
                child: Text(
                  '+ Новая цель',
                  style: ChampTypography.mono(
                    fontSize: 11,
                    fontWeight: FontWeight.w700,
                    color: c.accentText,
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 16),

          if (goals.isEmpty)
            Container(
              padding: const EdgeInsets.symmetric(vertical: 28, horizontal: 16),
              decoration: BoxDecoration(
                color: c.bgSecondary,
                borderRadius: BorderRadius.circular(8),
                border: Border.all(color: c.border),
              ),
              child: Column(
                children: <Widget>[
                  Text(
                    'Финансовых целей пока нет',
                    style: ChampTypography.mono(
                      fontSize: 12,
                      fontWeight: FontWeight.w600,
                      color: c.textPrimary,
                    ),
                  ),
                  const SizedBox(height: 6),
                  Text(
                    'Создайте цель и укажите желаемый процент от дохода — приложение предложит отложить сумму одним кликом.',
                    textAlign: TextAlign.center,
                    style: TextStyle(fontSize: 11.5, color: c.textSecondary),
                  ),
                ],
              ),
            )
          else
            Column(
              children: <Widget>[
                for (var i = 0; i < goals.length; i++) ...[
                  if (i > 0) const SizedBox(height: 12),
                  _GoalCard(
                    goal: goals[i],
                    linkedAccount: state.accountById(goals[i].linkedAccountId),
                    onContribute: () => showContributeGoalModal(
                      context,
                      goal: goals[i],
                      onNotify: onNotify,
                    ),
                    onEdit: () => showGoalFormModal(
                      context,
                      existing: goals[i],
                      onNotify: onNotify,
                    ),
                    onDelete: () => _confirmDeleteGoal(
                      context,
                      ref,
                      goals[i],
                    ),
                  ),
                ],
              ],
            ),

          if (goals.isNotEmpty) ...[
            const SizedBox(height: 16),
            Container(
              padding: const EdgeInsets.only(top: 12),
              decoration: BoxDecoration(
                border: Border(top: BorderSide(color: c.border)),
              ),
              child: Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: <Widget>[
                  Expanded(
                    child: Text(
                      'Накоплено по целям:',
                      overflow: TextOverflow.ellipsis,
                      style: ChampTypography.mono(
                        fontSize: 11.5,
                        color: c.textSecondary,
                      ),
                    ),
                  ),
                  const SizedBox(width: 8),
                  Text(
                    MoneyFormatter.format(totalSavedInBase, state.baseCurrency),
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
        ],
      ),
    );
  }

  Future<void> _confirmDeleteGoal(
    BuildContext context,
    WidgetRef ref,
    SavingsGoal goal,
  ) async {
    final confirmed = await showDeleteGoalConfirmModal(
      context,
      goal: goal,
    );
    if (confirmed != true) return;
    ref.read(champStateProvider.notifier).deleteGoal(goal.id);
    onNotify('Цель «${goal.title}» удалена');
  }
}

class _GoalCard extends StatelessWidget {
  const _GoalCard({
    required this.goal,
    required this.linkedAccount,
    required this.onContribute,
    required this.onEdit,
    required this.onDelete,
  });

  final SavingsGoal goal;
  final Account? linkedAccount;
  final VoidCallback onContribute;
  final VoidCallback onEdit;
  final VoidCallback onDelete;

  @override
  Widget build(BuildContext context) {
    final c = context.champColors;
    final pct = goal.progressPercent;
    final pctBadge = goal.incomePercent > 0
        ? '${goal.incomePercent % 1 == 0 ? goal.incomePercent.toStringAsFixed(0) : goal.incomePercent.toStringAsFixed(1)}% ОТ ДОХОДА'
        : 'РУЧНОЕ';

    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: c.bgSecondary,
        borderRadius: BorderRadius.circular(8),
        border: Border.all(color: c.border),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: <Widget>[
          Row(
            children: <Widget>[
              Expanded(
                child: Text(
                  goal.title,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 13.5,
                    fontWeight: FontWeight.w700,
                    color: c.textPrimary,
                  ),
                ),
              ),
              const SizedBox(width: 8),
              ChampBadge(
                label: pctBadge,
                inverted: goal.incomePercent > 0,
              ),
            ],
          ),
          const SizedBox(height: 4),
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: <Widget>[
              Expanded(
                child: Text(
                  'Счёт: ${linkedAccount?.name ?? goal.linkedAccountId}',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: ChampTypography.mono(
                    fontSize: 10.5,
                    color: c.textSecondary,
                  ),
                ),
              ),
              const SizedBox(width: 8),
              Text(
                '$pct%',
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
              height: 7,
              width: double.infinity,
              color: c.border,
              alignment: Alignment.centerLeft,
              child: AnimatedFractionallySizedBox(
                duration: const Duration(milliseconds: 300),
                curve: Curves.easeOutCubic,
                widthFactor: (pct / 100).clamp(0.0, 1.0),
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
                  MoneyFormatter.format(goal.currentAmount, goal.currency),
                  overflow: TextOverflow.ellipsis,
                  style: ChampTypography.mono(
                    fontSize: 11.5,
                    fontWeight: FontWeight.w700,
                    color: c.textPrimary,
                  ),
                ),
              ),
              const SizedBox(width: 8),
              Flexible(
                child: Text(
                  'Цель: ${MoneyFormatter.format(goal.targetAmount, goal.currency)}',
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
          const SizedBox(height: 12),
          Row(
            children: <Widget>[
              Expanded(
                child: ChampPrimaryButton(
                  onPressed: onContribute,
                  minHeight: 34,
                  padding: const EdgeInsets.symmetric(
                    horizontal: 10,
                    vertical: 6,
                  ),
                  child: Text(
                    '+ Пополнить',
                    style: ChampTypography.mono(
                      fontSize: 11,
                      fontWeight: FontWeight.w700,
                      color: c.accentText,
                    ),
                  ),
                ),
              ),
              const SizedBox(width: 6),
              Tooltip(
                message: 'Редактировать цель',
                child: ChampOutlineButton(
                  onPressed: onEdit,
                  minHeight: 34,
                  padding: const EdgeInsets.all(7),
                  child: const Icon(Icons.edit_outlined, size: 15),
                ),
              ),
              const SizedBox(width: 6),
              Tooltip(
                message: 'Удалить цель',
                child: ChampOutlineButton(
                  onPressed: onDelete,
                  minHeight: 34,
                  padding: const EdgeInsets.all(7),
                  child: const Icon(Icons.delete_outline_rounded, size: 15),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }
}
