import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/theme/champ_theme.dart';
import '../../core/theme/champ_widgets.dart';
import '../../models/models.dart';
import '../../services/champ_state_provider.dart';
import '../savings_analytics/analytics_panel.dart';
import '../savings_analytics/goals_panel.dart';
import '../security/sync_security_modal.dart';
import '../smart_input/smart_input_card.dart';
import 'widgets/accounts_section.dart';
import 'widgets/champ_header.dart';
import 'widgets/champ_modals.dart';
import 'widgets/net_worth_card.dart';
import 'widgets/transactions_section.dart';

/// Главный экран CHAMP Finance.
///
/// - На мобильных экранах (`width < 768`) отображает ультратонкий нижний док-бар
///   с 4 горизонтальными вкладками: Обзор, Кошельки, Цели, Аналитика.
/// - На планшетах и macOS/Web (`width >= 768`) показывает единый адаптивный дашборд.
class DashboardScreen extends ConsumerStatefulWidget {
  const DashboardScreen({super.key});

  @override
  ConsumerState<DashboardScreen> createState() => _DashboardScreenState();
}

class _DashboardScreenState extends ConsumerState<DashboardScreen> {
  int _mobileTabIndex = 0;

  void _notify(BuildContext context, String message) {
    final messenger = ScaffoldMessenger.maybeOf(context);
    if (messenger == null) return;
    messenger
      ..hideCurrentSnackBar()
      ..showSnackBar(
        SnackBar(
          content: Text(message),
          duration: const Duration(milliseconds: 3000),
        ),
      );
  }

  Future<void> _handleRefreshRates(BuildContext context) async {
    final outcome = await ref
        .read(champStateProvider.notifier)
        .refreshLiveRates(manual: true);
    if (!context.mounted) return;
    _notify(context, outcome.message);
  }

  Future<void> _handleSyncVault(BuildContext context) async {
    final syncState = ref.read(vaultSyncStateProvider);
    if (!syncState.isConnected) {
      await showSyncAndSecurityModal(
        context,
        onNotify: (m) => _notify(context, m),
      );
      return;
    }
    final res =
        await ref.read(champStateProvider.notifier).syncWithRemoteVault();
    if (!context.mounted) return;
    _notify(context, res.message);
  }

