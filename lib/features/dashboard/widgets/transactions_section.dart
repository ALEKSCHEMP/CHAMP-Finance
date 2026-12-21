import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/theme/champ_theme.dart';
import '../../../core/theme/champ_widgets.dart';
import '../../../core/utils/money_formatter.dart';
import '../../../models/models.dart';
import '../../../services/champ_state_provider.dart';

/// Filterable transaction history with responsive desktop table and mobile card list.
class TransactionsSection extends ConsumerStatefulWidget {
  const TransactionsSection({
    super.key,
    required this.onNotify,
  });

  final ValueChanged<String> onNotify;

  @override
  ConsumerState<TransactionsSection> createState() =>
      _TransactionsSectionState();
}

class _TransactionsSectionState extends ConsumerState<TransactionsSection> {
  String _search = '';
  String _accountFilter = 'all';
  String _categoryFilter = 'all';

  @override
  Widget build(BuildContext context) {
    final c = context.champColors;
    final state = ref.watch(champStateProvider);
    final notifier = ref.read(champStateProvider.notifier);

    final filtered = state.transactions.where((tx) {
      final q = _search.toLowerCase();
      final matchSearch = q.isEmpty ||
          tx.description.toLowerCase().contains(q) ||
          tx.category.toLowerCase().contains(q) ||
          (tx.subCategory?.toLowerCase().contains(q) ?? false);
      final matchAcc = _accountFilter == 'all' ||
          tx.accountId == _accountFilter ||
          tx.toAccountId == _accountFilter;
      final matchCat =
          _categoryFilter == 'all' || tx.category == _categoryFilter;
      return matchSearch && matchAcc && matchCat;
    }).toList();

    final categories = state.allFilterCategories;
    final activeCategoryFilter =
        (_categoryFilter == 'all' || categories.contains(_categoryFilter))
            ? _categoryFilter
            : 'all';

    return ChampCard(
      padding: const EdgeInsets.all(20),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          // Header + Filters
          Wrap(
            alignment: WrapAlignment.spaceBetween,
            crossAxisAlignment: WrapCrossAlignment.center,
            spacing: 12,
            runSpacing: 12,
            children: <Widget>[
              Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: <Widget>[
                  Text(
                    'ИСТОРИЯ ТРАНЗАКЦИЙ',
                    style: ChampTypography.mono(
                      fontSize: 12,
                      fontWeight: FontWeight.w700,
                      letterSpacing: 0.7,
                      color: c.textPrimary,
                    ),
                  ),
                  const SizedBox(height: 3),
                  Text(
                    'Журнал всех расходов, поступлений, переводов и пополнений целей',
                    style: TextStyle(fontSize: 12, color: c.textSecondary),
                  ),
                ],
              ),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: <Widget>[
                  SizedBox(
                    width: 190,
                    child: TextField(
                      onChanged: (v) => setState(() => _search = v),
                      style: TextStyle(fontSize: 12.5, color: c.textPrimary),
                      decoration: const InputDecoration(
                        hintText: 'Поиск по описанию...',
                        isDense: true,
                        contentPadding: EdgeInsets.symmetric(
                          horizontal: 10,
                          vertical: 9,
                        ),
                      ),
                    ),
                  ),
                  _FilterDropdown(
                    value: _accountFilter,
                    items: <DropdownMenuItem<String>>[
                      const DropdownMenuItem(
                        value: 'all',
                        child: Text('Все счета'),
                      ),
                      for (final acc in state.accounts)
                        DropdownMenuItem(
                          value: acc.id,
                          child: Text(acc.name),
                        ),
                    ],
                    onChanged: (val) {
                      if (val != null) setState(() => _accountFilter = val);
                    },
                  ),
                  _FilterDropdown(
                    value: activeCategoryFilter,
                    items: <DropdownMenuItem<String>>[
                      const DropdownMenuItem(
                        value: 'all',
                        child: Text('Все категории'),
                      ),
                      for (final cat in categories)
                        DropdownMenuItem(
                          value: cat,
                          child: Text(cat),
                        ),
                    ],
                    onChanged: (val) {
                      if (val != null) setState(() => _categoryFilter = val);
                    },
                  ),
                ],
              ),
            ],
          ),
          const SizedBox(height: 16),

