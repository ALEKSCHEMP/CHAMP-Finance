import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/theme/champ_theme.dart';
import '../../core/theme/champ_widgets.dart';
import '../../core/utils/money_formatter.dart';
import '../../models/models.dart';
import '../../services/champ_state_provider.dart';

/// Monochrome analytics panel with 3 tabs: Categories, Cashflow, Currency Allocation Donut.
class AnalyticsPanel extends ConsumerWidget {
  const AnalyticsPanel({super.key});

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
              ChampSegmentedControl<AnalyticsTab>(
                items: AnalyticsTab.values,
                selected: state.analyticsTab,
                labelBuilder: (tab) => tab.label,
                onSelected: notifier.setAnalyticsTab,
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

class _CategoriesBreakdown extends StatelessWidget {
  const _CategoriesBreakdown({required this.state});

  final ChampAppState state;

  @override
  Widget build(BuildContext context) {
    final c = context.champColors;
    final base = state.baseCurrency;
    final catMap = <String, double>{};
    double totalExpense = 0;

    for (final tx in state.transactions) {
      if (tx.type != TransactionType.expense) continue;
      final val = state.rates.convert(tx.amount, tx.currency, base);
      catMap[tx.category] = (catMap[tx.category] ?? 0) + val;
      totalExpense += val;
    }

    final sorted = catMap.entries.toList()
      ..sort((a, b) => b.value.compareTo(a.value));

    if (sorted.isEmpty) {
      return Center(
        child: Text(
          'Нет данных о расходах',
          style: ChampTypography.mono(fontSize: 12, color: c.textSecondary),
        ),
      );
    }

    return Column(
      mainAxisAlignment: MainAxisAlignment.center,
      children: <Widget>[
        for (var i = 0; i < sorted.length; i++) ...[
          if (i > 0) const SizedBox(height: 12),
          _CategoryBarRow(
            category: sorted[i].key,
            formattedAmount: MoneyFormatter.format(sorted[i].value, base),
            percent: totalExpense > 0
                ? ((sorted[i].value / totalExpense) * 100).round()
                : 0,
            opacity: (1.0 - i * 0.14).clamp(0.25, 1.0),
          ),
        ],
      ],
    );
  }
}

class _CategoryBarRow extends StatelessWidget {
  const _CategoryBarRow({
    required this.category,
    required this.formattedAmount,
    required this.percent,
    required this.opacity,
  });

  final String category;
  final String formattedAmount;
  final int percent;
  final double opacity;

  @override
  Widget build(BuildContext context) {
    final c = context.champColors;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: <Widget>[
        Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: <Widget>[
            Expanded(
              child: Text(
                category,
                overflow: TextOverflow.ellipsis,
                style: ChampTypography.mono(fontSize: 12, color: c.textPrimary),
              ),
            ),
            const SizedBox(width: 8),
            Text(
              '$formattedAmount ($percent%)',
              style: ChampTypography.mono(fontSize: 12, color: c.textPrimary),
            ),
          ],
        ),
        const SizedBox(height: 6),
        ClipRRect(
          borderRadius: BorderRadius.circular(3),
          child: Container(
            height: 10,
            width: double.infinity,
            color: c.border,
            alignment: Alignment.centerLeft,
            child: AnimatedFractionallySizedBox(
              duration: const Duration(milliseconds: 420),
              curve: Curves.easeOutCubic,
              widthFactor: (percent / 100).clamp(0.0, 1.0),
              child: Container(
                color: c.textPrimary.withValues(alpha: opacity),
              ),
            ),
          ),
        ),
      ],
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
                      color: c.textPrimary.withValues(
                        alpha: _opacities[i % _opacities.length],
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
        ..color = strokeColor.withValues(alpha: segment.opacity)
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
