import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/theme/champ_theme.dart';
import '../../core/theme/champ_widgets.dart';
import '../../core/utils/money_formatter.dart';
import '../../models/models.dart';
import '../../services/champ_state_provider.dart';
import '../dashboard/widgets/champ_modals.dart';

/// Статистика расходов по конкретному подразделу внутри раздела.
class SubCategoryExpenseStat {
  const SubCategoryExpenseStat({
    required this.name,
    required this.amountInBase,
    required this.percentOfCategory,
    required this.percentOfTotal,
  });

  final String name;
  final double amountInBase;
  final int percentOfCategory;
  final int percentOfTotal;
}

/// Агрегированная статистика расходов по разделу с вложенным breakdown по подразделам.
class CategoryExpenseBreakdown {
  const CategoryExpenseBreakdown({
    required this.category,
    required this.amountInBase,
    required this.percentOfTotal,
    required this.subCategories,
  });

  final String category;
  final double amountInBase;
  final int percentOfTotal;
  final List<SubCategoryExpenseStat> subCategories;
}

/// Чистый агрегатор двухуровневой аналитики расходов (Раздел -> Подразделы).
class ExpenseAnalyticsAggregator {
  ExpenseAnalyticsAggregator._();

  static const String uncategorizedSubLabel = 'Без подраздела';

  static List<CategoryExpenseBreakdown> buildBreakdown(ChampAppState state) {
    final base = state.baseCurrency;
    final catTotals = <String, double>{};
    final catSubTotals = <String, Map<String, double>>{};
    var totalExpense = 0.0;

    for (final tx in state.transactions) {
      if (tx.type != TransactionType.expense) continue;
      final val = state.rates.convert(tx.amount, tx.currency, base);
      if (val <= 0) continue;

      final cat = tx.category.trim().isEmpty ? 'Другое' : tx.category.trim();
      final rawSub = tx.subCategory?.trim();
      final sub = (rawSub != null && rawSub.isNotEmpty)
          ? rawSub
          : uncategorizedSubLabel;

      catTotals[cat] = (catTotals[cat] ?? 0.0) + val;
      final subMap = catSubTotals.putIfAbsent(cat, () => <String, double>{});
      subMap[sub] = (subMap[sub] ?? 0.0) + val;
      totalExpense += val;
    }

    final sortedCats = catTotals.entries.toList()
      ..sort((a, b) => b.value.compareTo(a.value));

    return sortedCats.map((entry) {
      final catAmount = entry.value;
      final subMap = catSubTotals[entry.key] ?? const <String, double>{};
      final sortedSubs = subMap.entries.toList()
        ..sort((a, b) => b.value.compareTo(a.value));

      final subStats = sortedSubs.map((subEntry) {
        final pctOfCat = catAmount > 0
            ? ((subEntry.value / catAmount) * 100).round()
            : 0;
        final pctOfTotal = totalExpense > 0
            ? ((subEntry.value / totalExpense) * 100).round()
            : 0;
        return SubCategoryExpenseStat(
          name: subEntry.key,
          amountInBase: subEntry.value,
          percentOfCategory: pctOfCat,
          percentOfTotal: pctOfTotal,
        );
      }).toList();

      return CategoryExpenseBreakdown(
        category: entry.key,
        amountInBase: catAmount,
        percentOfTotal:
            totalExpense > 0 ? ((catAmount / totalExpense) * 100).round() : 0,
        subCategories: subStats,
      );
    }).toList();
  }
}

/// Монохромная панель аналитики с 3 вкладками: Расходы (с детализацией по подразделам),
/// Доход / Расход и Структура активов.
class AnalyticsPanel extends ConsumerWidget {
  const AnalyticsPanel({
    super.key,
    this.onNotify,
  });

  final ValueChanged<String>? onNotify;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final c = context.champColors;
    final state = ref.watch(champStateProvider);
    final notifier = ref.read(champStateProvider.notifier);

