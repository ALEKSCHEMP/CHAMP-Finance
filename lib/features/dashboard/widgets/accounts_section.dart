import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/theme/champ_theme.dart';
import '../../../core/theme/champ_widgets.dart';
import '../../../core/utils/money_formatter.dart';
import '../../../models/models.dart';
import '../../../services/champ_state_provider.dart';

/// Отображает пользовательские счета и кошельки (или пустое состояние с онбордингом).
/// На мобильной вкладке «Кошельки» (`defaultVerticalOnMobile: true`) сразу выводит
/// удобный вертикальный список карт для быстрого редактирования, с переключателем в ленту.
/// На планшетах и macOS строит адаптивную сетку из 2 или 4 колонок.
class AccountsSection extends ConsumerStatefulWidget {
  const AccountsSection({
    super.key,
    required this.onEditAccount,
    this.onSelectAccount,
    this.onAddAccount,
    this.onLoadUaTemplate,
    this.defaultVerticalOnMobile = false,
  });

  final ValueChanged<Account> onEditAccount;

  /// Колбэк открытия детальной выписки по выбранному кошельку.
  /// Если не задан, используется `onEditAccount` (обратная совместимость).
  final ValueChanged<Account>? onSelectAccount;

  /// Колбэк создания нового кастомного кошелька.
  final VoidCallback? onAddAccount;

  /// Колбэк загрузки стандартного UA-шаблона (8 счетов с нулевым балансом).
  final VoidCallback? onLoadUaTemplate;

  final bool defaultVerticalOnMobile;

  @override
  ConsumerState<AccountsSection> createState() => _AccountsSectionState();
}

class _AccountsSectionState extends ConsumerState<AccountsSection> {
  late bool _mobileHorizontalMode;

  @override
  void initState() {
    super.initState();
    _mobileHorizontalMode = !widget.defaultVerticalOnMobile;
  }

  void _handleAccountTap(Account account) {
    final onSelect = widget.onSelectAccount;
    if (onSelect != null) {
      onSelect(account);
    } else {
      widget.onEditAccount(account);
    }
  }

  @override
  Widget build(BuildContext context) {
    final c = context.champColors;
    final state = ref.watch(champStateProvider);
    final accounts = state.accounts;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: <Widget>[
        LayoutBuilder(
          builder: (context, constraints) {
            final isMobile = constraints.maxWidth < 640;
            return Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: <Widget>[
                Expanded(
                  child: Text(
                    'СЧЕТА И КОШЕЛЬКИ (${accounts.length})',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: ChampTypography.mono(
                      fontSize: 12,
                      fontWeight: FontWeight.w700,
                      letterSpacing: 0.7,
                      color: c.textPrimary,
                    ),
                  ),
                ),
                const SizedBox(width: 8),
                Row(
                  mainAxisSize: MainAxisSize.min,
                  children: <Widget>[
                    if (isMobile && accounts.length > 1) ...[
                      ChampOutlineButton(
                        onPressed: () {
                          setState(() {
                            _mobileHorizontalMode = !_mobileHorizontalMode;
                          });
                        },
                        minHeight: 32,
                        padding: const EdgeInsets.symmetric(
                          horizontal: 9,
                          vertical: 5,
                        ),
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: <Widget>[
                            Icon(
                              _mobileHorizontalMode
                                  ? Icons.view_agenda_outlined
                                  : Icons.view_carousel_outlined,
                              size: 14,
                            ),
                            const SizedBox(width: 4),
                            Text(
                              _mobileHorizontalMode ? 'Список' : 'Лента',
                              style: ChampTypography.mono(
                                fontSize: 10.5,
                                color: c.textPrimary,
                              ),
                            ),
                          ],
                        ),
                      ),
                      const SizedBox(width: 6),
                    ] else if (!isMobile && accounts.isNotEmpty) ...[
                      Text(
                        'Нажмите на счет для выписки',
                        style: ChampTypography.mono(
                          fontSize: 11,
                          color: c.textSecondary,
                        ),
                      ),
                      const SizedBox(width: 10),
                    ],
                    if (widget.onAddAccount != null)
                      ChampOutlineButton(
                        key: const ValueKey<String>('accounts_add_button'),
                        onPressed: widget.onAddAccount,
                        minHeight: 32,
                        padding: const EdgeInsets.symmetric(
                          horizontal: 10,
                          vertical: 5,
                        ),
                        child: Text(
                          '+ Добавить',
                          style: ChampTypography.mono(
                            fontSize: 10.5,
                            fontWeight: FontWeight.w700,
                            color: c.textPrimary,
                          ),
                        ),
                      ),
                  ],
                ),
              ],
            );
          },
        ),
        const SizedBox(height: 12),
        if (accounts.isEmpty)
          _EmptyAccountsCard(
            onAddAccount: widget.onAddAccount,
            onLoadUaTemplate: widget.onLoadUaTemplate,
          )
        else
          LayoutBuilder(
            builder: (context, constraints) {
              final width = constraints.maxWidth;

              // Горизонтальная свайп-лента на мобильном при выбранном режиме «Лента».
              if (width < 640 && _mobileHorizontalMode) {
                return SizedBox(
                  height: 184,
                  child: ListView.separated(
                    scrollDirection: Axis.horizontal,
                    itemCount: accounts.length,
                    separatorBuilder: (_, __) => const SizedBox(width: 12),
                    itemBuilder: (context, index) {
                      return SizedBox(
                        width: 262,
                        child: _AccountCard(
                          account: accounts[index],
                          state: state,
                          onTap: () => _handleAccountTap(accounts[index]),
                        ),
                      );
                    },
                  ),
                );
              }

              final crossAxisCount = width >= 1024
                  ? 4
                  : width >= 600
                      ? 2
                      : 1;
              const spacing = 14.0;
              final cardWidth =
                  (width - spacing * (crossAxisCount - 1)) / crossAxisCount;

              return Wrap(
                spacing: spacing,
                runSpacing: spacing,
                children: accounts.map((acc) {
                  return SizedBox(
                    width: cardWidth,
                    child: _AccountCard(
                      account: acc,
                      state: state,
                      onTap: () => _handleAccountTap(acc),
                    ),
                  );
                }).toList(),
              );
            },
          ),
      ],
    );
  }
}

