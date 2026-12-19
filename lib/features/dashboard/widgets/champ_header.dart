import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../../core/theme/champ_theme.dart';
import '../../../core/theme/champ_widgets.dart';
import '../../../services/champ_state_provider.dart';

/// Монохромная верхняя панель навигации с логотипом CHAMP, виджетом курсов валют,
/// индикатором источника/времени обновления, кнопкой ручной синхронизации и переключателем темы.
class ChampHeader extends ConsumerWidget {
  const ChampHeader({
    super.key,
    required this.onOpenRates,
    required this.onRefreshRates,
    required this.onOpenAiSettings,
    required this.onOpenBackup,
    required this.onOpenReset,
  });

  final VoidCallback onOpenRates;
  final VoidCallback onRefreshRates;
  final VoidCallback onOpenAiSettings;
  final VoidCallback onOpenBackup;
  final VoidCallback onOpenReset;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final c = context.champColors;
    final state = ref.watch(champStateProvider);
    final syncState = ref.watch(ratesSyncStateProvider);
    final hasGeminiKey = ref.watch(geminiApiKeyProvider).isNotEmpty;
    final notifier = ref.read(champStateProvider.notifier);

    return Container(
      width: double.infinity,
      decoration: BoxDecoration(
        color: c.bgPrimary,
        border: Border(bottom: BorderSide(color: c.border)),
      ),
      child: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 1280),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
            child: LayoutBuilder(
              builder: (context, constraints) {
                final isCompact = constraints.maxWidth < 760;
                return Wrap(
                  alignment: WrapAlignment.spaceBetween,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  spacing: 12,
                  runSpacing: 10,
                  children: <Widget>[
                    // Логотип и подпись CHAMP
                    Row(
                      mainAxisSize: MainAxisSize.min,
                      children: <Widget>[
                        Container(
                          width: 36,
                          height: 36,
                          decoration: BoxDecoration(
                            color: c.accentBg,
                            borderRadius: BorderRadius.circular(7),
                            border: Border.all(color: c.borderStrong),
                          ),
                          alignment: Alignment.center,
                          child: Text(
                            'C',
                            style: ChampTypography.mono(
                              fontSize: 18,
                              fontWeight: FontWeight.w800,
                              color: c.accentText,
                            ),
                          ),
                        ),
                        const SizedBox(width: 10),
                        Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: <Widget>[
                            Row(
                              mainAxisSize: MainAxisSize.min,
                              children: <Widget>[
                                Text(
                                  'CHAMP',
                                  style: TextStyle(
                                    fontSize: 17,
                                    fontWeight: FontWeight.w800,
                                    letterSpacing: -0.4,
                                    color: c.textPrimary,
                                  ),
                                ),
                                const SizedBox(width: 8),
                                const ChampBadge(label: 'FINANCE UA'),
                              ],
                            ),
                            if (!isCompact)
                              Text(
                                'Минималистичный контроль капитала',
                                style: TextStyle(
                                  fontSize: 11,
                                  color: c.textSecondary,
                                ),
                              ),
                          ],
                        ),
                      ],
                    ),

                    // Виджет курсов + статус источника + кнопка обновления + действия
                    SingleChildScrollView(
                      scrollDirection: Axis.horizontal,
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: <Widget>[
                          ChampCard(
                            onTap: onOpenRates,
                            borderRadius: 7,
                            padding: const EdgeInsets.symmetric(
                              horizontal: 11,
                              vertical: 7,
                            ),
                            child: Row(
                              mainAxisSize: MainAxisSize.min,
                              children: <Widget>[
                                _RatePair(
                                  code: 'USD',
                                  value: state.rates.usd.toStringAsFixed(2),
                                ),
                                _RateDivider(color: c.border),
                                _RatePair(
                                  code: 'EUR',
                                  value: state.rates.eur.toStringAsFixed(2),
                                ),
                                _RateDivider(color: c.border),
                                _RatePair(
                                  code: 'USDT',
                                  value: state.rates.usdt.toStringAsFixed(2),
                                ),
                                if (!isCompact) ...[
                                  _RateDivider(color: c.border),
                                  _RatesSourcePill(
                                    label: state.rates.statusBadgeText,
                                    isOffline: state.rates.isOfflineCache,
                                  ),
                                ],
                                const SizedBox(width: 8),
                                Icon(
                                  Icons.tune_rounded,
                                  size: 14,
                                  color: c.textSecondary,
                                ),
                              ],
                            ),
                          ),
                          const SizedBox(width: 8),
                          Tooltip(
                            message: syncState.isRefreshing
                                ? 'Обновление курсов...'
                                : 'Обновить курсы НБУ / Monobank',
                            child: ChampOutlineButton(
                              onPressed:
                                  syncState.isRefreshing ? null : onRefreshRates,
                              minHeight: 38,
                              padding: const EdgeInsets.all(9),
                              child: syncState.isRefreshing
                                  ? SizedBox(
                                      width: 15,
                                      height: 15,
                                      child: CircularProgressIndicator(
                                        strokeWidth: 1.8,
                                        color: c.textPrimary,
                                      ),
                                    )
                                  : const Icon(Icons.sync_rounded, size: 17),
                            ),
                          ),
                          const SizedBox(width: 8),
                          Tooltip(
                            message: hasGeminiKey
                                ? 'Настройки Gemini AI (ключ активен)'
                                : 'Настройки Gemini AI',
                            child: ChampOutlineButton(
                              onPressed: onOpenAiSettings,
                              minHeight: 38,
                              padding: const EdgeInsets.symmetric(
                                horizontal: 9,
                                vertical: 9,
                              ),
                              child: Row(
                                mainAxisSize: MainAxisSize.min,
                                children: <Widget>[
                                  const Icon(
                                    Icons.auto_awesome_outlined,
                                    size: 16,
                                  ),
                                  if (hasGeminiKey) ...[
                                    const SizedBox(width: 4),
                                    Container(
                                      width: 5,
                                      height: 5,
                                      decoration: BoxDecoration(
                                        color: c.textPrimary,
                                        shape: BoxShape.circle,
                                      ),
                                    ),
                                  ],
                                ],
                              ),
                            ),
                          ),
                          const SizedBox(width: 8),
                          Tooltip(
                            message: state.isDark
                                ? 'Crisp Light тема'
                                : 'OLED Dark тема',
                            child: ChampOutlineButton(
                              onPressed: notifier.toggleTheme,
                              minHeight: 38,
                              padding: const EdgeInsets.all(9),
                              child: Icon(
                                state.isDark
                                    ? Icons.light_mode_outlined
                                    : Icons.dark_mode_outlined,
                                size: 17,
                              ),
                            ),
                          ),
                          const SizedBox(width: 8),
                          Tooltip(
                            message: 'JSON Экспорт / Импорт',
                            child: ChampOutlineButton(
                              onPressed: onOpenBackup,
                              minHeight: 38,
                              padding: const EdgeInsets.all(9),
                              child: const Icon(
                                Icons.data_object_rounded,
                                size: 17,
                              ),
                            ),
                          ),
                          const SizedBox(width: 8),
                          Tooltip(
                            message: 'Сбросить к демо-данным',
                            child: ChampOutlineButton(
                              onPressed: onOpenReset,
                              minHeight: 38,
                              padding: const EdgeInsets.all(9),
                              child: const Icon(
                                Icons.refresh_rounded,
                                size: 17,
                              ),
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
    );
  }
}

class _RatesSourcePill extends StatelessWidget {
  const _RatesSourcePill({
    required this.label,
    required this.isOffline,
  });

  final String label;
  final bool isOffline;

  @override
  Widget build(BuildContext context) {
    final c = context.champColors;
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: <Widget>[
        Icon(
          isOffline ? Icons.cloud_off_outlined : Icons.bolt_rounded,
          size: 12,
          color: isOffline ? c.textSecondary : c.textPrimary,
        ),
        const SizedBox(width: 4),
        Text(
          label,
          style: ChampTypography.mono(
            fontSize: 10.5,
            color: c.textSecondary,
          ),
        ),
      ],
    );
  }
}

class _RatePair extends StatelessWidget {
  const _RatePair({required this.code, required this.value});

  final String code;
  final String value;

  @override
  Widget build(BuildContext context) {
    final c = context.champColors;
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: <Widget>[
        Text(
          code,
          style: ChampTypography.mono(fontSize: 11, color: c.textSecondary),
        ),
        const SizedBox(width: 5),
        Text(
          value,
          style: ChampTypography.mono(
            fontSize: 11.5,
            fontWeight: FontWeight.w700,
            color: c.textPrimary,
          ),
        ),
      ],
    );
  }
}

class _RateDivider extends StatelessWidget {
  const _RateDivider({required this.color});

  final Color color;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 8),
      child: Text(
        '|',
        style: ChampTypography.mono(fontSize: 11, color: color),
      ),
    );
  }
}