          if (filtered.isEmpty)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 32),
              child: Center(
                child: Text(
                  'Транзакции по выбранным фильтрам не найдены.',
                  style: ChampTypography.mono(
                    fontSize: 12,
                    color: c.textSecondary,
                  ),
                ),
              ),
            )
          else
            LayoutBuilder(
              builder: (context, constraints) {
                final isDesktop = constraints.maxWidth >= 720;
                if (isDesktop) {
                  return _DesktopTxTable(
                    transactions: filtered,
                    state: state,
                    onDelete: (tx) {
                      notifier.deleteTransaction(tx.id);
                      widget.onNotify(
                        'Транзакция удалена, баланс скорректирован',
                      );
                    },
                  );
                }
                return _MobileTxList(
                  transactions: filtered,
                  state: state,
                  onDelete: (tx) {
                    notifier.deleteTransaction(tx.id);
                    widget.onNotify(
                      'Транзакция удалена, баланс скорректирован',
                    );
                  },
                );
              },
            ),
        ],
      ),
    );
  }
}

class _FilterDropdown extends StatelessWidget {
  const _FilterDropdown({
    required this.value,
    required this.items,
    required this.onChanged,
  });

  final String value;
  final List<DropdownMenuItem<String>> items;
  final ValueChanged<String?> onChanged;

  @override
  Widget build(BuildContext context) {
    final c = context.champColors;
    return Container(
      constraints: const BoxConstraints(maxWidth: 210),
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 3),
      decoration: BoxDecoration(
        color: c.bgSecondary,
        borderRadius: BorderRadius.circular(7),
        border: Border.all(color: c.border),
      ),
      child: DropdownButtonHideUnderline(
        child: DropdownButton<String>(
          value: value,
          isDense: true,
          isExpanded: true,
          dropdownColor: c.bgPrimary,
          style: ChampTypography.mono(fontSize: 11.5, color: c.textPrimary),
          items: items,
          onChanged: onChanged,
        ),
      ),
    );
  }
}

String _formatAccountLabel(Transaction tx, ChampAppState state) {
  final acc = state.accountById(tx.accountId);
  final toAcc =
      tx.toAccountId != null ? state.accountById(tx.toAccountId!) : null;
  if (toAcc != null) {
    return '${acc?.name ?? tx.accountId} → ${toAcc.name}';
  }
  return acc?.name ?? tx.accountId;
}

String _formatAmountDisplay(Transaction tx) {
  final prefix = switch (tx.type) {
    TransactionType.income => '+',
    TransactionType.expense => '−',
    TransactionType.transfer => '⇄ ',
  };
  var result = '$prefix${MoneyFormatter.format(tx.amount, tx.currency)}';
  if (tx.type == TransactionType.transfer &&
      tx.convertedAmount != null &&
      tx.toCurrency != null &&
      tx.currency != tx.toCurrency) {
    result += ' (${MoneyFormatter.format(tx.convertedAmount!, tx.toCurrency!)})';
  }
  return result;
}

class _DesktopTxTable extends StatelessWidget {
  const _DesktopTxTable({
    required this.transactions,
    required this.state,
    required this.onDelete,
  });

  final List<Transaction> transactions;
  final ChampAppState state;
  final ValueChanged<Transaction> onDelete;

