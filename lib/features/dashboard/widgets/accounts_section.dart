import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/theme/champ_theme.dart';
import '../../../core/theme/champ_widgets.dart';
import '../../../core/utils/money_formatter.dart';
import '../../../models/models.dart';
import '../../../services/champ_state_provider.dart';

/// Displays the 7 pre-populated UA accounts.
/// Automatically renders a horizontal swipeable carousel on compact mobile screens
/// (with an optional grid toggle) and a crisp 2- or 4-column grid on tablets & macOS.
class AccountsSection extends ConsumerStatefulWidget {
  const AccountsSection({
    super.key,
    required this.onEditAccount,
  });

  final ValueChanged<Account> onEditAccount;

  @override
  ConsumerState<AccountsSection> createState() => _AccountsSectionState();
}

class _AccountsSectionState extends ConsumerState<AccountsSection> {
  bool _mobileHorizontalMode = true;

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
                    style: ChampTypography.mono(
                      fontSize: 12,
                      fontWeight: FontWeight.w700,
                      letterSpacing: 0.7,
                      color: c.textPrimary,
                    ),
                  ),
                ),
                if (isMobile)
                  ChampOutlineButton(
                    onPressed: () {
                      setState(() {
                        _mobileHorizontalMode = !_mobileHorizontalMode;
                      });
                    },
                    minHeight: 32,
                    padding: const EdgeInsets.symmetric(
                      horizontal: 10,
                      vertical: 5,
                    ),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: <Widget>[
                        Icon(
                          _mobileHorizontalMode
                              ? Icons.grid_view_rounded
                              : Icons.view_carousel_outlined,
                          size: 14,
                        ),
                        const SizedBox(width: 5),
                        Text(
                          _mobileHorizontalMode ? 'Сетка' : 'Лента',
                          style: ChampTypography.mono(
                            fontSize: 10.5,
                            color: c.textPrimary,
                          ),
                        ),
                      ],
                    ),
                  )
                else
                  Text(
                    'Нажмите на счет для редактирования баланса',
                    style: ChampTypography.mono(
                      fontSize: 11,
                      color: c.textSecondary,
                    ),
                  ),
              ],
            );
          },
        ),
        const SizedBox(height: 12),
        LayoutBuilder(
          builder: (context, constraints) {
            final width = constraints.maxWidth;

            // Mobile horizontal swipe strip for effortless one-hand browsing
            if (width < 640 && _mobileHorizontalMode) {
              return SizedBox(
                height: 162,
                child: ListView.separated(
                  scrollDirection: Axis.horizontal,
                  itemCount: accounts.length,
                  separatorBuilder: (_, _) => const SizedBox(width: 12),
                  itemBuilder: (context, index) {
                    return SizedBox(
                      width: 248,
                      child: _AccountCard(
                        account: accounts[index],
                        state: state,
                        onTap: () => widget.onEditAccount(accounts[index]),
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
                    onTap: () => widget.onEditAccount(acc),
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
                  ChampBadge(label: account.bank.toUpperCase()),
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
              const SizedBox(height: 6),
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

    if (account.type == AccountType.credit) {
      final limit = account.creditLimit ?? 50000;
      final used = account.usedCredit;
      final pct = account.creditUtilizationPercent;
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
                    'Исп: ${MoneyFormatter.format(used, ChampCurrency.uah, showSymbol: false)} ₴',
                    overflow: TextOverflow.ellipsis,
                    style: ChampTypography.mono(
                      fontSize: 10,
                      color: c.textSecondary,
                    ),
                  ),
                ),
                const SizedBox(width: 6),
                Flexible(
                  child: Text(
                    'Лимит: ${MoneyFormatter.format(limit, ChampCurrency.uah, showSymbol: false)} ₴',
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
