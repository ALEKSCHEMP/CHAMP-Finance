import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/theme/champ_theme.dart';
import '../../../core/theme/champ_widgets.dart';
import '../../../models/models.dart';
import '../../../services/biometric_auth_service.dart';
import '../../../services/champ_state_provider.dart';

/// Минималистичная верхняя панель CHAMP Finance.
///
/// Слева — фирменный логотип `CHAMP` в единой геометрической типографике,
/// справа — одна компактная кнопка меню `40×40` (скругление `12`, тонкая монохромная рамка),
/// открывающая строгое нижнее модальное окно со всеми 6 системными действиями.
class ChampHeader extends ConsumerWidget {
  const ChampHeader({
    super.key,
    required this.onOpenRates,
    required this.onRefreshRates,
    required this.onSyncVault,
    required this.onOpenAiSettings,
    required this.onOpenSyncSecurity,
    required this.onOpenBackup,
    required this.onOpenReset,
  });

  final VoidCallback onOpenRates;
  final VoidCallback onRefreshRates;
  final VoidCallback onSyncVault;
  final VoidCallback onOpenAiSettings;
  final VoidCallback onOpenSyncSecurity;
  final VoidCallback onOpenBackup;
  final VoidCallback onOpenReset;

  void _openMenuSheet(BuildContext context, WidgetRef ref) {
    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      barrierColor: Colors.black.withOpacity(0.72),
      builder: (sheetContext) {
        return _ChampHeaderMenuSheet(
          onOpenSyncSecurity: () {
            Navigator.of(sheetContext).pop();
            onOpenSyncSecurity();
          },
          onSyncVault: () {
            Navigator.of(sheetContext).pop();
            onSyncVault();
          },
          onOpenAiSettings: () {
            Navigator.of(sheetContext).pop();
            onOpenAiSettings();
          },
          onOpenBackup: () {
            Navigator.of(sheetContext).pop();
            onOpenBackup();
          },
          onRefreshRates: () {
            Navigator.of(sheetContext).pop();
            onRefreshRates();
          },
          onOpenReset: () {
            Navigator.of(sheetContext).pop();
            onOpenReset();
          },
        );
      },
    );
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final c = context.champColors;
    final state = ref.watch(champStateProvider);
    final syncState = ref.watch(ratesSyncStateProvider);
    final vaultSync = ref.watch(vaultSyncStateProvider);
    final hasActiveIndicator =
        vaultSync.isConnected || vaultSync.isSyncing || syncState.isRefreshing;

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
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
            child: LayoutBuilder(
              builder: (context, constraints) {
                final isCompact = constraints.maxWidth < 760;

                final menuButton = _HeaderMenuButton(
                  isBusy: vaultSync.isSyncing || syncState.isRefreshing,
                  hasActiveDot: hasActiveIndicator,
                  onTap: () => _openMenuSheet(context, ref),
                );

                final ratesBadge = _buildRatesBadge(
                  c: c,
                  state: state,
                  isCompact: isCompact,
                );

                if (isCompact) {
                  // Чистая двухстрочная мобильная шапка:
                  // 1-я строка: логотип CHAMP слева + одна кнопка меню `40×40` справа.
                  // 2-я строка: компактный бейдж курсов USD / EUR / USDT.
                  return Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: <Widget>[
                      Row(
                        children: <Widget>[
                          _buildBrand(c: c, isCompact: true),
                          const Spacer(),
                          menuButton,
                        ],
                      ),
                      const SizedBox(height: 8),
                      ratesBadge,
                    ],
                  );
                }

                // Десктопная однострочная шапка: логотип слева, курсы + кнопка меню справа.
                return Row(
                  children: <Widget>[
                    _buildBrand(c: c, isCompact: false),
                    const Spacer(),
                    ratesBadge,
                    const SizedBox(width: 10),
                    menuButton,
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
    return Row(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.baseline,
      textBaseline: TextBaseline.alphabetic,
      children: <Widget>[
        Text(
          'CHAMP',
          style: ChampTypography.brand(
            fontSize: isCompact ? 18 : 19.5,
            fontWeight: FontWeight.w800,
            letterSpacing: 1.1,
            color: c.textPrimary,
          ),
        ),
        const SizedBox(width: 6),
        Text(
          'FINANCE',
          style: ChampTypography.brand(
            fontSize: isCompact ? 11 : 12,
            fontWeight: FontWeight.w300,
            letterSpacing: 2.6,
            color: c.textSecondary,
          ),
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
      borderRadius: 8,
      padding: EdgeInsets.symmetric(
        horizontal: isCompact ? 10 : 12,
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
}

/// Единая минималистичная кнопка меню (`40×40`, скругление `12`, тонкая монохромная рамка).
class _HeaderMenuButton extends StatelessWidget {
  const _HeaderMenuButton({
    required this.isBusy,
    required this.hasActiveDot,
    required this.onTap,
  });

  final bool isBusy;
  final bool hasActiveDot;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final c = context.champColors;
    return Tooltip(
      message: 'Меню CHAMP',
      child: Material(
        color: c.bgSecondary,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(12),
          side: BorderSide(color: c.border),
        ),
        child: InkWell(
          onTap: onTap,
          borderRadius: BorderRadius.circular(12),
          child: SizedBox(
            width: 40,
            height: 40,
            child: Stack(
              alignment: Alignment.center,
              children: <Widget>[
                if (isBusy)
                  SizedBox(
                    width: 16,
                    height: 16,
                    child: CircularProgressIndicator(
                      strokeWidth: 1.8,
                      color: c.textPrimary,
                    ),
                  )
                else
                  Icon(
                    Icons.menu_rounded,
                    size: 20,
                    color: c.textPrimary,
                  ),
                if (hasActiveDot && !isBusy)
                  Positioned(
                    top: 8,
                    right: 8,
                    child: Container(
                      width: 5,
                      height: 5,
                      decoration: BoxDecoration(
                        color: c.textPrimary,
                        shape: BoxShape.circle,
                      ),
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

/// Нижнее модальное меню CHAMP в строгом монохромном стиле (`#0F0F12` в dark / `#FFFFFF` в light).
class _ChampHeaderMenuSheet extends ConsumerWidget {
  const _ChampHeaderMenuSheet({
    required this.onOpenSyncSecurity,
    required this.onSyncVault,
    required this.onOpenAiSettings,
    required this.onOpenBackup,
    required this.onRefreshRates,
    required this.onOpenReset,
  });

  final VoidCallback onOpenSyncSecurity;
  final VoidCallback onSyncVault;
  final VoidCallback onOpenAiSettings;
  final VoidCallback onOpenBackup;
  final VoidCallback onRefreshRates;
  final VoidCallback onOpenReset;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final c = context.champColors;
    final state = ref.watch(champStateProvider);
    final ratesSync = ref.watch(ratesSyncStateProvider);
    final vaultSync = ref.watch(vaultSyncStateProvider);
    final lockEnabled =
        ref.watch(securityLockProvider.select((s) => s.isEnabled));
    final hasGeminiKey = ref.watch(geminiApiKeyProvider).isNotEmpty;
    final notifier = ref.read(champStateProvider.notifier);

    final isDark = Theme.of(context).brightness == Brightness.dark;
    final themeMode = state.themeMode;
    final sheetBg = isDark ? const Color(0xFF0F0F12) : const Color(0xFFFFFFFF);
    final itemBg = isDark ? const Color(0xFF16161A) : const Color(0xFFFAFAFA);

    final cloudSubtitle = vaultSync.isConnected
        ? 'Подключено • @${vaultSync.config.username}${lockEnabled ? ' • Face ID' : ''}'
        : (lockEnabled
            ? 'Локальный режим • Face ID активен'
            : 'DigitalOcean Vault и защита Face ID / PIN');

    final syncSubtitle = vaultSync.isSyncing
        ? 'Выполняется синхронизация...'
        : (vaultSync.isConnected
            ? 'Загрузить и отправить изменения на сервер'
            : 'Подключите сервер для синхронизации');

    final aiSubtitle = hasGeminiKey
        ? 'Gemini 3.8 Flash активен (текст и чеки)'
        : 'Локальный режим • Указать ключ Google AI Studio';

    final themeSubtitle = switch (themeMode) {
      ThemeMode.light => 'Crisp Light (Светлая)',
      ThemeMode.dark => 'OLED Dark (Тёмная)',
      ThemeMode.system =>
        'Как в системе (сейчас: ${isDark ? 'Тёмная' : 'Светлая'})',
    };

    final ratesSubtitle = ratesSync.isRefreshing
        ? 'Обновление курсов НБУ / Monobank...'
        : 'Курсы: ${state.rates.statusBadgeText}';

    return Container(
      decoration: BoxDecoration(
        color: sheetBg,
        borderRadius: const BorderRadius.vertical(top: Radius.circular(24)),
        border: Border(
          top: BorderSide(color: c.border),
          left: BorderSide(color: c.border),
          right: BorderSide(color: c.border),
        ),
      ),
      child: SafeArea(
        top: false,
        child: SingleChildScrollView(
          padding: const EdgeInsets.fromLTRB(18, 12, 18, 20),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: <Widget>[
              // Полоска захвата сверху
              Center(
                child: Container(
                  width: 38,
                  height: 4,
                  decoration: BoxDecoration(
                    color: c.border,
                    borderRadius: BorderRadius.circular(2),
                  ),
                ),
              ),
              const SizedBox(height: 14),

              // Заголовок нижнего меню
              Row(
                children: <Widget>[
                  Expanded(
                    child: Text(
                      'МЕНЮ CHAMP',
                      style: ChampTypography.mono(
                        fontSize: 12,
                        fontWeight: FontWeight.w700,
                        letterSpacing: 1.0,
                        color: c.textPrimary,
                      ),
                    ),
                  ),
                  IconButton(
                    onPressed: () => Navigator.of(context).pop(),
                    icon: Icon(
                      Icons.close_rounded,
                      size: 18,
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
              const SizedBox(height: 10),

              // 1) Облако и аккаунт
              _MenuActionTile(
                icon: vaultSync.isConnected
                    ? Icons.cloud_done_outlined
                    : Icons.cloud_outlined,
                title: 'Облако и аккаунт',
                subtitle: cloudSubtitle,
                badgeLabel: vaultSync.isConnected ? 'ONLINE' : 'LOCAL',
                badgeInverted: vaultSync.isConnected,
                tileBackground: itemBg,
                onTap: onOpenSyncSecurity,
              ),
              const SizedBox(height: 8),

              // 2) Синхронизировать данные
              _MenuActionTile(
                icon: Icons.sync_rounded,
                title: 'Синхронизировать данные',
                subtitle: syncSubtitle,
                tileBackground: itemBg,
                onTap: onSyncVault,
              ),
              const SizedBox(height: 8),

              // 3) Gemini AI — настройки ключа
              _MenuActionTile(
                icon: Icons.auto_awesome_outlined,
                title: 'Gemini AI — настройки ключа',
                subtitle: aiSubtitle,
                badgeLabel: hasGeminiKey ? 'GEMINI' : 'LOCAL',
                badgeInverted: hasGeminiKey,
                tileBackground: itemBg,
                onTap: onOpenAiSettings,
              ),
              const SizedBox(height: 8),

              // 4) Тема оформления: 3 режима (Светлая / Тёмная / Система)
              _ThemeModeMenuCard(
                themeMode: themeMode,
                isCurrentlyDark: isDark,
                subtitle: themeSubtitle,
                tileBackground: itemBg,
                onChanged: notifier.setThemeMode,
              ),
              const SizedBox(height: 8),

              // 5) Резервная копия / JSON
              _MenuActionTile(
                icon: Icons.data_object_rounded,
                title: 'Резервная копия / JSON',
                subtitle: 'Экспорт, импорт и очистка с чистого листа',
                tileBackground: itemBg,
                onTap: onOpenBackup,
              ),
              const SizedBox(height: 8),

              // 6) Обновить курсы и данные
              _MenuActionTile(
                icon: Icons.currency_exchange_rounded,
                title: 'Обновить курсы и данные',
                subtitle: ratesSubtitle,
                tileBackground: itemBg,
                onTap: onRefreshRates,
              ),

              const SizedBox(height: 12),
              Align(
                alignment: Alignment.center,
                child: TextButton.icon(
                  onPressed: onOpenReset,
                  icon: Icon(
                    Icons.refresh_rounded,
                    size: 14,
                    color: c.textSecondary,
                  ),
                  label: Text(
                    'Сбросить к демо-данным',
                    style: ChampTypography.mono(
                      fontSize: 11,
                      color: c.textSecondary,
                    ),
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Монохромный пункт меню «Тема оформления» с трёхпозиционным сегментным
/// переключателем: Светлая / Тёмная / Система.
class _ThemeModeMenuCard extends StatelessWidget {
  const _ThemeModeMenuCard({
    required this.themeMode,
    required this.isCurrentlyDark,
    required this.subtitle,
    required this.tileBackground,
    required this.onChanged,
  });

  final ThemeMode themeMode;
  final bool isCurrentlyDark;
  final String subtitle;
  final Color tileBackground;
  final ValueChanged<ThemeMode> onChanged;

  IconData _leadingIcon() {
    switch (themeMode) {
      case ThemeMode.light:
        return Icons.light_mode_outlined;
      case ThemeMode.dark:
        return Icons.dark_mode_outlined;
      case ThemeMode.system:
        return Icons.brightness_auto_outlined;
    }
  }

  @override
  Widget build(BuildContext context) {
    final c = context.champColors;
    const options = <({ThemeMode mode, String label})>[
      (mode: ThemeMode.light, label: 'Светлая'),
      (mode: ThemeMode.dark, label: 'Тёмная'),
      (mode: ThemeMode.system, label: 'Система'),
    ];

    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: tileBackground,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: c.border),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: <Widget>[
          Row(
            children: <Widget>[
              Container(
                width: 36,
                height: 36,
                decoration: BoxDecoration(
                  color: c.bgPrimary,
                  borderRadius: BorderRadius.circular(10),
                  border: Border.all(color: c.border),
                ),
                alignment: Alignment.center,
                child: Icon(_leadingIcon(), size: 18, color: c.textPrimary),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: <Widget>[
                    Text(
                      'Тема оформления',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 13.5,
                        fontWeight: FontWeight.w600,
                        color: c.textPrimary,
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      subtitle,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: ChampTypography.mono(
                        fontSize: 10.5,
                        color: c.textSecondary,
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
          const SizedBox(height: 10),
          Container(
            key: const ValueKey<String>('theme_mode_segmented'),
            padding: const EdgeInsets.all(3),
            decoration: BoxDecoration(
              color: c.bgPrimary,
              borderRadius: BorderRadius.circular(10),
              border: Border.all(color: c.border),
            ),
            child: Row(
              children: <Widget>[
                for (final option in options)
                  Expanded(
                    child: Material(
                      color: Colors.transparent,
                      child: InkWell(
                        onTap: () => onChanged(option.mode),
                        borderRadius: BorderRadius.circular(7),
                        child: AnimatedContainer(
                          duration: const Duration(milliseconds: 160),
                          curve: Curves.easeOutCubic,
                          padding: const EdgeInsets.symmetric(
                            horizontal: 6,
                            vertical: 8,
                          ),
                          decoration: BoxDecoration(
                            color: themeMode == option.mode
                                ? c.accentBg
                                : Colors.transparent,
                            borderRadius: BorderRadius.circular(7),
                          ),
                          alignment: Alignment.center,
                          child: Text(
                            option.label,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: ChampTypography.mono(
                              fontSize: 11,
                              fontWeight: themeMode == option.mode
                                  ? FontWeight.w700
                                  : FontWeight.w500,
                              color: themeMode == option.mode
                                  ? c.accentText
                                  : c.textSecondary,
                            ),
                          ),
                        ),
                      ),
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

class _MenuActionTile extends StatelessWidget {
  const _MenuActionTile({
    required this.icon,
    required this.title,
    required this.subtitle,
    required this.tileBackground,
    required this.onTap,
    this.badgeLabel,
    this.badgeInverted = false,
  });

  final IconData icon;
  final String title;
  final String subtitle;
  final Color tileBackground;
  final VoidCallback onTap;
  final String? badgeLabel;
  final bool badgeInverted;

  @override
  Widget build(BuildContext context) {
    final c = context.champColors;
    return Material(
      color: tileBackground,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(12),
        side: BorderSide(color: c.border),
      ),
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(12),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 11),
          child: Row(
            children: <Widget>[
              Container(
                width: 36,
                height: 36,
                decoration: BoxDecoration(
                  color: c.bgPrimary,
                  borderRadius: BorderRadius.circular(10),
                  border: Border.all(color: c.border),
                ),
                alignment: Alignment.center,
                child: Icon(icon, size: 18, color: c.textPrimary),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: <Widget>[
                    Text(
                      title,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 13.5,
                        fontWeight: FontWeight.w600,
                        color: c.textPrimary,
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      subtitle,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: ChampTypography.mono(
                        fontSize: 10.5,
                        color: c.textSecondary,
                      ),
                    ),
                  ],
                ),
              ),
              if (badgeLabel != null) ...[
                const SizedBox(width: 8),
                ChampBadge(
                  label: badgeLabel!,
                  inverted: badgeInverted,
                ),
              ],
              const SizedBox(width: 6),
              Icon(
                Icons.chevron_right_rounded,
                size: 18,
                color: c.textSecondary,
              ),
            ],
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