  @override
  Widget build(BuildContext context) {
    final c = context.champColors;
    final screenWidth = MediaQuery.of(context).size.width;
    final isMobileNav = screenWidth < 768;

    final incomePromptBanner = IncomeGoalPromptBanner(
      onNotify: (m) => _notify(context, m),
    );

    final netWorthCard = NetWorthCard(
      onAddExpense: () => showAddTransactionModal(
        context,
        type: TransactionType.expense,
        onNotify: (m) => _notify(context, m),
      ),
      onAddIncome: () => showAddTransactionModal(
        context,
        type: TransactionType.income,
        onNotify: (m) => _notify(context, m),
      ),
      onTransfer: () => showTransferModal(
        context,
        onNotify: (m) => _notify(context, m),
      ),
      onRefreshRates: () => _handleRefreshRates(context),
    );

    final smartInputCard = SmartInputCard(
      onNotify: (m) => _notify(context, m),
      onOpenAiSettings: () => showAiSettingsModal(
        context,
        onNotify: (m) => _notify(context, m),
      ),
    );

    final accountsSection = AccountsSection(
      defaultVerticalOnMobile: isMobileNav,
      onEditAccount: (acc) => showEditAccountModal(
        context,
        account: acc,
        onNotify: (m) => _notify(context, m),
      ),
    );

    final goalsPanel = GoalsPanel(
      onNotify: (m) => _notify(context, m),
    );

    final analyticsPanel = AnalyticsPanel(
      onNotify: (m) => _notify(context, m),
    );

    final transactionsSection = TransactionsSection(
      onNotify: (m) => _notify(context, m),
    );

    final footer = _buildFooter(context, c);

    return Scaffold(
      backgroundColor: c.bgPrimary,
      extendBody: isMobileNav,
      body: SafeArea(
        bottom: !isMobileNav,
        child: Column(
          children: <Widget>[
            ChampHeader(
              onOpenRates: () => showRatesModal(
                context,
                onNotify: (m) => _notify(context, m),
              ),
              onRefreshRates: () => _handleRefreshRates(context),
              onSyncVault: () => _handleSyncVault(context),
              onOpenAiSettings: () => showAiSettingsModal(
                context,
                onNotify: (m) => _notify(context, m),
              ),
              onOpenSyncSecurity: () => showSyncAndSecurityModal(
                context,
                onNotify: (m) => _notify(context, m),
              ),
              onOpenBackup: () => showDataManagementModal(
                context,
                onNotify: (m) => _notify(context, m),
              ),
              onOpenReset: () => showResetConfirmModal(
                context,
                onNotify: (m) => _notify(context, m),
              ),
            ),
            Expanded(
              child: SingleChildScrollView(
                padding: EdgeInsets.only(
                  top: 20,
                  bottom: isMobileNav ? 52 : 20,
                ),
                child: Center(
                  child: ConstrainedBox(
                    constraints: const BoxConstraints(maxWidth: 1280),
                    child: Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 16),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: <Widget>[
                          // Интерактивный баннер предложения отложить % с нового дохода
                          incomePromptBanner,
                          if (isMobileNav)
                            _buildMobileTabContent(
                              netWorthCard: netWorthCard,
                              smartInputCard: smartInputCard,
                              accountsSection: accountsSection,
                              goalsPanel: goalsPanel,
                              analyticsPanel: analyticsPanel,
                              transactionsSection: transactionsSection,
                              footer: footer,
                            )
                          else
                            _buildDesktopDashboard(
                              netWorthCard: netWorthCard,
                              smartInputCard: smartInputCard,
                              accountsSection: accountsSection,
                              goalsPanel: goalsPanel,
                              analyticsPanel: analyticsPanel,
                              transactionsSection: transactionsSection,
                              footer: footer,
                            ),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
      bottomNavigationBar: isMobileNav
          ? _ChampBottomNavBar(
              currentIndex: _mobileTabIndex,
              onTap: (index) => setState(() => _mobileTabIndex = index),
            )
          : null,
    );
  }

  Widget _buildMobileTabContent({
    required Widget netWorthCard,
    required Widget smartInputCard,
    required Widget accountsSection,
    required Widget goalsPanel,
    required Widget analyticsPanel,
    required Widget transactionsSection,
    required Widget footer,
  }) {
    switch (_mobileTabIndex) {
      case 0:
        // Вкладка 1: Обзор (Net Worth, быстрые операции, CHAMP AI)
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: <Widget>[
            netWorthCard,
            const SizedBox(height: 16),
            smartInputCard,
            const SizedBox(height: 24),
            footer,
          ],
        );
      case 1:
        // Вкладка 2: Кошельки (7 счетов и быстрое редактирование карт)
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: <Widget>[
            accountsSection,
          ],
        );
      case 2:
        // Вкладка 3: Цели (гибкие финансовые цели и ручное пополнение)
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: <Widget>[
            goalsPanel,
          ],
        );
      case 3:
      default:
        // Вкладка 4: Аналитика (Структура капитала и История транзакций)
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: <Widget>[
            analyticsPanel,
            const SizedBox(height: 16),
            transactionsSection,
          ],
        );
    }
  }

  Widget _buildDesktopDashboard({
    required Widget netWorthCard,
    required Widget smartInputCard,
    required Widget accountsSection,
    required Widget goalsPanel,
    required Widget analyticsPanel,
    required Widget transactionsSection,
    required Widget footer,
  }) {
    return LayoutBuilder(
      builder: (context, constraints) {
        final isDesktop = constraints.maxWidth >= 960;

        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: <Widget>[
            // Строка 1: Чистый капитал (5 колонок) + CHAMP AI (7 колонок)
            if (isDesktop)
              Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: <Widget>[
                  Expanded(flex: 5, child: netWorthCard),
                  const SizedBox(width: 20),
                  Expanded(flex: 7, child: smartInputCard),
                ],
              )
            else ...[
              netWorthCard,
              const SizedBox(height: 16),
              smartInputCard,
            ],
            const SizedBox(height: 22),

            // Строка 2: 7 счетов и кошельков
            accountsSection,
            const SizedBox(height: 22),

            // Строка 3: Цели (4 колонки) + Аналитика (8 колонок)
            if (isDesktop)
              Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: <Widget>[
                  Expanded(flex: 4, child: goalsPanel),
                  const SizedBox(width: 20),
                  Expanded(flex: 8, child: analyticsPanel),
                ],
              )
            else ...[
              goalsPanel,
              const SizedBox(height: 16),
              analyticsPanel,
            ],
            const SizedBox(height: 22),

            // Строка 4: История транзакций
            transactionsSection,
            const SizedBox(height: 28),

            // Футер
            footer,
          ],
        );
      },
    );
  }

