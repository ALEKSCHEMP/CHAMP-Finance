import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../../core/theme/champ_theme.dart';
import '../../../core/theme/champ_widgets.dart';
import '../../../core/utils/money_formatter.dart';
import '../../../models/models.dart';
import '../../../services/champ_state_provider.dart';

/// Карточка чистого капитала (Net Worth) с переключателем базовой валюты,
/// строкой источника/статуса курсов валют и кнопками быстрых операций.
class NetWorthCard extends ConsumerWidget {
  const NetWorthCard({
    super.key,
    required this.onAddExpense,
    required this.onAddIncome,
    required this.onTransfer,
    required this.onRefreshRates,
  });

  final VoidCallback onAddExpense;
  final VoidCallback onAddIncome;
  final VoidCallback onTransfer;
  final VoidCallback onRefreshRates;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final c = context.champColors;
    final state = ref.watch(champStateProvider);
    final syncState = ref.watch(ratesSyncStateProvider);
    final notifier = ref.read(champStateProvider.notifier);
    final base = state.baseCurrency;

    return ChampCard(
      padding: const EdgeInsets.all(20),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        children: <Widget>[
          Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: <Widget>[
              Wrap(
                alignment: WrapAlignment.spaceBetween,
                crossAxisAlignment: WrapCrossAlignment.center,
                spacing: 8,
                runSpacing: 8,
                children: <Widget>[
                  Text(
                    'ЧИСТЫЙ КАПИТАЛ (NET WORTH)',
                    style: ChampTypography.mono(
                      fontSize: 11,
                      letterSpacing: 0.6,
                      color: c.textSecondary,
                    ),
                  ),
                  ChampSegmentedControl<ChampCurrency>(
                    items: ChampCurrency.values,
                    selected: base,
                    labelBuilder: (curr) => curr.code,
                    onSelected: notifier.setBaseCurrency,
                  ),
                ],
              ),
              const SizedBox(height: 14),
              FittedBox(
                fit: BoxFit.scaleDown,
                alignment: Alignment.centerLeft,
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.baseline,
                  textBaseline: TextBaseline.alphabetic,
                  children: <Widget>[
                    Text(
                      MoneyFormatter.format(
                        state.netWorthInBase,
                        base,
                        showSymbol: false,
                      ),
                      style: ChampTypography.mono(
                        fontSize: 34,
                        fontWeight: FontWeight.w700,
                        letterSpacing: -1.0,
                        color: c.textPrimary,
                      ),
                    ),
                    const SizedBox(width: 8),
                    Text(
                      base.symbol,
                      style: ChampTypography.mono(
                        fontSize: 19,
                        fontWeight: FontWeight.w600,
                        color: c.textSecondary,
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 12),
              Wrap(
                spacing: 16,
                runSpacing: 6,
                children: <Widget>[
                  _MetricInline(
                    label: 'Активы:',
                    value: MoneyFormatter.format(state.totalAssetsInBase, base),
                  ),
                  _MetricInline(
                    label: 'Кредитный долг:',
                    value: MoneyFormatter.format(state.totalDebtInBase, base),
                  ),
                ],
              ),
              const SizedBox(height: 12),

              // Монохромный индикатор источника и времени последнего обновления курсов
              Container(
                padding: const EdgeInsets.symmetric(
                  horizontal: 10,
                  vertical: 6,
                ),
                decoration: BoxDecoration(
                  color: c.bgSecondary,
                  borderRadius: BorderRadius.circular(6),
                  border: Border.all(color: c.border),
                ),
                child: Row(
                  children: <Widget>[
                    Icon(
                      state.rates.isOfflineCache
                          ? Icons.cloud_off_outlined
                          : Icons.check_circle_outline_rounded,
                      size: 13,
                      color: state.rates.isOfflineCache
                          ? c.textSecondary
                          : c.textPrimary,
                    ),
                    const SizedBox(width: 6),
                    Expanded(
                      child: Text(
                        'Курсы: ${state.rates.statusBadgeText}',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: ChampTypography.mono(
                          fontSize: 10.5,
                          color: c.textSecondary,
                        ),
                      ),
                    ),
                    const SizedBox(width: 6),
                    InkWell(
                      onTap: syncState.isRefreshing ? null : onRefreshRates,
                      borderRadius: BorderRadius.circular(4),
                      child: Padding(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 6,
                          vertical: 2,
                        ),
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: <Widget>[
                            if (syncState.isRefreshing)
                              SizedBox(
                                width: 11,
                                height: 11,
                                child: CircularProgressIndicator(
                                  strokeWidth: 1.5,
                                  color: c.textPrimary,
                                ),
                              )
                            else
                              Icon(
                                Icons.sync_rounded,
                                size: 12,
                                color: c.textPrimary,
                              ),
                            const SizedBox(width: 4),
                            Text(
                              syncState.isRefreshing ? '...' : 'Обновить',
                              style: ChampTypography.mono(
                                fontSize: 10.5,
                                fontWeight: FontWeight.w600,
                                color: c.textPrimary,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
          const SizedBox(height: 18),
          Row(
            children: <Widget>[
              Expanded(
                child: ChampPrimaryButton(
                  onPressed: onAddExpense,
                  padding: const EdgeInsets.symmetric(
                    horizontal: 8,
                    vertical: 12,
                  ),
                  child: const Text(
                    '− Расход',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: ChampOutlineButton(
                  onPressed: onAddIncome,
                  padding: const EdgeInsets.symmetric(
                    horizontal: 8,
                    vertical: 12,
                  ),
                  child: const Text(
                    '+ Доход',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: ChampOutlineButton(
                  onPressed: onTransfer,
                  padding: const EdgeInsets.symmetric(
                    horizontal: 8,
                    vertical: 12,
                  ),
                  child: const Text(
                    '⇄ Перевод',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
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

class _MetricInline extends StatelessWidget {
  const _MetricInline({required this.label, required this.value});

  final String label;
  final String value;

  @override
  Widget build(BuildContext context) {
    final c = context.champColors;
    return RichText(
      text: TextSpan(
        style: ChampTypography.mono(fontSize: 12, color: c.textSecondary),
        children: <InlineSpan>[
          TextSpan(text: '$label '),
          TextSpan(
            text: value,
            style: ChampTypography.mono(
              fontSize: 12,
              fontWeight: FontWeight.w700,
              color: c.textPrimary,
            ),
          ),
        ],
      ),
    );
  }
}
