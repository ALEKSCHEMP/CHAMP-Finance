import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/theme/champ_theme.dart';
import '../../../core/theme/champ_widgets.dart';
import '../../../core/utils/money_formatter.dart';
import '../../../models/models.dart';
import '../../../services/champ_state_provider.dart';
import 'champ_modals.dart';

enum _StatementFilter {
  all('Все'),
  expense('Расходы'),
  income('Доходы'),
  transfer('Переводы');

  const _StatementFilter(this.label);

  final String label;
}

/// Открывает развёрнутый монохромный модальный лист детальной выписки по выбранному счёту (88% высоты экрана).
Future<void> showAccountStatementSheet(
  BuildContext context, {
  required String accountId,
  required ValueChanged<Account> onEditAccount,
  required ValueChanged<String> onNotify,
}) {
  return showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    backgroundColor: Colors.transparent,
    barrierColor: Colors.black.withOpacity(0.75),
    builder: (sheetContext) {
      final screenHeight = MediaQuery.of(sheetContext).size.height;
      return SizedBox(
        height: screenHeight * 0.88,
        child: AccountStatementSheet(
          accountId: accountId,
          onEditAccount: onEditAccount,
          onNotify: onNotify,
        ),
      );
    },
  );
}

/// Развёрнутая монохромная выписка по конкретному кошельку / банковской карте.
class AccountStatementSheet extends ConsumerStatefulWidget {
  const AccountStatementSheet({
    super.key,
    required this.accountId,
    required this.onEditAccount,
    required this.onNotify,
  });

  final String accountId;
  final ValueChanged<Account> onEditAccount;
  final ValueChanged<String> onNotify;

  @override
  ConsumerState<AccountStatementSheet> createState() =>
      _AccountStatementSheetState();
}

class _AccountStatementSheetState extends ConsumerState<AccountStatementSheet> {
  _StatementFilter _filter = _StatementFilter.all;

  String _accountTypeLabel(Account account) {
    switch (account.type) {
      case AccountType.card:
        return 'ДЕБЕТОВАЯ';
      case AccountType.credit:
        return 'КРЕДИТКА';
      case AccountType.envelope:
        return 'КОНВЕРТ';
      case AccountType.cash:
        return 'НАЛИЧНЫЕ';
      case AccountType.crypto:
        return 'КРИПТО';
    }
  }

  /// Группирует список транзакций по дате (`YYYY-MM-DD`) с сохранением хронологического порядка.
  List<({String dateKey, String header, List<Transaction> items})>
      _groupByDate(List<Transaction> items) {
    final now = DateTime.now();
    final todayIso = MoneyFormatter.formatIsoDate(now);
    final yesterdayIso = MoneyFormatter.formatIsoDate(
      now.subtract(const Duration(days: 1)),
    );

    final sorted = List<Transaction>.from(items)
      ..sort((a, b) => b.date.compareTo(a.date));

    final groups = <String, List<Transaction>>{};
    for (final tx in sorted) {
      groups.putIfAbsent(tx.date, () => <Transaction>[]).add(tx);
    }

    String formatHeader(String isoDate) {
      if (isoDate == todayIso) return 'Сегодня';
      if (isoDate == yesterdayIso) return 'Вчера';
      final parts = isoDate.split('-');
      if (parts.length == 3) {
        return '${parts[2]}.${parts[1]}.${parts[0]}';
      }
      return isoDate;
    }

    return groups.entries
        .map(
          (e) => (
            dateKey: e.key,
            header: formatHeader(e.key),
            items: e.value,
          ),
        )
        .toList();
  }

