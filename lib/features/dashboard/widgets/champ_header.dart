import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/theme/champ_theme.dart';
import '../../../core/theme/champ_widgets.dart';
import '../../../models/models.dart';
import '../../../services/biometric_auth_service.dart';
import '../../../services/champ_state_provider.dart';

/// Монохромная верхняя панель навигации с логотипом CHAMP, виджетом курсов валют,
/// индикатором источника/времени обновления, кнопкой сервера DigitalOcean / Face ID и переключателем темы.
///
/// На узких экранах iPhone (< 760px) использует двухстрочную компоновку:
/// 1-я строка: логотип + все 6 компактных иконок действий (включая сервер и `{}`), без обрезания справа.
/// 2-я строка: полноширинный бейдж курсов USD / EUR / USDT.
class ChampHeader extends ConsumerWidget {
  const ChampHeader({
    super.key,
    required this.onOpenRates,
    required this.onRefreshRates,
    required this.onOpenAiSettings,
    required this.onOpenSyncSecurity,
    required this.onOpenBackup,
    required this.onOpenReset,
  });

  final VoidCallback onOpenRates;
  final VoidCallback onRefreshRates;
  final VoidCallback onOpenAiSettings;
  final VoidCallback onOpenSyncSecurity;
  final VoidCallback onOpenBackup;
  final VoidCallback onOpenReset;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final c = context.champColors;
    final state = ref.watch(champStateProvider);
    final syncState = ref.watch(ratesSyncStateProvider);
    final vaultSync = ref.watch(vaultSyncStateProvider);
    final lockEnabled =
        ref.watch(securityLockProvider.select((s) => s.isEnabled));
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
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
            child: LayoutBuilder(
              builder: (context, constraints) {
                final isCompact = constraints.maxWidth < 760;

                final actionButtons = _buildActionButtons(
                  c: c,
                  isCompact: isCompact,
                  isDark: state.isDark,
                  isRefreshing: syncState.isRefreshing,
                  hasGeminiKey: hasGeminiKey,
                  isVaultConnected: vaultSync.isConnected,
                  isVaultSyncing: vaultSync.isSyncing,
                  isLockEnabled: lockEnabled,
                  onToggleTheme: notifier.toggleTheme,
                );

                final ratesBadge = _buildRatesBadge(
                  c: c,
                  state: state,
                  isCompact: isCompact,
                );

                if (isCompact) {
                  // Компактная двухстрочная мобильная шапка для iPhone:
                  // все 6 иконок (включая DigitalOcean и `{}`) полностью помещаются в 1-й строке без обрезания.
                  return Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: <Widget>[
                      Row(
                        children: <Widget>[
                          _buildBrand(c: c, isCompact: true),
                          const Spacer(),
                          ...actionButtons,
                        ],
                      ),
                      const SizedBox(height: 8),
                      ratesBadge,
                    ],
                  );
                }

                // Просторная однострочная шапка для планшетов и macOS/Web.
                return Wrap(
                  alignment: WrapAlignment.spaceBetween,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  spacing: 12,
                  runSpacing: 10,
                  children: <Widget>[
                    _buildBrand(c: c, isCompact: false),
                    Row(
                      mainAxisSize: MainAxisSize.min,
                      children: <Widget>[
                        ratesBadge,
                        const SizedBox(width: 8),
                        ...actionButtons,
                      ],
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

  Widget _buildBrand({
    required ChampColors c,
    required bool isCompact,
  }) {
    final logoSize = isCompact ? 30.0 : 36.0;
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: <Widget>[
        Container(
          width: logoSize,
          height: logoSize,
          decoration: BoxDecoration(
            color: c.accentBg,
            borderRadius: BorderRadius.circular(7),
            border: Border.all(color: c.borderStrong),
          ),
          alignment: Alignment.center,
          child: Text(
            'C',
            style: ChampTypography.mono(
              fontSize: isCompact ? 16 : 18,
              fontWeight: FontWeight.w800,
              color: c.accentText,
            ),
          ),
        ),
        const SizedBox(width: 8),
        Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: <Widget>[
            Row(
              mainAxisSize: MainAxisSize.min,
              children: <Widget>[
                Text(
                  'CHAMP',
                  style: ChampTypography.brand(
                    fontSize: isCompact ? 15.5 : 17,
                    fontWeight: FontWeight.w800,
                    letterSpacing: -0.4,
                    color: c.textPrimary,
                  ),
                ),
                if (!isCompact) ...[
                  const SizedBox(width: 8),
                  const ChampBadge(label: 'FINANCE UA'),
                ],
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
    );
  }

  Widget _buildRatesBadge({
    required ChampColors c,
    required ChampAppState state,
    required bool isCompact,
  }) {
    final content = Row(
      mainAxisSize: MainAxisSize.min,
      children: <Widget>[
        _RatePair(
          code: 'USD',
          value: state.rates.usd.toStringAsFixed(2),
          compact: isCompact,
        ),
        _RateDivider(color: c.border, compact: isCompact),
        _RatePair(
          code: 'EUR',
          value: state.rates.eur.toStringAsFixed(2),
          compact: isCompact,
        ),
        _RateDivider(color: c.border, compact: isCompact),
        _RatePair(
          code: 'USDT',
          value: state.rates.usdt.toStringAsFixed(2),
          compact: isCompact,
        ),
        if (!isCompact) ...[
          _RateDivider(color: c.border, compact: false),
          _RatesSourcePill(
            label: state.rates.statusBadgeText,
            isOffline: state.rates.isOfflineCache,
          ),
        ],
        SizedBox(width: isCompact ? 6 : 8),
        Icon(
          Icons.tune_rounded,
          size: 14,
          color: c.textSecondary,
        ),
      ],
    );

    return ChampCard(
      onTap: onOpenRates,
      borderRadius: 7,
      padding: EdgeInsets.symmetric(
        horizontal: isCompact ? 10 : 11,
        vertical: 7,
      ),
      child: isCompact
          ? FittedBox(
              fit: BoxFit.scaleDown,
              alignment: Alignment.center,
              child: content,
            )
          : content,
    );
  }

  List<Widget> _buildActionButtons({
    required ChampColors c,
    required bool isCompact,
    required bool isDark,
    required bool isRefreshing,
    required bool hasGeminiKey,
    required bool isVaultConnected,
    required bool isVaultSyncing,
    required bool isLockEnabled,
    required VoidCallback onToggleTheme,
  }) {
    final gap = isCompact ? 4.0 : 8.0;
    final btnHeight = isCompact ? 32.0 : 38.0;
    final btnPad = EdgeInsets.all(isCompact ? 6.0 : 9.0);
    final iconSize = isCompact ? 14.5 : 17.0;

    return <Widget>[
      Tooltip(
        message: isVaultConnected
            ? 'DigitalOcean подключён • Face ID / PIN'
            : 'Сервер DigitalOcean и защита Face ID / PIN',
        child: ChampOutlineButton(
          onPressed: onOpenSyncSecurity,
          minHeight: btnHeight,
          padding: btnPad,
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: <Widget>[
              if (isVaultSyncing)
                SizedBox(
                  width: iconSize - 2,
                  height: iconSize - 2,
                  child: CircularProgressIndicator(
                    strokeWidth: 1.8,
                    color: c.textPrimary,
                  ),
                )
              else
                Icon(
                  isVaultConnected
                      ? Icons.cloud_done_outlined
                      : Icons.cloud_outlined,
                  size: iconSize,
                ),
              if (isVaultConnected || isLockEnabled) ...[
                const SizedBox(width: 2.5),
                Container(
                  width: 4,
                  height: 4,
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
      SizedBox(width: gap),
      Tooltip(
        message: isRefreshing
            ? 'Обновление курсов...'
            : 'Обновить курсы НБУ / Monobank',
        child: ChampOutlineButton(
          onPressed: isRefreshing ? null : onRefreshRates,
          minHeight: btnHeight,
          padding: btnPad,
          child: isRefreshing
              ? SizedBox(
                  width: iconSize - 2,
                  height: iconSize - 2,
                  child: CircularProgressIndicator(
                    strokeWidth: 1.8,
                    color: c.textPrimary,
                  ),
                )
              : Icon(Icons.sync_rounded, size: iconSize),
        ),
      ),
      SizedBox(width: gap),
      Tooltip(
        message: hasGeminiKey
            ? 'Настройки Gemini AI (ключ активен)'
            : 'Настройки Gemini AI',
        child: ChampOutlineButton(
          onPressed: onOpenAiSettings,
          minHeight: btnHeight,
          padding: btnPad,
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: <Widget>[
              Icon(Icons.auto_awesome_outlined, size: iconSize - 0.5),
              if (hasGeminiKey) ...[
                const SizedBox(width: 2.5),
                Container(
                  width: 4,
                  height: 4,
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
      SizedBox(width: gap),
      Tooltip(
        message: isDark ? 'Crisp Light тема' : 'OLED Dark тема',
        child: ChampOutlineButton(
          onPressed: onToggleTheme,
          minHeight: btnHeight,
          padding: btnPad,
          child: Icon(
            isDark ? Icons.light_mode_outlined : Icons.dark_mode_outlined,
            size: iconSize,
          ),
        ),
      ),
      SizedBox(width: gap),
      Tooltip(
        message: 'JSON Экспорт / Импорт и очистка данных',
        child: ChampOutlineButton(
          onPressed: onOpenBackup,
          minHeight: btnHeight,
          padding: btnPad,
          child: Icon(Icons.data_object_rounded, size: iconSize),
        ),
      ),
      SizedBox(width: gap),
      Tooltip(
        message: 'Сбросить к демо-данным',
        child: ChampOutlineButton(
          onPressed: onOpenReset,
          minHeight: btnHeight,
          padding: btnPad,
          child: Icon(Icons.refresh_rounded, size: iconSize),
        ),
      ),
    ];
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
  const _RatePair({
    required this.code,
    required this.value,
    this.compact = false,
  });

  final String code;
  final String value;
  final bool compact;

  @override
  Widget build(BuildContext context) {
    final c = context.champColors;
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: <Widget>[
        Text(
          code,
          style: ChampTypography.mono(
            fontSize: compact ? 10.5 : 11,
            color: c.textSecondary,
          ),
        ),
        SizedBox(width: compact ? 4 : 5),
        Text(
          value,
          style: ChampTypography.mono(
            fontSize: compact ? 11 : 11.5,
            fontWeight: FontWeight.w700,
            color: c.textPrimary,
          ),
        ),
      ],
    );
  }
}

class _RateDivider extends StatelessWidget {
  const _RateDivider({
    required this.color,
    this.compact = false,
  });

  final Color color;
  final bool compact;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: EdgeInsets.symmetric(horizontal: compact ? 6 : 8),
      child: Text(
        '|',
        style: ChampTypography.mono(fontSize: 11, color: color),
      ),
    );
  }
}