/// Строгий монохромный блок онбординга, когда у пользователя ещё нет кошельков.
class _EmptyAccountsCard extends StatelessWidget {
  const _EmptyAccountsCard({
    required this.onAddAccount,
    required this.onLoadUaTemplate,
  });

  final VoidCallback? onAddAccount;
  final VoidCallback? onLoadUaTemplate;

  @override
  Widget build(BuildContext context) {
    final c = context.champColors;
    return ChampCard(
      key: const ValueKey<String>('accounts_empty_state'),
      padding: const EdgeInsets.all(20),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: <Widget>[
          Row(
            children: <Widget>[
              Icon(
                Icons.account_balance_wallet_outlined,
                size: 18,
                color: c.textPrimary,
              ),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  'КОШЕЛЬКИ НЕ ДОБАВЛЕНЫ',
                  style: ChampTypography.mono(
                    fontSize: 12.5,
                    fontWeight: FontWeight.w700,
                    letterSpacing: 0.6,
                    color: c.textPrimary,
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 8),
          Text(
            'Добавьте свои банковские карты, наличные или криптокошельки (Monobank, Revolut, Wise, Binance и любые другие) — умный ввод и сканер автоматически подстроятся под ваш портфель.',
            style: TextStyle(
              fontSize: 12.5,
              height: 1.45,
              color: c.textSecondary,
            ),
          ),
          const SizedBox(height: 16),
          Wrap(
            spacing: 10,
            runSpacing: 10,
            children: <Widget>[
              if (onAddAccount != null)
                ChampPrimaryButton(
                  key: const ValueKey<String>('accounts_add_first_button'),
                  onPressed: onAddAccount,
                  minHeight: 44,
                  padding: const EdgeInsets.symmetric(
                    horizontal: 16,
                    vertical: 10,
                  ),
                  child: Text(
                    '+ Добавить первый кошелёк',
                    style: ChampTypography.mono(
                      fontSize: 12,
                      fontWeight: FontWeight.w700,
                      color: c.accentText,
                    ),
                  ),
                ),
              if (onLoadUaTemplate != null)
                ChampOutlineButton(
                  key: const ValueKey<String>(
                    'accounts_load_ua_template_button',
                  ),
                  onPressed: onLoadUaTemplate,
                  minHeight: 44,
                  padding: const EdgeInsets.symmetric(
                    horizontal: 14,
                    vertical: 10,
                  ),
                  child: Text(
                    'Загрузить стандартный шаблон (UA)',
                    style: ChampTypography.mono(
                      fontSize: 11.5,
                      fontWeight: FontWeight.w600,
                      color: c.textPrimary,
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

class _AccountCard extends StatelessWidget {
  const _AccountCard({
    required this.account,
    required this.state,
    required this.onTap,
  });

  final Account account;
  final ChampAppState state;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final c = context.champColors;

    return ChampCard(
      key: ValueKey<String>('account_card_${account.id}'),
      onTap: onTap,
      padding: const EdgeInsets.all(16),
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
                  Flexible(
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: <Widget>[
                        ChampBadge(label: account.bank.toUpperCase()),
                        if (account.isCredit) ...[
                          const SizedBox(width: 6),
                          const ChampBadge(label: 'КРЕДИТКА'),
                        ],
                      ],
                    ),
                  ),
                  const SizedBox(width: 6),
                  Text(
                    account.currency.code,
                    style: ChampTypography.mono(
                      fontSize: 11.5,
                      fontWeight: FontWeight.w700,
                      color: c.textPrimary,
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 10),
              Text(
                account.name,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontSize: 14,
                  fontWeight: FontWeight.w600,
                  letterSpacing: -0.2,
                  color: c.textPrimary,
                ),
              ),
              if (account.isCredit) ...[
                const SizedBox(height: 4),
                Text(
                  'Доступный остаток',
                  style: ChampTypography.mono(
                    fontSize: 10,
                    color: c.textSecondary,
                  ),
                ),
              ],
              const SizedBox(height: 4),
              FittedBox(
                fit: BoxFit.scaleDown,
                alignment: Alignment.centerLeft,
                child: Text(
                  MoneyFormatter.format(account.balance, account.currency),
                  style: ChampTypography.mono(
                    fontSize: 19,
                    fontWeight: FontWeight.w700,
                    letterSpacing: -0.4,
                    color: c.textPrimary,
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 12),
          _buildFooter(context),
        ],
      ),
    );
  }

  Widget _buildFooter(BuildContext context) {
    final c = context.champColors;

    if (account.isCredit) {
      final limit = account.creditLimit ?? 0;
      final used = account.usedCredit;
      final own = account.ownFunds;
      final pct = account.creditUtilizationPercent;

      final leftLabel = used > 0
          ? 'Долг: ${MoneyFormatter.format(used, account.currency, showSymbol: false)} ${account.currency.symbol}'
          : own > 0
              ? 'Личные: +${MoneyFormatter.format(own, account.currency, showSymbol: false)} ${account.currency.symbol}'
              : 'Долг: 0,00 ${account.currency.symbol}';

      return Container(
        padding: const EdgeInsets.only(top: 10),
        decoration: BoxDecoration(
          border: Border(top: BorderSide(color: c.border)),
        ),
        child: Column(
          children: <Widget>[
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: <Widget>[
                Flexible(
                  child: Text(
                    leftLabel,
                    overflow: TextOverflow.ellipsis,
                    style: ChampTypography.mono(
                      fontSize: 10,
                      color: used > 0 ? c.textPrimary : c.textSecondary,
                      fontWeight: used > 0 ? FontWeight.w600 : FontWeight.w500,
                    ),
                  ),
                ),
                const SizedBox(width: 6),
                Flexible(
                  child: Text(
                    'Лимит: ${MoneyFormatter.format(limit, account.currency, showSymbol: false)} ${account.currency.symbol}',
                    overflow: TextOverflow.ellipsis,
                    style: ChampTypography.mono(
                      fontSize: 10,
                      color: c.textSecondary,
                    ),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 6),
            Row(
              children: <Widget>[
                Expanded(child: _ThinMonochromeBar(percent: pct)),
                const SizedBox(width: 8),
                Text(
                  '$pct%',
                  style: ChampTypography.mono(
                    fontSize: 10,
                    color: c.textSecondary,
                  ),
                ),
              ],
            ),
          ],
        ),
      );
    }

    if (account.type == AccountType.envelope) {
      final goal = account.goal ?? 50000;
      final pct = account.goalProgressPercent;
      return Container(
        padding: const EdgeInsets.only(top: 10),
        decoration: BoxDecoration(
          border: Border(top: BorderSide(color: c.border)),
        ),
        child: Column(
          children: <Widget>[
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: <Widget>[
                Text(
                  'Накоплено: $pct%',
                  style: ChampTypography.mono(
                    fontSize: 10,
                    color: c.textSecondary,
                  ),
                ),
                Flexible(
                  child: Text(
                    'Цель: ${MoneyFormatter.format(goal, ChampCurrency.uah, showSymbol: false)} ₴',
                    overflow: TextOverflow.ellipsis,
                    style: ChampTypography.mono(
                      fontSize: 10,
                      color: c.textSecondary,
                    ),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 6),
            _ThinMonochromeBar(percent: pct),
          ],
        ),
      );
    }

    if (account.currency != state.baseCurrency) {
      final converted = state.rates.convert(
        account.balance,
        account.currency,
        state.baseCurrency,
      );
      return Container(
        width: double.infinity,
        padding: const EdgeInsets.only(top: 8),
        decoration: BoxDecoration(
          border: Border(top: BorderSide(color: c.border)),
        ),
        child: Text(
          '≈ ${MoneyFormatter.format(converted, state.baseCurrency)}',
          style: ChampTypography.mono(fontSize: 11, color: c.textSecondary),
        ),
      );
    }

    return Container(
      padding: const EdgeInsets.only(top: 8),
      decoration: BoxDecoration(
        border: Border(top: BorderSide(color: c.border)),
      ),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        children: <Widget>[
          Text(
            account.subtitle ?? account.bank,
            style: ChampTypography.mono(fontSize: 10.5, color: c.textSecondary),
          ),
          Icon(Icons.edit_outlined, size: 13, color: c.textSecondary),
        ],
      ),
    );
  }
}

class _ThinMonochromeBar extends StatelessWidget {
  const _ThinMonochromeBar({required this.percent});

  final int percent;

  @override
  Widget build(BuildContext context) {
    final c = context.champColors;
    return ClipRRect(
      borderRadius: BorderRadius.circular(999),
      child: Container(
        height: 4,
        width: double.infinity,
        color: c.border,
        alignment: Alignment.centerLeft,
        child: AnimatedFractionallySizedBox(
          duration: const Duration(milliseconds: 280),
          curve: Curves.easeOutCubic,
          widthFactor: (percent / 100).clamp(0.0, 1.0),
          child: Container(color: c.textPrimary),
        ),
      ),
    );
  }
}