  Future<void> _openOperationMenu(Account account) async {
    final c = context.champColors;
    final selected = await showModalBottomSheet<TransactionType>(
      context: context,
      backgroundColor: c.bgPrimary,
      shape: RoundedRectangleBorder(
        borderRadius: const BorderRadius.vertical(top: Radius.circular(18)),
        side: BorderSide(color: c.borderStrong),
      ),
      builder: (menuContext) {
        final mc = menuContext.champColors;
        return SafeArea(
          top: false,
          child: Padding(
            padding: const EdgeInsets.fromLTRB(16, 12, 16, 16),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: <Widget>[
                Center(
                  child: Container(
                    width: 36,
                    height: 4,
                    margin: const EdgeInsets.only(bottom: 12),
                    decoration: BoxDecoration(
                      color: mc.borderStrong,
                      borderRadius: BorderRadius.circular(2),
                    ),
                  ),
                ),
                Text(
                  'НОВАЯ ОПЕРАЦИЯ • ${account.name.toUpperCase()}',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: ChampTypography.mono(
                    fontSize: 11,
                    fontWeight: FontWeight.w700,
                    color: mc.textSecondary,
                  ),
                ),
                const SizedBox(height: 12),
                ChampPrimaryButton(
                  key: const ValueKey<String>('statement_quick_expense'),
                  onPressed: () =>
                      Navigator.of(menuContext).pop(TransactionType.expense),
                  child: const Text('− Добавить расход'),
                ),
                const SizedBox(height: 8),
                ChampOutlineButton(
                  key: const ValueKey<String>('statement_quick_income'),
                  onPressed: () =>
                      Navigator.of(menuContext).pop(TransactionType.income),
                  child: Text(
                    '+ Добавить доход',
                    style: TextStyle(color: mc.textPrimary),
                  ),
                ),
                const SizedBox(height: 8),
                ChampOutlineButton(
                  key: const ValueKey<String>('statement_quick_transfer'),
                  onPressed: () =>
                      Navigator.of(menuContext).pop(TransactionType.transfer),
                  child: Text(
                    '⇄ Перевод с этого счёта',
                    style: TextStyle(color: mc.textPrimary),
                  ),
                ),
              ],
            ),
          ),
        );
      },
    );

