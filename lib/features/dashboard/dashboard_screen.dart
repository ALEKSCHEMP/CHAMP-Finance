import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/theme/champ_theme.dart';
import '../../core/theme/champ_widgets.dart';
import '../../models/models.dart';
import '../../services/champ_state_provider.dart';
import '../savings_analytics/analytics_panel.dart';
import '../savings_analytics/savings_panel.dart';
import '../smart_input/smart_input_card.dart';
import 'widgets/accounts_section.dart';
import 'widgets/champ_header.dart';
import 'widgets/champ_modals.dart';
import 'widgets/net_worth_card.dart';
import 'widgets/transactions_section.dart';

/// Main CHAMP Finance dashboard screen.
/// Adapts between one-hand iOS/Android layout (SafeArea + clean vertical stack & horizontal cards)
/// and spacious macOS/Web 12-column desktop layout (`maxWidth: 1280`).
class DashboardScreen extends ConsumerWidget {
  const DashboardScreen({super.key});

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

  Future<void> _handleRefreshRates(BuildContext context, WidgetRef ref) async {
    final outcome = await ref
        .read(champStateProvider.notifier)
        .refreshLiveRates(manual: true);
    if (!context.mounted) return;
    _notify(context, outcome.message);
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final c = context.champColors;

    return Scaffold(
      backgroundColor: c.bgPrimary,
      body: SafeArea(
        child: Column(
          children: <Widget>[
            ChampHeader(
              onOpenRates: () => showRatesModal(
                context,
                onNotify: (m) => _notify(context, m),
              ),
              onRefreshRates: () => _handleRefreshRates(context, ref),
              onOpenAiSettings: () => showAiSettingsModal(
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
                padding: const EdgeInsets.symmetric(vertical: 20),
                child: Center(
                  child: ConstrainedBox(
                    constraints: const BoxConstraints(maxWidth: 1280),
                    child: Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 16),
                      child: LayoutBuilder(
                        builder: (context, constraints) {
                          final isDesktop = constraints.maxWidth >= 960;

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
                            onRefreshRates: () =>
                                _handleRefreshRates(context, ref),
                          );

                          final smartInputCard = SmartInputCard(
                            onNotify: (m) => _notify(context, m),
                            onOpenAiSettings: () => showAiSettingsModal(
                              context,
                              onNotify: (m) => _notify(context, m),
                            ),
                          );

                          final savingsPanel = SavingsPanel(
                            onNotify: (m) => _notify(context, m),
                          );

                          const analyticsPanel = AnalyticsPanel();

                          return Column(
                            crossAxisAlignment: CrossAxisAlignment.stretch,
                            children: <Widget>[
                              // Row 1: Net Worth (5 cols) + CHAMP AI Smart Input (7 cols)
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

                              // Row 2: 7 Accounts & Wallets
                              AccountsSection(
                                onEditAccount: (acc) => showEditAccountModal(
                                  context,
                                  account: acc,
                                  onNotify: (m) => _notify(context, m),
                                ),
                              ),
                              const SizedBox(height: 22),

                              // Row 3: Auto-Savings (4 cols) + Monochrome Analytics (8 cols)
                              if (isDesktop)
                                Row(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: <Widget>[
                                    Expanded(flex: 4, child: savingsPanel),
                                    const SizedBox(width: 20),
                                    const Expanded(
                                      flex: 8,
                                      child: analyticsPanel,
                                    ),
                                  ],
                                )
                              else ...[
                                savingsPanel,
                                const SizedBox(height: 16),
                                analyticsPanel,
                              ],
                              const SizedBox(height: 22),

                              // Row 4: Transaction History
                              TransactionsSection(
                                onNotify: (m) => _notify(context, m),
                              ),
                              const SizedBox(height: 28),

                              // Футер с индикатором локального хранилища и кнопкой очистки к чистому листу
                              Container(
                                padding: const EdgeInsets.only(top: 16),
                                decoration: BoxDecoration(
                                  border: Border(
                                    top: BorderSide(color: c.border),
                                  ),
                                ),
                                child: Wrap(
                                  alignment: WrapAlignment.spaceBetween,
                                  crossAxisAlignment: WrapCrossAlignment.center,
                                  spacing: 12,
                                  runSpacing: 10,
                                  children: <Widget>[
                                    Column(
                                      crossAxisAlignment:
                                          CrossAxisAlignment.start,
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
                                      onPressed: () =>
                                          showCleanSlateConfirmModal(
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
                              ),
                            ],
                          );
                        },
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
