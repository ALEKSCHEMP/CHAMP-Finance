import 'dart:ui' as ui;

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
import 'widgets/account_statement_sheet.dart';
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

    final accounts = ref.watch(champStateProvider).accounts;

    void openAddAccount() {
      showAddAccountModal(
        context,
        onNotify: (m) => _notify(context, m),
      );
    }

    void requireWalletOr(VoidCallback action) {
      if (accounts.isEmpty) {
        _notify(context, 'Сначала добавьте хотя бы один кошелёк');
        openAddAccount();
        return;
      }
      action();
    }

    final netWorthCard = NetWorthCard(
      onAddExpense: () => requireWalletOr(
        () => showAddTransactionModal(
          context,
          type: TransactionType.expense,
          onNotify: (m) => _notify(context, m),
        ),
      ),
      onAddIncome: () => requireWalletOr(
        () => showAddTransactionModal(
          context,
          type: TransactionType.income,
          onNotify: (m) => _notify(context, m),
        ),
      ),
      onTransfer: () => requireWalletOr(
        () => showTransferModal(
          context,
          onNotify: (m) => _notify(context, m),
        ),
      ),
      onRefreshRates: () => _handleRefreshRates(context),
    );

    final smartInputCard = SmartInputCard(
      onNotify: (m) => _notify(context, m),
      onAddAccount: openAddAccount,
      onOpenAiSettings: () => showAiSettingsModal(
        context,
        onNotify: (m) => _notify(context, m),
      ),
    );

    final accountsSection = AccountsSection(
      defaultVerticalOnMobile: isMobileNav,
      onAddAccount: openAddAccount,
      onLoadUaTemplate: () {
        ref.read(champStateProvider.notifier).loadUaDefaultTemplate();
        _notify(context, 'Загружен стандартный шаблон (UA): 8 кошельков');
      },
      onSelectAccount: (acc) => showAccountStatementSheet(
        context,
        accountId: acc.id,
        onEditAccount: (editedAcc) => showEditAccountModal(
          context,
          account: editedAcc,
          onNotify: (m) => _notify(context, m),
        ),
        onNotify: (m) => _notify(context, m),
      ),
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

    final viewPaddingBottom = MediaQuery.of(context).viewPadding.bottom;
    final capsuleBottomOffset = viewPaddingBottom > 0 ? 16.0 : 12.0;

    return Stack(
      fit: StackFit.expand,
      children: <Widget>[
        MediaQuery.removePadding(
          context: context,
          removeBottom: true,
          child: Scaffold(
            backgroundColor: c.bgPrimary,
            extendBody: true,
            extendBodyBehindAppBar: false,
            body: SafeArea(
              bottom: false,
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
                      key: const ValueKey<String>('dashboard_scroll_view'),
                      padding: EdgeInsets.only(
                        top: 20,
                        bottom: isMobileNav ? 96 : 24,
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
          ),
        ),

        // Плавающая стеклянная капсула навигации поверх Scaffold (как в YouTube)
        if (isMobileNav)
          Positioned(
            left: 0,
            right: 0,
            bottom: capsuleBottomOffset,
            child: Center(
              child: _ChampBottomNavBar(
                currentIndex: _mobileTabIndex,
                onTap: (index) => setState(() => _mobileTabIndex = index),
              ),
            ),
          ),
      ],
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

/// Компактная центрированная мини-капсула навигации для мобильных экранов (`width < 768`):
/// - Высота `52 px`, скругление `30 px`, горизонтальные поля от краёв экрана не менее `32 px`.
/// - Полупрозрачное матовое стекло (`BackdropFilter` blur `22`), лента контента плавно
///   просвечивает под капсулой и вокруг неё до самого нижнего края дисплея (как в YouTube).
/// - 4 компактные кнопки (Обзор, Кошельки, Цели, Аналитика): иконка `18 px` + подпись `10 px`,
///   активная вкладка выделяется внутренней пилюлей `BorderRadius.circular(20)`.
class _ChampBottomNavBar extends StatelessWidget {
  const _ChampBottomNavBar({
    required this.currentIndex,
    required this.onTap,
  });

  final int currentIndex;
  final ValueChanged<int> onTap;

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;

    final capsuleBg =
        isDark ? const Color(0xCC121216) : const Color(0xD9FFFFFF);
    final capsuleBorder =
        isDark ? const Color(0x22FFFFFF) : const Color(0x18000000);
    final capsuleShadow =
        isDark ? const Color(0x55000000) : const Color(0x14000000);

    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 32),
      child: DecoratedBox(
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(30),
          boxShadow: <BoxShadow>[
            BoxShadow(
              color: capsuleShadow,
              blurRadius: 20,
              offset: const Offset(0, 6),
            ),
          ],
        ),
        child: ClipRRect(
          key: const ValueKey<String>('champ_nav_capsule'),
          borderRadius: BorderRadius.circular(30),
          child: BackdropFilter(
            filter: ui.ImageFilter.blur(sigmaX: 22, sigmaY: 22),
            child: Container(
              height: 52,
              padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 4),
              decoration: BoxDecoration(
                color: capsuleBg,
                borderRadius: BorderRadius.circular(30),
                border: Border.all(color: capsuleBorder, width: 1),
              ),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: <Widget>[
                  _BottomNavItem(
                    label: 'Обзор',
                    icon: Icons.dashboard_outlined,
                    activeIcon: Icons.dashboard_rounded,
                    selected: currentIndex == 0,
                    isDark: isDark,
                    onTap: () => onTap(0),
                  ),
                  _BottomNavItem(
                    label: 'Кошельки',
                    icon: Icons.account_balance_wallet_outlined,
                    activeIcon: Icons.account_balance_wallet_rounded,
                    selected: currentIndex == 1,
                    isDark: isDark,
                    onTap: () => onTap(1),
                  ),
                  _BottomNavItem(
                    label: 'Цели',
                    icon: Icons.flag_outlined,
                    activeIcon: Icons.flag_rounded,
                    selected: currentIndex == 2,
                    isDark: isDark,
                    onTap: () => onTap(2),
                  ),
                  _BottomNavItem(
                    label: 'Аналитика',
                    icon: Icons.pie_chart_outline_rounded,
                    activeIcon: Icons.pie_chart_rounded,
                    selected: currentIndex == 3,
                    isDark: isDark,
                    onTap: () => onTap(3),
                  ),
                ],
              ),
            ),
          ),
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
    required this.isDark,
    required this.onTap,
  });

  final String label;
  final IconData icon;
  final IconData activeIcon;
  final bool selected;
  final bool isDark;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final pillColor = selected
        ? (isDark ? const Color(0xFFFFFFFF) : const Color(0xFF000000))
        : Colors.transparent;
    final foreground = selected
        ? (isDark ? const Color(0xFF000000) : const Color(0xFFFFFFFF))
        : (isDark ? const Color(0xFFA1A1AA) : const Color(0xFF52525B));

    return Flexible(
      child: Material(
        color: Colors.transparent,
        child: InkWell(
          onTap: onTap,
          borderRadius: BorderRadius.circular(20),
          child: AnimatedContainer(
            duration: const Duration(milliseconds: 180),
            curve: Curves.easeOutCubic,
            height: 42,
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 3),
            decoration: BoxDecoration(
              color: pillColor,
              borderRadius: BorderRadius.circular(20),
            ),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              mainAxisAlignment: MainAxisAlignment.center,
              children: <Widget>[
                Icon(
                  selected ? activeIcon : icon,
                  size: 18,
                  color: foreground,
                ),
                const SizedBox(height: 2),
                Text(
                  label,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: ChampTypography.mono(
                    fontSize: 10,
                    height: 1.05,
                    fontWeight: selected ? FontWeight.w700 : FontWeight.w500,
                    color: foreground,
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