    return ChampCard(
      padding: const EdgeInsets.all(20),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Wrap(
            alignment: WrapAlignment.spaceBetween,
            crossAxisAlignment: WrapCrossAlignment.center,
            spacing: 12,
            runSpacing: 10,
            children: <Widget>[
              Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: <Widget>[
                  Text(
                    'АНАЛИТИКА И СТРУКТУРА КАПИТАЛА',
                    style: ChampTypography.mono(
                      fontSize: 11,
                      fontWeight: FontWeight.w700,
                      letterSpacing: 0.6,
                      color: c.textPrimary,
                    ),
                  ),
                  const SizedBox(height: 4),
                  Text(
                    'Все значения приведены в эквиваленте ${state.baseCurrency.code}',
                    style: TextStyle(fontSize: 12, color: c.textSecondary),
                  ),
                ],
              ),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: <Widget>[
                  ChampSegmentedControl<AnalyticsTab>(
                    items: AnalyticsTab.values,
                    selected: state.analyticsTab,
                    labelBuilder: (tab) => tab.label,
                    onSelected: notifier.setAnalyticsTab,
                  ),
                  if (state.analyticsTab == AnalyticsTab.categories)
                    ChampOutlineButton(
                      onPressed: () => showCategoriesManagerModal(
                        context,
                        onNotify: onNotify ?? (_) {},
                      ),
                      minHeight: 32,
                      padding: const EdgeInsets.symmetric(
                        horizontal: 10,
                        vertical: 5,
                      ),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: <Widget>[
                          Icon(
                            Icons.account_tree_outlined,
                            size: 14,
                            color: c.textPrimary,
                          ),
                          const SizedBox(width: 5),
                          Text(
                            'Разделы',
                            style: ChampTypography.mono(
                              fontSize: 10.5,
                              color: c.textPrimary,
                            ),
                          ),
                        ],
                      ),
                    ),
                ],
              ),
            ],
          ),
          const SizedBox(height: 20),
          ConstrainedBox(
            constraints: const BoxConstraints(minHeight: 240),
            child: switch (state.analyticsTab) {
              AnalyticsTab.categories => _CategoriesBreakdown(state: state),
              AnalyticsTab.cashflow => _CashflowComparison(state: state),
              AnalyticsTab.allocation => _AssetAllocationDonut(state: state),
            },
          ),
        ],
      ),
    );
  }
}

class _CategoriesBreakdown extends StatefulWidget {
  const _CategoriesBreakdown({required this.state});

  final ChampAppState state;

  @override
  State<_CategoriesBreakdown> createState() => _CategoriesBreakdownState();
}

class _CategoriesBreakdownState extends State<_CategoriesBreakdown> {
  final Set<String> _expandedCategories = <String>{};