  @override
  Widget build(BuildContext context) {
    final c = context.champColors;
    return Column(
      children: <Widget>[
        Container(
          padding: const EdgeInsets.symmetric(vertical: 10, horizontal: 6),
          decoration: BoxDecoration(
            border: Border(bottom: BorderSide(color: c.border)),
          ),
          child: Row(
            children: <Widget>[
              SizedBox(
                width: 96,
                child: Text(
                  'ДАТА',
                  style: ChampTypography.mono(
                    fontSize: 10.5,
                    color: c.textSecondary,
                  ),
                ),
              ),
              Expanded(
                flex: 3,
                child: Text(
                  'ОПИСАНИЕ',
                  style: ChampTypography.mono(
                    fontSize: 10.5,
                    color: c.textSecondary,
                  ),
                ),
              ),
              Expanded(
                flex: 2,
                child: Text(
                  'КАТЕГОРИЯ',
                  style: ChampTypography.mono(
                    fontSize: 10.5,
                    color: c.textSecondary,
                  ),
                ),
              ),
              Expanded(
                flex: 2,
                child: Text(
                  'СЧЕТ',
                  style: ChampTypography.mono(
                    fontSize: 10.5,
                    color: c.textSecondary,
                  ),
                ),
              ),
              Expanded(
                flex: 2,
                child: Text(
                  'СУММА',
                  textAlign: TextAlign.right,
                  style: ChampTypography.mono(
                    fontSize: 10.5,
                    color: c.textSecondary,
                  ),
                ),
              ),
              const SizedBox(width: 36),
            ],
          ),
        ),
        for (final tx in transactions)
          Container(
            padding: const EdgeInsets.symmetric(vertical: 11, horizontal: 6),
            decoration: BoxDecoration(
              border: Border(bottom: BorderSide(color: c.border)),
            ),
            child: Row(
              children: <Widget>[
                SizedBox(
                  width: 96,
                  child: Text(
                    tx.date,
                    style: ChampTypography.mono(
                      fontSize: 11.5,
                      color: c.textSecondary,
                    ),
                  ),
                ),
                Expanded(
                  flex: 3,
                  child: Text(
                    tx.description,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 13.5,
                      fontWeight: FontWeight.w500,
                      color: c.textPrimary,
                    ),
                  ),
                ),
                Expanded(
                  flex: 2,
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisSize: MainAxisSize.min,
                    children: <Widget>[
                      ChampBadge(
                        label: tx.category,
                        inverted: tx.type == TransactionType.income,
                      ),
                      if (tx.subCategory != null &&
                          tx.subCategory!.trim().isNotEmpty) ...[
                        const SizedBox(height: 3),
                        Text(
                          '↳ ${tx.subCategory!}',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: ChampTypography.mono(
                            fontSize: 10,
                            color: c.textSecondary,
                          ),
                        ),
                      ],
                    ],
                  ),
                ),
                Expanded(
                  flex: 2,
                  child: Text(
                    _formatAccountLabel(tx, state),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: ChampTypography.mono(
                      fontSize: 11.5,
                      color: c.textSecondary,
                    ),
                  ),
                ),
                Expanded(
                  flex: 2,
                  child: Text(
                    _formatAmountDisplay(tx),
                    textAlign: TextAlign.right,
                    style: ChampTypography.mono(
                      fontSize: 13,
                      fontWeight: FontWeight.w700,
                      color: c.textPrimary,
                    ),
                  ),
                ),
                SizedBox(
                  width: 36,
                  child: IconButton(
                    tooltip: 'Удалить операцию',
                    onPressed: () => onDelete(tx),
                    icon: Icon(
                      Icons.close_rounded,
                      size: 16,
                      color: c.textSecondary,
                    ),
                    padding: EdgeInsets.zero,
                    constraints: const BoxConstraints(
                      minWidth: 32,
                      minHeight: 32,
                    ),
                  ),
                ),
              ],
            ),
          ),
      ],
    );
  }
}

class _MobileTxList extends StatelessWidget {
  const _MobileTxList({
    required this.transactions,
    required this.state,
    required this.onDelete,
  });

  final List<Transaction> transactions;
  final ChampAppState state;
  final ValueChanged<Transaction> onDelete;

  @override
  Widget build(BuildContext context) {
    final c = context.champColors;
    return Column(
      children: <Widget>[
        for (final tx in transactions)
          Container(
            padding: const EdgeInsets.symmetric(vertical: 12),
            decoration: BoxDecoration(
              border: Border(bottom: BorderSide(color: c.border)),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: <Widget>[
                    Expanded(
                      child: Text(
                        tx.description,
                        style: TextStyle(
                          fontSize: 13.5,
                          fontWeight: FontWeight.w600,
                          color: c.textPrimary,
                        ),
                      ),
                    ),
                    const SizedBox(width: 8),
                    Text(
                      _formatAmountDisplay(tx),
                      style: ChampTypography.mono(
                        fontSize: 13,
                        fontWeight: FontWeight.w700,
                        color: c.textPrimary,
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 6),
                Row(
                  children: <Widget>[
                    ChampBadge(
                      label: tx.category,
                      inverted: tx.type == TransactionType.income,
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        tx.subCategory != null && tx.subCategory!.isNotEmpty
                            ? '${tx.subCategory!} • ${_formatAccountLabel(tx, state)} • ${tx.date}'
                            : '${_formatAccountLabel(tx, state)} • ${tx.date}',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: ChampTypography.mono(
                          fontSize: 10.5,
                          color: c.textSecondary,
                        ),
                      ),
                    ),
                    IconButton(
                      tooltip: 'Удалить',
                      onPressed: () => onDelete(tx),
                      icon: Icon(
                        Icons.close_rounded,
                        size: 16,
                        color: c.textSecondary,
                      ),
                      padding: EdgeInsets.zero,
                      constraints: const BoxConstraints(
                        minWidth: 32,
                        minHeight: 32,
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),
      ],
    );
  }
}