    if (selected == null || !mounted) return;
    if (selected == TransactionType.transfer) {
      await showTransferModal(
        context,
        onNotify: widget.onNotify,
        initialFromAccountId: account.id,
      );
    } else {
      await showAddTransactionModal(
        context,
        type: selected,
        onNotify: widget.onNotify,
        initialAccountId: account.id,
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final c = context.champColors;
    final state = ref.watch(champStateProvider);
    final account = state.accountById(widget.accountId);

    if (account == null) {
      return Container(
        decoration: BoxDecoration(
          color: c.bgPrimary,
          borderRadius: const BorderRadius.vertical(top: Radius.circular(20)),
          border: Border.all(color: c.borderStrong),
        ),
        child: Center(
          child: Text(
            'Счёт не найден',
            style: ChampTypography.mono(fontSize: 13, color: c.textSecondary),
          ),
        ),
      );
    }

    // Все операции, затрагивающие этот кошелёк (как источник, так и получатель перевода).
    final accountTxs = state.transactions
        .where(
          (tx) => tx.accountId == account.id || tx.toAccountId == account.id,
        )
        .toList();

    var totalExpenses = 0.0;
    var totalIncomes = 0.0;
    var totalTransfers = 0.0;

    for (final tx in accountTxs) {
      if (tx.type == TransactionType.expense && tx.accountId == account.id) {
        totalExpenses += tx.amount;
      } else if (tx.type == TransactionType.income &&
          tx.accountId == account.id) {
        totalIncomes += tx.amount;
      } else if (tx.type == TransactionType.transfer) {
        if (tx.toAccountId == account.id) {
          totalTransfers += tx.convertedAmount ?? tx.amount;
        } else {
          totalTransfers += tx.amount;
        }
      }
    }

    final filteredTxs = accountTxs.where((tx) {
      switch (_filter) {
        case _StatementFilter.all:
          return true;
        case _StatementFilter.expense:
          return tx.type == TransactionType.expense;
        case _StatementFilter.income:
          return tx.type == TransactionType.income;
        case _StatementFilter.transfer:
          return tx.type == TransactionType.transfer;
      }
    }).toList();

    final grouped = _groupByDate(filteredTxs);

    return Container(
      key: const ValueKey<String>('account_statement_sheet'),
      decoration: BoxDecoration(
        color: c.bgPrimary,
        borderRadius: const BorderRadius.vertical(top: Radius.circular(20)),
        border: Border.all(color: c.borderStrong),
      ),
      child: SafeArea(
        top: false,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: <Widget>[
            // Ручка-индикатор модального листа
            Center(
              child: Container(
                width: 38,
                height: 4,
                margin: const EdgeInsets.only(top: 10, bottom: 8),
                decoration: BoxDecoration(
                  color: c.borderStrong,
                  borderRadius: BorderRadius.circular(2),
                ),
              ),
            ),

            // Шапка выписки: название, банк, баланс, сводка и быстрые действия
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 4, 16, 12),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: <Widget>[
                  Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: <Widget>[
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: <Widget>[
                            Wrap(
                              spacing: 6,
                              runSpacing: 4,
                              crossAxisAlignment: WrapCrossAlignment.center,
                              children: <Widget>[
                                ChampBadge(label: account.bank.toUpperCase()),
                                ChampBadge(label: _accountTypeLabel(account)),
                                ChampBadge(
                                  label: account.currency.code,
                                  inverted: true,
                                ),
                              ],
                            ),
                            const SizedBox(height: 8),
                            Text(
                              account.name,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                fontSize: 18,
                                fontWeight: FontWeight.w700,
                                letterSpacing: -0.3,
                                color: c.textPrimary,
                              ),
                            ),
                          ],
                        ),
                      ),
                      const SizedBox(width: 8),
                      IconButton(
                        key: const ValueKey<String>('statement_close_button'),
                        onPressed: () => Navigator.of(context).pop(),
                        icon: Icon(
                          Icons.close_rounded,
                          size: 20,
                          color: c.textSecondary,
                        ),
                        padding: EdgeInsets.zero,
                        constraints: const BoxConstraints(
                          minWidth: 36,
                          minHeight: 36,
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 8),

                  // Текущий баланс (и детали лимита/долга для кредитных карт)
                  FittedBox(
                    fit: BoxFit.scaleDown,
                    alignment: Alignment.centerLeft,
                    child: Text(
                      MoneyFormatter.format(account.balance, account.currency),
                      key: const ValueKey<String>('statement_balance_text'),
                      style: ChampTypography.mono(
                        fontSize: 26,
                        fontWeight: FontWeight.w800,
                        letterSpacing: -0.6,
                        color: c.textPrimary,
                      ),
                    ),
                  ),
                  if (account.isCredit) ...[
                    const SizedBox(height: 6),
                    Wrap(
                      spacing: 10,
                      runSpacing: 4,
                      children: <Widget>[
                        Text(
                          'Доступно: ${MoneyFormatter.format(account.balance, account.currency)}',
                          style: ChampTypography.mono(
                            fontSize: 10.5,
                            color: c.textSecondary,
                          ),
                        ),
                        Text(
                          'Лимит: ${MoneyFormatter.format(account.creditLimit ?? 0, account.currency)}',
                          style: ChampTypography.mono(
                            fontSize: 10.5,
                            color: c.textSecondary,
                          ),
                        ),
                        Text(
                          'Долг: ${MoneyFormatter.format(account.usedCredit, account.currency)}',
                          style: ChampTypography.mono(
                            fontSize: 10.5,
                            fontWeight: account.usedCredit > 0
                                ? FontWeight.w700
                                : FontWeight.w500,
                            color: account.usedCredit > 0
                                ? c.textPrimary
                                : c.textSecondary,
                          ),
                        ),
                      ],
                    ),
                  ],

                  const SizedBox(height: 12),

                  // Сводка по счёту: Расходы / Доходы / Переводы / Операций
                  _buildSummaryGrid(
                    c: c,
                    currency: account.currency,
                    expenses: totalExpenses,
                    incomes: totalIncomes,
                    transfers: totalTransfers,
                    count: accountTxs.length,
                  ),

                  const SizedBox(height: 12),

                  // Кнопки быстрых действий: «Настройки счёта» и «+ Операция»
                  Row(
                    children: <Widget>[
                      Expanded(
                        child: ChampOutlineButton(
                          key: const ValueKey<String>(
                            'statement_settings_button',
                          ),
                          onPressed: () => widget.onEditAccount(account),
                          minHeight: 40,
                          padding: const EdgeInsets.symmetric(
                            horizontal: 10,
                            vertical: 8,
                          ),
                          child: Row(
                            mainAxisAlignment: MainAxisAlignment.center,
                            children: <Widget>[
                              Icon(
                                Icons.tune_rounded,
                                size: 15,
                                color: c.textPrimary,
                              ),
                              const SizedBox(width: 6),
                              Flexible(
                                child: Text(
                                  'Настройки счёта',
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: ChampTypography.mono(
                                    fontSize: 11,
                                    fontWeight: FontWeight.w600,
                                    color: c.textPrimary,
                                  ),
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: ChampPrimaryButton(
                          key: const ValueKey<String>(
                            'statement_add_operation_button',
                          ),
                          onPressed: () => _openOperationMenu(account),
                          minHeight: 40,
                          padding: const EdgeInsets.symmetric(
                            horizontal: 10,
                            vertical: 8,
                          ),
                          child: Row(
                            mainAxisAlignment: MainAxisAlignment.center,
                            children: <Widget>[
                              Icon(
                                Icons.add_rounded,
                                size: 16,
                                color: c.accentText,
                              ),
                              const SizedBox(width: 5),
                              Flexible(
                                child: Text(
                                  '+ Операция',
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: ChampTypography.mono(
                                    fontSize: 11,
                                    fontWeight: FontWeight.w700,
                                    color: c.accentText,
                                  ),
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                    ],
                  ),

                  const SizedBox(height: 12),

                  // Фильтры операций внутри выписки счёта: Все / Расходы / Доходы / Переводы
                  SingleChildScrollView(
                    scrollDirection: Axis.horizontal,
                    child: Row(
                      children: <Widget>[
                        for (final item in _StatementFilter.values) ...[
                          _buildFilterChip(c, item),
                          if (item != _StatementFilter.values.last)
                            const SizedBox(width: 6),
                        ],
                      ],
                    ),
                  ),
                ],
              ),
            ),

            Divider(height: 1, color: c.border),

            // Развёрнутая лента транзакций выбранного счёта с группировкой по датам
            Expanded(
              child: grouped.isEmpty
                  ? _buildEmptyState(c, account)
                  : ListView.builder(
                      key: const ValueKey<String>('statement_tx_list'),
                      padding: const EdgeInsets.fromLTRB(16, 12, 16, 20),
                      itemCount: grouped.length,
                      itemBuilder: (context, groupIdx) {
                        final group = grouped[groupIdx];
                        return Padding(
                          padding: const EdgeInsets.only(bottom: 14),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.stretch,
                            children: <Widget>[
                              Padding(
                                padding: const EdgeInsets.only(bottom: 8),
                                child: Text(
                                  group.header.toUpperCase(),
                                  style: ChampTypography.mono(
                                    fontSize: 10.5,
                                    fontWeight: FontWeight.w700,
                                    letterSpacing: 0.7,
                                    color: c.textSecondary,
                                  ),
                                ),
                              ),
                              for (var i = 0; i < group.items.length; i++) ...[
                                _buildTxRow(
                                  c: c,
                                  state: state,
                                  account: account,
                                  tx: group.items[i],
                                ),
                                if (i < group.items.length - 1)
                                  const SizedBox(height: 8),
                              ],
                            ],
                          ),
                        );
                      },
                    ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildSummaryGrid({
    required ChampColors c,
    required ChampCurrency currency,
    required double expenses,
    required double incomes,
    required double transfers,
    required int count,
  }) {
    Widget tile(String label, String value) {
      return Expanded(
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
          decoration: BoxDecoration(
            color: c.bgSecondary,
            borderRadius: BorderRadius.circular(8),
            border: Border.all(color: c.border),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: <Widget>[
              Text(
                label,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: ChampTypography.mono(
                  fontSize: 9.5,
                  color: c.textSecondary,
                ),
              ),
              const SizedBox(height: 4),
              FittedBox(
                fit: BoxFit.scaleDown,
                alignment: Alignment.centerLeft,
                child: Text(
                  value,
                  style: ChampTypography.mono(
                    fontSize: 12.5,
                    fontWeight: FontWeight.w700,
                    color: c.textPrimary,
                  ),
                ),
              ),
            ],
          ),
        ),
      );
    }

    return Column(
      children: <Widget>[
        Row(
          children: <Widget>[
            tile('Всего расходов', MoneyFormatter.format(expenses, currency)),
            const SizedBox(width: 8),
            tile('Всего доходов', MoneyFormatter.format(incomes, currency)),
          ],
        ),
        const SizedBox(height: 8),
        Row(
          children: <Widget>[
            tile('Переводы', MoneyFormatter.format(transfers, currency)),
            const SizedBox(width: 8),
            tile('Операций', '$count'),
          ],
        ),
      ],
    );
  }

  Widget _buildFilterChip(ChampColors c, _StatementFilter filter) {
    final active = _filter == filter;
    return InkWell(
      key: ValueKey<String>('statement_filter_${filter.name}'),
      onTap: () => setState(() => _filter = filter),
      borderRadius: BorderRadius.circular(7),
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 160),
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 7),
        decoration: BoxDecoration(
          color: active ? c.accentBg : c.bgSecondary,
          borderRadius: BorderRadius.circular(7),
          border: Border.all(color: active ? c.accentBg : c.border),
        ),
        child: Text(
          filter.label,
          style: ChampTypography.mono(
            fontSize: 11,
            fontWeight: active ? FontWeight.w700 : FontWeight.w500,
            color: active ? c.accentText : c.textPrimary,
          ),
        ),
      ),
    );
  }

  Widget _buildTxRow({
    required ChampColors c,
    required ChampAppState state,
    required Account account,
    required Transaction tx,
  }) {
    final isIncomingTransfer =
        tx.type == TransactionType.transfer && tx.toAccountId == account.id;
    final isPositive = tx.type == TransactionType.income || isIncomingTransfer;
    final sign = isPositive ? '+' : '−';
    final displayAmount = isIncomingTransfer
        ? (tx.convertedAmount ?? tx.amount)
        : tx.amount;
    final displayCurrency =
        isIncomingTransfer ? (tx.toCurrency ?? account.currency) : tx.currency;

    final sub = tx.subCategory?.trim();
    final categoryLine = (sub != null && sub.isNotEmpty)
        ? '${tx.category} → $sub'
        : tx.category;

    String? transferDirection;
    if (tx.type == TransactionType.transfer) {
      final fromName = state.accountById(tx.accountId)?.name ?? tx.accountId;
      final toName = tx.toAccountId != null
          ? (state.accountById(tx.toAccountId!)?.name ?? tx.toAccountId!)
          : '—';
      transferDirection = '$fromName → $toName';
    }

    return Container(
      key: ValueKey<String>('statement_tx_${tx.id}'),
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
      decoration: BoxDecoration(
        color: c.bgSecondary,
        borderRadius: BorderRadius.circular(8),
        border: Border.all(color: c.border),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.center,
        children: <Widget>[
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                Text(
                  tx.description.isNotEmpty ? tx.description : tx.category,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 13.5,
                    fontWeight: FontWeight.w600,
                    color: c.textPrimary,
                  ),
                ),
                const SizedBox(height: 3),
                Text(
                  categoryLine,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: ChampTypography.mono(
                    fontSize: 10.5,
                    color: c.textSecondary,
                  ),
                ),
                if (transferDirection != null) ...[
                  const SizedBox(height: 2),
                  Text(
                    transferDirection,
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
          const SizedBox(width: 10),
          Column(
            crossAxisAlignment: CrossAxisAlignment.end,
            children: <Widget>[
              Text(
                '$sign${MoneyFormatter.format(displayAmount, displayCurrency)}',
                style: ChampTypography.mono(
                  fontSize: 13.5,
                  fontWeight: FontWeight.w700,
                  color: c.textPrimary,
                ),
              ),
              const SizedBox(height: 2),
              Text(
                tx.type == TransactionType.transfer
                    ? (isIncomingTransfer ? 'ВХОДЯЩИЙ' : 'ИСХОДЯЩИЙ')
                    : (tx.type == TransactionType.income ? 'ДОХОД' : 'РАСХОД'),
                style: ChampTypography.mono(
                  fontSize: 9,
                  color: c.textSecondary,
                ),
              ),
            ],
          ),
          const SizedBox(width: 4),
          IconButton(
            key: ValueKey<String>('statement_delete_tx_${tx.id}'),
            tooltip: 'Удалить операцию и откатить баланс',
            onPressed: () {
              ref.read(champStateProvider.notifier).deleteTransaction(tx.id);
              widget.onNotify('Операция удалена, баланс пересчитан');
            },
            icon: Icon(
              Icons.delete_outline_rounded,
              size: 18,
              color: c.textSecondary,
            ),
            padding: EdgeInsets.zero,
            constraints: const BoxConstraints(minWidth: 36, minHeight: 36),
          ),
        ],
      ),
    );
  }

  Widget _buildEmptyState(ChampColors c, Account account) {
    final hint = _filter == _StatementFilter.all
        ? 'По счёту «${account.name}» пока нет операций'
        : 'Нет операций в категории «${_filter.label}»';
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: <Widget>[
            Icon(
              Icons.receipt_long_outlined,
              size: 28,
              color: c.textSecondary,
            ),
            const SizedBox(height: 10),
            Text(
              hint,
              textAlign: TextAlign.center,
              style: ChampTypography.mono(
                fontSize: 12,
                color: c.textSecondary,
              ),
            ),
          ],
        ),
      ),
    );
  }
}