  void _toggleCategory(String category) {
    setState(() {
      if (_expandedCategories.contains(category)) {
        _expandedCategories.remove(category);
      } else {
        _expandedCategories.add(category);
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    final c = context.champColors;
    final base = widget.state.baseCurrency;
    final breakdown = ExpenseAnalyticsAggregator.buildBreakdown(widget.state);

    if (breakdown.isEmpty) {
      return Center(
        child: Text(
          'Нет данных о расходах',
          style: ChampTypography.mono(fontSize: 12, color: c.textSecondary),
        ),
      );
    }

    return Column(
      mainAxisAlignment: MainAxisAlignment.center,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: <Widget>[
        Padding(
          padding: const EdgeInsets.only(bottom: 10),
          child: Text(
            'Нажмите на раздел, чтобы раскрыть детализацию по подразделам',
            style: TextStyle(fontSize: 11, color: c.textSecondary),
          ),
        ),
        for (var i = 0; i < breakdown.length; i++) ...[
          if (i > 0) const SizedBox(height: 10),
          _ExpandableCategoryCard(
            item: breakdown[i],
            baseCurrency: base,
            opacity: (1.0 - i * 0.14).clamp(0.28, 1.0),
            isExpanded: _expandedCategories.contains(breakdown[i].category),
            onToggle: () => _toggleCategory(breakdown[i].category),
          ),
        ],
      ],
    );
  }
}

class _ExpandableCategoryCard extends StatelessWidget {
  const _ExpandableCategoryCard({
    required this.item,
    required this.baseCurrency,
    required this.opacity,
    required this.isExpanded,
    required this.onToggle,
  });

  final CategoryExpenseBreakdown item;
  final ChampCurrency baseCurrency;
  final double opacity;
  final bool isExpanded;
  final VoidCallback onToggle;

  @override
  Widget build(BuildContext context) {
    final c = context.champColors;
    final formattedTotal = MoneyFormatter.format(item.amountInBase, baseCurrency);
    final subCount = item.subCategories.length;

    return Container(
      decoration: BoxDecoration(
        color: isExpanded ? c.bgSecondary : Colors.transparent,
        borderRadius: BorderRadius.circular(8),
        border: Border.all(
          color: isExpanded ? c.borderStrong.withOpacity(0.45) : c.border,
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: <Widget>[
          InkWell(
            onTap: onToggle,
            borderRadius: BorderRadius.circular(7),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: <Widget>[
                  Row(
                    crossAxisAlignment: CrossAxisAlignment.center,
                    children: <Widget>[
                      Icon(
                        isExpanded
                            ? Icons.keyboard_arrow_up_rounded
                            : Icons.keyboard_arrow_down_rounded,
                        size: 16,
                        color: c.textSecondary,
                      ),
                      const SizedBox(width: 6),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: <Widget>[
                            Text(
                              item.category,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: ChampTypography.mono(
                                fontSize: 12,
                                fontWeight: FontWeight.w600,
                                color: c.textPrimary,
                              ),
                            ),
                            if (subCount > 0)
                              Text(
                                'Подразделов: $subCount',
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: ChampTypography.mono(
                                  fontSize: 9.5,
                                  color: c.textSecondary,
                                ),
                              ),
                          ],
                        ),
                      ),
                      const SizedBox(width: 8),
                      Text(
                        '$formattedTotal (${item.percentOfTotal}%)',
                        style: ChampTypography.mono(
                          fontSize: 11.5,
                          fontWeight: FontWeight.w700,
                          color: c.textPrimary,
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 7),
                  ClipRRect(
                    borderRadius: BorderRadius.circular(3),
                    child: Container(
                      height: 8,
                      width: double.infinity,
                      color: c.border,
                      alignment: Alignment.centerLeft,
                      child: AnimatedFractionallySizedBox(
                        duration: const Duration(milliseconds: 360),
                        curve: Curves.easeOutCubic,
                        widthFactor: (item.percentOfTotal / 100).clamp(0.0, 1.0),
                        child: Container(
                          color: c.textPrimary.withOpacity(opacity),
                        ),
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),

          // Вложенная детализация по подразделам
          AnimatedCrossFade(
            duration: const Duration(milliseconds: 220),
            firstCurve: Curves.easeOutCubic,
            secondCurve: Curves.easeOutCubic,
            crossFadeState: isExpanded
                ? CrossFadeState.showSecond
                : CrossFadeState.showFirst,
            firstChild: const SizedBox.shrink(),
            secondChild: Container(
              padding: const EdgeInsets.fromLTRB(16, 4, 12, 12),
              decoration: BoxDecoration(
                border: Border(top: BorderSide(color: c.border)),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: <Widget>[
                  for (var j = 0; j < item.subCategories.length; j++) ...[
                    if (j > 0) const SizedBox(height: 8),
                    _SubCategoryRow(
                      stat: item.subCategories[j],
                      baseCurrency: baseCurrency,
                      opacity: (0.85 - j * 0.14).clamp(0.25, 0.85),
                    ),
                  ],
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _SubCategoryRow extends StatelessWidget {
  const _SubCategoryRow({
    required this.stat,
    required this.baseCurrency,
    required this.opacity,
  });

  final SubCategoryExpenseStat stat;
  final ChampCurrency baseCurrency;
  final double opacity;

  @override
  Widget build(BuildContext context) {
    final c = context.champColors;
    final formatted = MoneyFormatter.format(stat.amountInBase, baseCurrency);

    return Container(
      padding: const EdgeInsets.only(left: 10),
      decoration: BoxDecoration(
        border: Border(left: BorderSide(color: c.borderStrong.withOpacity(0.45), width: 1.5)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Row(
            children: <Widget>[
              Expanded(
                child: Text(
                  stat.name,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: ChampTypography.mono(
                    fontSize: 11,
                    color: c.textPrimary,
                  ),
                ),
              ),
              const SizedBox(width: 8),
              Text(
                '$formatted (${stat.percentOfCategory}%)',
                style: ChampTypography.mono(
                  fontSize: 11,
                  color: c.textSecondary,
                ),
              ),
            ],
          ),
          const SizedBox(height: 4),
          ClipRRect(
            borderRadius: BorderRadius.circular(2),
            child: Container(
              height: 5,
              width: double.infinity,
              color: c.border,
              alignment: Alignment.centerLeft,
              child: AnimatedFractionallySizedBox(
                duration: const Duration(milliseconds: 300),
                curve: Curves.easeOutCubic,
                widthFactor: (stat.percentOfCategory / 100).clamp(0.0, 1.0),
                child: Container(
                  color: c.textPrimary.withOpacity(opacity),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _CashflowComparison extends StatelessWidget {
  const _CashflowComparison({required this.state});

  final ChampAppState state;

  @override
  Widget build(BuildContext context) {
    final c = context.champColors;
    final base = state.baseCurrency;
    double totalIncome = 0;
    double totalExpense = 0;

    for (final tx in state.transactions) {
      final val = state.rates.convert(tx.amount, tx.currency, base);
      if (tx.type == TransactionType.income) totalIncome += val;
      if (tx.type == TransactionType.expense) totalExpense += val;
    }

    final maxVal = math.max(math.max(totalIncome, totalExpense), 1.0);
    final incRatio = (totalIncome / maxVal).clamp(0.0, 1.0);
    final expRatio = (totalExpense / maxVal).clamp(0.0, 1.0);
    final netFlow = totalIncome - totalExpense;

    final bars = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisAlignment: MainAxisAlignment.center,
      children: <Widget>[
        _CashflowBar(
          label: 'Поступления (Доходы)',
          valueText: '+${MoneyFormatter.format(totalIncome, base)}',
          ratio: incRatio,
          fillColor: c.textPrimary,
        ),
        const SizedBox(height: 18),
        _CashflowBar(
          label: 'Траты (Расходы)',
          valueText: '−${MoneyFormatter.format(totalExpense, base)}',
          ratio: expRatio,
          fillColor: c.textSecondary,
        ),
      ],
    );

    final summaryBox = Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: c.bgSecondary,
        borderRadius: BorderRadius.circular(8),
        border: Border.all(color: c.border),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisAlignment: MainAxisAlignment.center,
        children: <Widget>[
          Text(
            'ЧИСТЫЙ ДЕНЕЖНЫЙ ПОТОК',
            style: ChampTypography.mono(
              fontSize: 11,
              color: c.textSecondary,
            ),
          ),
          const SizedBox(height: 6),
          Text(
            '${netFlow >= 0 ? '+' : ''}${MoneyFormatter.format(netFlow, base)}',
            style: ChampTypography.mono(
              fontSize: 22,
              fontWeight: FontWeight.w700,
              color: c.textPrimary,
            ),
          ),
          const SizedBox(height: 8),
          Text(
            netFlow >= 0
                ? 'Положительный баланс: ваши доходы превышают расходы.'
                : 'Внимание: расходы превышают текущие поступления.',
            style: TextStyle(fontSize: 12, color: c.textSecondary),
          ),
        ],
      ),
    );

    return LayoutBuilder(
      builder: (context, constraints) {
        if (constraints.maxWidth < 520) {
          return Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: <Widget>[
              bars,
              const SizedBox(height: 16),
              summaryBox,
            ],
          );
        }
        return Row(
          crossAxisAlignment: CrossAxisAlignment.center,
          children: <Widget>[
            Expanded(child: bars),
            const SizedBox(width: 20),
            Expanded(child: summaryBox),
          ],
        );
      },
    );
  }
}

class _CashflowBar extends StatelessWidget {
  const _CashflowBar({
    required this.label,
    required this.valueText,
    required this.ratio,
    required this.fillColor,
  });

  final String label;
  final String valueText;
  final double ratio;
  final Color fillColor;

  @override
  Widget build(BuildContext context) {
    final c = context.champColors;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: <Widget>[
        Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: <Widget>[
            Text(
              label,
              style: ChampTypography.mono(fontSize: 12, color: c.textPrimary),
            ),
            Text(
              valueText,
              style: ChampTypography.mono(
                fontSize: 12,
                fontWeight: FontWeight.w700,
                color: c.textPrimary,
              ),
            ),
          ],
        ),
        const SizedBox(height: 8),
        Container(
          height: 24,
          width: double.infinity,
          padding: const EdgeInsets.all(2),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(4),
            border: Border.all(color: c.border),
          ),
          alignment: Alignment.centerLeft,
          child: AnimatedFractionallySizedBox(
            duration: const Duration(milliseconds: 420),
            curve: Curves.easeOutCubic,
            widthFactor: ratio,
            child: Container(
              decoration: BoxDecoration(
                color: fillColor,
                borderRadius: BorderRadius.circular(2),
              ),
            ),
          ),
        ),
      ],
    );
  }
}

class _AssetAllocationDonut extends StatelessWidget {
  const _AssetAllocationDonut({required this.state});

  final ChampAppState state;

  static const List<double> _opacities = <double>[1.0, 0.65, 0.4, 0.2];

  @override
  Widget build(BuildContext context) {
    final c = context.champColors;
    final base = state.baseCurrency;
    final totals = <ChampCurrency, double>{};
    double sumAll = 0;

    for (final acc in state.accounts) {
      final effective = math.max(0.0, acc.ownFunds);
      final inBase = state.rates.convert(effective, acc.currency, base);
      if (inBase > 0) {
        totals[acc.currency] = (totals[acc.currency] ?? 0) + inBase;
        sumAll += inBase;
      }
    }

    final entries = totals.entries.toList()
      ..sort((a, b) => b.value.compareTo(a.value));

    if (entries.isEmpty || sumAll <= 0) {
      return Center(
        child: Text(
          'Нет активов для отображения',
          style: ChampTypography.mono(fontSize: 12, color: c.textSecondary),
        ),
      );
    }

    final segments = <_DonutSegment>[
      for (var i = 0; i < entries.length; i++)
        _DonutSegment(
          fraction: entries[i].value / sumAll,
          opacity: _opacities[i % _opacities.length],
        ),
    ];

    final donut = SizedBox(
      width: 156,
      height: 156,
      child: CustomPaint(
        painter: _MonochromeDonutPainter(
          segments: segments,
          trackColor: c.border,
          strokeColor: c.textPrimary,
        ),
      ),
    );

    final legend = Column(
      mainAxisSize: MainAxisSize.min,
      children: <Widget>[
        for (var i = 0; i < entries.length; i++) ...[
          if (i > 0) const SizedBox(height: 10),
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: <Widget>[
              Row(
                mainAxisSize: MainAxisSize.min,
                children: <Widget>[
                  Container(
                    width: 12,
                    height: 12,
                    decoration: BoxDecoration(
                      color: c.textPrimary.withOpacity(
                        _opacities[i % _opacities.length],
                      ),
                      borderRadius: BorderRadius.circular(2),
                    ),
                  ),
                  const SizedBox(width: 8),
                  Text(
                    entries[i].key.code,
                    style: ChampTypography.mono(
                      fontSize: 12,
                      fontWeight: FontWeight.w600,
                      color: c.textPrimary,
                    ),
                  ),
                ],
              ),
              Text(
                '${MoneyFormatter.format(entries[i].value, base)} '
                '(${((entries[i].value / sumAll) * 100).round()}%)',
                style: ChampTypography.mono(
                  fontSize: 12,
                  color: c.textPrimary,
                ),
              ),
            ],
          ),
        ],
      ],
    );

    return LayoutBuilder(
      builder: (context, constraints) {
        if (constraints.maxWidth < 460) {
          return Column(
            children: <Widget>[
              donut,
              const SizedBox(height: 20),
              legend,
            ],
          );
        }
        return Row(
          children: <Widget>[
            donut,
            const SizedBox(width: 28),
            Expanded(child: legend),
          ],
        );
      },
    );
  }
}

class _DonutSegment {
  const _DonutSegment({required this.fraction, required this.opacity});

  final double fraction;
  final double opacity;
}

class _MonochromeDonutPainter extends CustomPainter {
  const _MonochromeDonutPainter({
    required this.segments,
    required this.trackColor,
    required this.strokeColor,
  });

  final List<_DonutSegment> segments;
  final Color trackColor;
  final Color strokeColor;

  @override
  void paint(Canvas canvas, Size size) {
    const strokeWidth = 22.0;
    final center = Offset(size.width / 2, size.height / 2);
    final radius = (math.min(size.width, size.height) - strokeWidth) / 2;
    final rect = Rect.fromCircle(center: center, radius: radius);

    final trackPaint = Paint()
      ..color = trackColor
      ..style = PaintingStyle.stroke
      ..strokeWidth = strokeWidth;
    canvas.drawCircle(center, radius, trackPaint);

    var startAngle = -math.pi / 2;
    for (final segment in segments) {
      final sweepAngle = segment.fraction * 2 * math.pi;
      final paint = Paint()
        ..color = strokeColor.withOpacity(segment.opacity)
        ..style = PaintingStyle.stroke
        ..strokeWidth = strokeWidth;
      canvas.drawArc(rect, startAngle, sweepAngle, false, paint);
      startAngle += sweepAngle;
    }
  }

  @override
  bool shouldRepaint(covariant _MonochromeDonutPainter oldDelegate) {
    return oldDelegate.segments != segments ||
        oldDelegate.trackColor != trackColor ||
        oldDelegate.strokeColor != strokeColor;
  }
}