  Widget _buildFooter(BuildContext context, ChampColors c) {
    return Container(
      padding: const EdgeInsets.only(top: 16),
      decoration: BoxDecoration(
        border: Border(top: BorderSide(color: c.border)),
      ),
      child: Wrap(
        alignment: WrapAlignment.spaceBetween,
        crossAxisAlignment: WrapCrossAlignment.center,
        spacing: 12,
        runSpacing: 10,
        children: <Widget>[
          Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: <Widget>[
              Text(
                'CHAMP FINANCE // MONOCHROME EDITION',
                style: ChampTypography.mono(
                  fontSize: 11,
                  color: c.textSecondary,
                ),
              ),
              const SizedBox(height: 4),
              Text(
                'Локальное хранилище активно • JSON Backup готов',
                style: ChampTypography.mono(
                  fontSize: 11,
                  color: c.textSecondary,
                ),
              ),
            ],
          ),
          ChampOutlineButton(
            onPressed: () => showCleanSlateConfirmModal(
              context,
              onNotify: (m) => _notify(context, m),
            ),
            minHeight: 36,
            padding: const EdgeInsets.symmetric(
              horizontal: 12,
              vertical: 7,
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: <Widget>[
                const Icon(
                  Icons.delete_sweep_outlined,
                  size: 14,
                ),
                const SizedBox(width: 6),
                Text(
                  'Начать с чистого листа',
                  style: ChampTypography.mono(
                    fontSize: 11,
                    fontWeight: FontWeight.w600,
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

/// Ультратонкий монохромный док-бар для мобильных экранов (`width < 768`).
/// 4 компактные горизонтальные вкладки (Обзор, Кошельки, Цели, Аналитика),
/// без SafeArea снизу, высота 44 px, прижатие к физическому нижнему краю iPhone.
class _ChampBottomNavBar extends StatelessWidget {
  const _ChampBottomNavBar({
    required this.currentIndex,
    required this.onTap,
  });

  final int currentIndex;
  final ValueChanged<int> onTap;

  @override
  Widget build(BuildContext context) {
    final c = context.champColors;
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final bgColor = isDark ? const Color(0xFF000000) : c.bgPrimary;
    final topBorderColor = isDark ? const Color(0xFF1F1F1F) : c.border;

    return Container(
      height: 44,
      decoration: BoxDecoration(
        color: bgColor,
        border: Border(top: BorderSide(color: topBorderColor, width: 1)),
      ),
      child: Padding(
        padding: const EdgeInsets.only(bottom: 6),
        child: Row(
          children: <Widget>[
            _BottomNavItem(
              label: 'Обзор',
              icon: Icons.dashboard_outlined,
              activeIcon: Icons.dashboard_rounded,
              selected: currentIndex == 0,
              onTap: () => onTap(0),
            ),
            _BottomNavItem(
              label: 'Кошельки',
              icon: Icons.account_balance_wallet_outlined,
              activeIcon: Icons.account_balance_wallet_rounded,
              selected: currentIndex == 1,
              onTap: () => onTap(1),
            ),
            _BottomNavItem(
              label: 'Цели',
              icon: Icons.flag_outlined,
              activeIcon: Icons.flag_rounded,
              selected: currentIndex == 2,
              onTap: () => onTap(2),
            ),
            _BottomNavItem(
              label: 'Аналитика',
              icon: Icons.pie_chart_outline_rounded,
              activeIcon: Icons.pie_chart_rounded,
              selected: currentIndex == 3,
              onTap: () => onTap(3),
            ),
          ],
        ),
      ),
    );
  }
}

class _BottomNavItem extends StatelessWidget {
  const _BottomNavItem({
    required this.label,
    required this.icon,
    required this.activeIcon,
    required this.selected,
    required this.onTap,
  });

  final String label;
  final IconData icon;
  final IconData activeIcon;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final c = context.champColors;
    final color = selected ? c.textPrimary : c.textSecondary;

    return Expanded(
      child: InkWell(
        onTap: onTap,
        child: Stack(
          fit: StackFit.expand,
          alignment: Alignment.center,
          children: <Widget>[
            // Тонкий индикатор 2 px сверху над активной вкладкой.
            Positioned(
              top: 0,
              left: 10,
              right: 10,
              child: AnimatedContainer(
                duration: const Duration(milliseconds: 160),
                curve: Curves.easeOutCubic,
                height: selected ? 2 : 0,
                color: c.textPrimary,
              ),
            ),
            Center(
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 4),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: <Widget>[
                    Icon(
                      selected ? activeIcon : icon,
                      size: 15,
                      color: color,
                    ),
                    const SizedBox(width: 4),
                    Flexible(
                      child: Text(
                        label,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: ChampTypography.mono(
                          fontSize: 10.5,
                          fontWeight:
                              selected ? FontWeight.w600 : FontWeight.w400,
                          color: color,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
