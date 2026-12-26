import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/theme/champ_theme.dart';
import '../../core/theme/champ_widgets.dart';
import '../../services/biometric_auth_service.dart';
import '../../services/champ_state_provider.dart';
import '../../services/remote_vault_service.dart';

enum _SyncModalTab {
  server('DigitalOcean'),
  security('Face ID / PIN');

  const _SyncModalTab(this.label);
  final String label;
}

/// Открывает единое монохромное модальное окно подключения к собственному серверу
/// DigitalOcean (JWT + изолированное хранилище) и настройки защиты входа Face ID / PIN.
Future<void> showSyncAndSecurityModal(
  BuildContext context, {
  required ValueChanged<String> onNotify,
  int initialTab = 0,
}) {
  return showDialog<void>(
    context: context,
    barrierColor: Colors.black.withOpacity(0.75),
    builder: (dialogContext) {
      final c = dialogContext.champColors;
      return Dialog(
        backgroundColor: c.bgPrimary,
        surfaceTintColor: Colors.transparent,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(10),
          side: BorderSide(color: c.border),
        ),
        insetPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 24),
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 460),
          child: SingleChildScrollView(
            padding: const EdgeInsets.all(22),
            child: _SyncSecurityBody(
              onNotify: onNotify,
              initialTab: initialTab == 1
                  ? _SyncModalTab.security
                  : _SyncModalTab.server,
            ),
          ),
        ),
      );
    },
  );
}

class _SyncSecurityBody extends ConsumerStatefulWidget {
  const _SyncSecurityBody({
    required this.onNotify,
    required this.initialTab,
  });

  final ValueChanged<String> onNotify;
  final _SyncModalTab initialTab;

  @override
  ConsumerState<_SyncSecurityBody> createState() => _SyncSecurityBodyState();
}

class _SyncSecurityBodyState extends ConsumerState<_SyncSecurityBody> {
  late _SyncModalTab _activeTab;
  bool _isRegisterMode = false;
  bool _busyAuth = false;
  bool _busyHealth = false;
  bool _busyPasskey = false;
  String? _inlineFeedback;

  late final TextEditingController _urlCtrl;
  late final TextEditingController _userCtrl;
  final TextEditingController _passCtrl = TextEditingController();
  final TextEditingController _inviteCtrl = TextEditingController();
  final TextEditingController _pinCtrl = TextEditingController();

  @override
  void initState() {
    super.initState();
    _activeTab = widget.initialTab;
    final config = ref.read(vaultSyncStateProvider).config;
    _urlCtrl = TextEditingController(
      text: config.serverUrl.trim().isNotEmpty
          ? config.serverUrl
          : RemoteVaultService.defaultServerUrl,
    );
    _userCtrl = TextEditingController(text: config.username);

    // Предзагружаем challenge с сервера, чтобы вызов Face ID в Safari iOS PWA
    // происходил синхронно в момент нажатия (без потери user-gesture).
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      ref.read(securityLockProvider.notifier).prefetchPasskeyChallenge();
    });
  }

  @override
  void dispose() {
    _urlCtrl.dispose();
    _userCtrl.dispose();
    _passCtrl.dispose();
    _inviteCtrl.dispose();
    _pinCtrl.dispose();
    super.dispose();
  }

  String _formatSyncTime(DateTime? dt) {
    if (dt == null) return 'ещё не выполнялась';
    final local = dt.toLocal();
    final hh = local.hour.toString().padLeft(2, '0');
    final mm = local.minute.toString().padLeft(2, '0');
    final dd = local.day.toString().padLeft(2, '0');
    final mo = local.month.toString().padLeft(2, '0');
    return '$dd.$mo в $hh:$mm';
  }

  Future<void> _checkServerHealth() async {
    if (_busyHealth) return;
    setState(() {
      _busyHealth = true;
      _inlineFeedback = 'Проверка доступности сервера...';
    });
    final res = await ref
        .read(remoteVaultServiceProvider)
        .checkHealth(_urlCtrl.text.trim());
    if (!mounted) return;
    setState(() {
      _busyHealth = false;
      _inlineFeedback = res.message;
    });
  }

  Future<void> _submitAuth() async {
    if (_busyAuth) return;
    setState(() {
      _busyAuth = true;
      _inlineFeedback = null;
    });

    final notifier = ref.read(champStateProvider.notifier);
    final res = _isRegisterMode
        ? await notifier.registerRemoteVault(
            serverUrl: _urlCtrl.text.trim(),
            username: _userCtrl.text.trim(),
            password: _passCtrl.text,
            inviteCode: _inviteCtrl.text.trim(),
          )
        : await notifier.loginRemoteVault(
            serverUrl: _urlCtrl.text.trim(),
            username: _userCtrl.text.trim(),
            password: _passCtrl.text,
          );

    if (!mounted) return;
    setState(() {
      _busyAuth = false;
      _inlineFeedback = res.message;
      if (res.ok) {
        _passCtrl.clear();
        _inviteCtrl.clear();
      }
    });
    if (res.ok) {
      widget.onNotify(res.message);
    }
  }

  Future<void> _forceSync() async {
    final res =
        await ref.read(champStateProvider.notifier).syncWithRemoteVault();
    if (!mounted) return;
    setState(() => _inlineFeedback = res.message);
    widget.onNotify(res.message);
  }

  Future<void> _logout() async {
    await ref.read(champStateProvider.notifier).disconnectRemoteVault();
    if (!mounted) return;
    setState(() {
      _inlineFeedback = 'Вы вышли из аккаунта. Локальные данные сохранены.';
    });
    widget.onNotify('Отключено от сервера DigitalOcean');
  }

  Future<void> _toggleLock(bool enabled) async {
    if (_busyPasskey) return;
    final username = ref.read(vaultSyncStateProvider).config.username;
    setState(() {
      _busyPasskey = true;
      if (enabled && kIsWeb) {
        _inlineFeedback = 'Запрос регистрации Face ID / Passkey в Safari...';
      }
    });
    final res = await ref.read(securityLockProvider.notifier).setLockEnabled(
          enabled,
          pin: _pinCtrl.text.trim().isNotEmpty ? _pinCtrl.text.trim() : null,
          userLabel: username.isNotEmpty ? username : 'CHAMP Finance',
        );
    if (!mounted) return;
    setState(() {
      _busyPasskey = false;
      _inlineFeedback = res.message;
      if (res.ok) _pinCtrl.clear();
    });
    widget.onNotify(res.message);
  }

  Future<void> _savePin() async {
    final res = await ref
        .read(securityLockProvider.notifier)
        .setBackupPin(_pinCtrl.text.trim());
    if (!mounted) return;
    setState(() {
      _inlineFeedback = res.message;
      if (res.ok) _pinCtrl.clear();
    });
    if (res.ok) {
      widget.onNotify(res.message);
    }
  }

  Future<void> _bindWebPasskey() async {
    if (_busyPasskey) return;
    final username = ref.read(vaultSyncStateProvider).config.username;
    setState(() {
      _busyPasskey = true;
      _inlineFeedback = 'Ожидание подтверждения Face ID / Passkey...';
    });
    final res = await ref.read(securityLockProvider.notifier).setupWebPasskey(
          userLabel: username.isNotEmpty ? username : 'CHAMP Finance',
          enableLockOnSuccess: true,
        );
    if (!mounted) return;
    setState(() {
      _busyPasskey = false;
      _inlineFeedback = res.message;
    });
    widget.onNotify(res.message);
  }

  @override
  Widget build(BuildContext context) {
    final c = context.champColors;
    final syncState = ref.watch(vaultSyncStateProvider);
    final lockState = ref.watch(securityLockProvider);

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: <Widget>[
        // Шапка окна
        Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: <Widget>[
            Expanded(
              child: Text(
                'СИНХРОНИЗАЦИЯ И БЕЗОПАСНОСТЬ',
                style: ChampTypography.mono(
                  fontSize: 12.5,
                  fontWeight: FontWeight.w700,
                  color: c.textPrimary,
                ),
              ),
            ),
            IconButton(
              onPressed: () => Navigator.of(context).pop(),
              icon: Icon(Icons.close_rounded, size: 18, color: c.textSecondary),
              padding: EdgeInsets.zero,
              constraints: const BoxConstraints(minWidth: 32, minHeight: 32),
            ),
          ],
        ),
        const SizedBox(height: 12),

        // Переключатель вкладок DigitalOcean / Face ID
        ChampSegmentedControl<_SyncModalTab>(
          items: _SyncModalTab.values,
          selected: _activeTab,
          labelBuilder: (tab) => tab.label,
          onSelected: (tab) {
            setState(() {
              _activeTab = tab;
              _inlineFeedback = null;
            });
          },
        ),
        const SizedBox(height: 16),

        if (_activeTab == _SyncModalTab.server)
          _buildServerTab(c, syncState)
        else
          _buildSecurityTab(c, lockState),

        if (_inlineFeedback != null && _inlineFeedback!.isNotEmpty) ...[
          const SizedBox(height: 12),
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 9),
            decoration: BoxDecoration(
              color: c.bgSecondary,
              borderRadius: BorderRadius.circular(7),
              border: Border.all(color: c.border),
            ),
            child: Text(
              _inlineFeedback!,
              style: ChampTypography.mono(fontSize: 11, color: c.textPrimary),
            ),
          ),
        ],
      ],
    );
  }

  Widget _buildServerTab(ChampColors c, VaultSyncState syncState) {
    if (syncState.isConnected) {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: <Widget>[
          // Статус подключения к DigitalOcean
          Container(
            padding: const EdgeInsets.all(14),
            decoration: BoxDecoration(
              color: c.bgSecondary,
              borderRadius: BorderRadius.circular(8),
              border: Border.all(color: c.borderStrong.withOpacity(0.4)),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                Row(
                  children: <Widget>[
                    Container(
                      width: 8,
                      height: 8,
                      decoration: BoxDecoration(
                        color: c.textPrimary,
                        shape: BoxShape.circle,
                      ),
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        'Подключено к серверу',
                        style: ChampTypography.mono(
                          fontSize: 12,
                          fontWeight: FontWeight.w700,
                          color: c.textPrimary,
                        ),
                      ),
                    ),
                    const ChampBadge(label: 'JWT', inverted: true),
                  ],
                ),
                const SizedBox(height: 10),
                Text(
                  'Сервер: ${syncState.config.serverUrl}',
                  style: ChampTypography.mono(
                    fontSize: 11,
                    color: c.textSecondary,
                  ),
                ),
                const SizedBox(height: 4),
                Text(
                  'Аккаунт: ${syncState.config.username}',
                  style: ChampTypography.mono(
                    fontSize: 11,
                    color: c.textSecondary,
                  ),
                ),
                const SizedBox(height: 4),
                Text(
                  'Синхронизация: ${_formatSyncTime(syncState.config.lastSyncedAt)}',
                  style: ChampTypography.mono(
                    fontSize: 11,
                    color: c.textSecondary,
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: 12),
          Text(
            'Локальный оффлайн-кэш активен: изменения мгновенно сохраняются на устройстве и отправляются в ваш изолированный файл на DigitalOcean.',
            style: TextStyle(fontSize: 11.5, height: 1.4, color: c.textSecondary),
          ),
          const SizedBox(height: 16),
          ChampPrimaryButton(
            onPressed: syncState.isSyncing ? null : _forceSync,
            minHeight: 44,
            child: syncState.isSyncing
                ? SizedBox(
                    width: 16,
                    height: 16,
                    child: CircularProgressIndicator(
                      strokeWidth: 2,
                      color: c.accentText,
                    ),
                  )
                : Row(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: <Widget>[
                      Icon(Icons.sync_rounded, size: 16, color: c.accentText),
                      const SizedBox(width: 8),
                      Text(
                        'Синхронизировать сейчас',
                        style: ChampTypography.mono(
                          fontSize: 12,
                          fontWeight: FontWeight.w700,
                          color: c.accentText,
                        ),
                      ),
                    ],
                  ),
          ),
          const SizedBox(height: 8),
          ChampOutlineButton(
            onPressed: syncState.isSyncing ? null : _logout,
            minHeight: 40,
            child: Text(
              'Выйти',
              style: ChampTypography.mono(fontSize: 12, color: c.textPrimary),
            ),
          ),
        ],
      );
    }

    // Форма подключения (Вход / Регистрация на DigitalOcean)
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: <Widget>[
        Text(
          'Подключите свой сервер DigitalOcean (`server/`) для изолированной синхронизации счетов, транзакций, подразделов и целей между iPhone, macOS и Android.',
          style: TextStyle(fontSize: 12, height: 1.4, color: c.textSecondary),
        ),
        const SizedBox(height: 14),
        Text(
          'URL СЕРВЕРА DIGITALOCEAN',
          style: ChampTypography.mono(fontSize: 10.5, color: c.textSecondary),
        ),
        const SizedBox(height: 6),
        Row(
          children: <Widget>[
            Expanded(
              child: TextField(
                controller: _urlCtrl,
                keyboardType: TextInputType.url,
                style: ChampTypography.mono(fontSize: 12.5, color: c.textPrimary),
                decoration: const InputDecoration(
                  hintText: 'https://api.yourdomain.com',
                  isDense: true,
                ),
              ),
            ),
            const SizedBox(width: 8),
            ChampOutlineButton(
              onPressed: _busyHealth ? null : _checkServerHealth,
              minHeight: 40,
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
              child: Text(
                _busyHealth ? '...' : 'Пинг',
                style: ChampTypography.mono(
                  fontSize: 11,
                  color: c.textPrimary,
                ),
              ),
            ),
          ],
        ),
        const SizedBox(height: 14),

        // Режим: Вход / Регистрация
        Row(
          children: <Widget>[
            Expanded(
              child: ChampOutlineButton(
                onPressed: () => setState(() => _isRegisterMode = false),
                minHeight: 34,
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
                child: Text(
                  _isRegisterMode ? 'Вход' : '● Вход',
                  style: ChampTypography.mono(
                    fontSize: 11,
                    fontWeight:
                        !_isRegisterMode ? FontWeight.w700 : FontWeight.w500,
                    color: !_isRegisterMode ? c.textPrimary : c.textSecondary,
                  ),
                ),
              ),
            ),
            const SizedBox(width: 8),
            Expanded(
              child: ChampOutlineButton(
                onPressed: () => setState(() => _isRegisterMode = true),
                minHeight: 34,
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
                child: Text(
                  _isRegisterMode ? '● Регистрация' : 'Регистрация',
                  style: ChampTypography.mono(
                    fontSize: 11,
                    fontWeight:
                        _isRegisterMode ? FontWeight.w700 : FontWeight.w500,
                    color: _isRegisterMode ? c.textPrimary : c.textSecondary,
                  ),
                ),
              ),
            ),
          ],
        ),
        const SizedBox(height: 12),

        Text(
          'ЛОГИН',
          style: ChampTypography.mono(fontSize: 10.5, color: c.textSecondary),
        ),
        const SizedBox(height: 6),
        TextField(
          controller: _userCtrl,
          style: ChampTypography.mono(fontSize: 13, color: c.textPrimary),
          decoration: const InputDecoration(
            hintText: 'Например: aleks',
            isDense: true,
          ),
        ),
        const SizedBox(height: 12),

        Text(
          'ПАРОЛЬ',
          style: ChampTypography.mono(fontSize: 10.5, color: c.textSecondary),
        ),
        const SizedBox(height: 6),
        TextField(
          controller: _passCtrl,
          obscureText: true,
          onSubmitted: (_) => _submitAuth(),
          style: ChampTypography.mono(fontSize: 13, color: c.textPrimary),
          decoration: const InputDecoration(
            hintText: 'Минимум 6 символов',
            isDense: true,
          ),
        ),
        if (_isRegisterMode) ...[
          const SizedBox(height: 12),
          Text(
            'ИНВАЙТ-КОД (ОПЦИОНАЛЬНО)',
            style: ChampTypography.mono(fontSize: 10.5, color: c.textSecondary),
          ),
          const SizedBox(height: 6),
          TextField(
            key: const ValueKey<String>('register_invite_code_field'),
            controller: _inviteCtrl,
            autocorrect: false,
            enableSuggestions: false,
            onSubmitted: (_) => _submitAuth(),
            style: ChampTypography.mono(fontSize: 13, color: c.textPrimary),
            decoration: const InputDecoration(
              hintText: 'Заполните, если на сервере задан INVITE_CODE',
              isDense: true,
            ),
          ),
        ],
        const SizedBox(height: 16),

        ChampPrimaryButton(
          onPressed: _busyAuth ? null : _submitAuth,
          minHeight: 44,
          child: _busyAuth
              ? SizedBox(
                  width: 16,
                  height: 16,
                  child: CircularProgressIndicator(
                    strokeWidth: 2,
                    color: c.accentText,
                  ),
                )
              : Text(
                  _isRegisterMode
                      ? 'Зарегистрироваться и синхронизировать'
                      : 'Войти и синхронизировать',
                  style: ChampTypography.mono(
                    fontSize: 11.5,
                    fontWeight: FontWeight.w700,
                    color: c.accentText,
                  ),
                ),
        ),
      ],
    );
  }

  Widget _buildSecurityTab(ChampColors c, SecurityLockState lockState) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: <Widget>[
        // Переключатель защиты Face ID / Touch ID / PIN
        Container(
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
          decoration: BoxDecoration(
            color: c.bgSecondary,
            borderRadius: BorderRadius.circular(8),
            border: Border.all(color: c.border),
          ),
          child: Row(
            children: <Widget>[
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: <Widget>[
                    Text(
                      'Блокировка Face ID / Touch ID',
                      style: ChampTypography.mono(
                        fontSize: 12,
                        fontWeight: FontWeight.w700,
                        color: c.textPrimary,
                      ),
                    ),
                    const SizedBox(height: 3),
                    Text(
                      kIsWeb
                          ? (lockState.hasPasskey
                              ? 'WebAuthn Passkey привязан • запрос при входе'
                              : 'При включении запустит привязку Face ID (Passkey)')
                          : 'Запрашивать при запуске и возврате из фона',
                      style: TextStyle(fontSize: 11.5, color: c.textSecondary),
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 8),
              Switch(
                value: lockState.isEnabled,
                onChanged: _busyPasskey ? null : _toggleLock,
              ),
            ],
          ),
        ),
        const SizedBox(height: 14),

        // Резервный 4-значный PIN-код (работает везде, включая Safari PWA на iPhone)
        Text(
          lockState.hasPin
              ? 'РЕЗЕРВНЫЙ 4-ЗНАЧНЫЙ PIN-КОД (УСТАНОВЛЕН)'
              : 'РЕЗЕРВНЫЙ 4-ЗНАЧНЫЙ PIN-КОД',
          style: ChampTypography.mono(fontSize: 10.5, color: c.textSecondary),
        ),
        const SizedBox(height: 6),
        Row(
          children: <Widget>[
            Expanded(
              child: TextField(
                controller: _pinCtrl,
                obscureText: true,
                maxLength: 4,
                keyboardType: TextInputType.number,
                style: ChampTypography.mono(fontSize: 14, color: c.textPrimary),
                decoration: const InputDecoration(
                  hintText: '4 цифры (напр. 2580)',
                  counterText: '',
                  isDense: true,
                ),
              ),
            ),
            const SizedBox(width: 8),
            ChampOutlineButton(
              onPressed: _savePin,
              minHeight: 40,
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
              child: Text(
                'Задать PIN',
                style: ChampTypography.mono(
                  fontSize: 11,
                  fontWeight: FontWeight.w700,
                  color: c.textPrimary,
                ),
              ),
            ),
          ],
        ),

        // WebAuthn / Passkey для Safari PWA на iPhone
        if (kIsWeb) ...[
          const SizedBox(height: 14),
          ChampOutlineButton(
            onPressed: _busyPasskey ? null : _bindWebPasskey,
            minHeight: 42,
            child: Row(
              mainAxisAlignment: MainAxisAlignment.center,
              children: <Widget>[
                if (_busyPasskey)
                  SizedBox(
                    width: 14,
                    height: 14,
                    child: CircularProgressIndicator(
                      strokeWidth: 1.8,
                      color: c.textPrimary,
                    ),
                  )
                else
                  Icon(Icons.fingerprint_rounded, size: 16, color: c.textPrimary),
                const SizedBox(width: 8),
                Flexible(
                  child: Text(
                    _busyPasskey
                        ? 'Подтвердите Face ID...'
                        : (lockState.hasPasskey
                            ? 'Перепривязать Face ID / Passkey (PWA)'
                            : 'Привязать Face ID / Passkey (Safari PWA)'),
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
        ],

        if (lockState.isEnabled) ...[
          const SizedBox(height: 14),
          ChampPrimaryButton(
            onPressed: () {
              Navigator.of(context).pop();
              ref.read(securityLockProvider.notifier).lockNow();
            },
            minHeight: 42,
            child: Row(
              mainAxisAlignment: MainAxisAlignment.center,
              children: <Widget>[
                Icon(Icons.lock_outline_rounded, size: 15, color: c.accentText),
                const SizedBox(width: 8),
                Text(
                  'Заблокировать экран сейчас',
                  style: ChampTypography.mono(
                    fontSize: 11.5,
                    fontWeight: FontWeight.w700,
                    color: c.accentText,
                  ),
                ),
              ],
            ),
          ),
        ],
      ],
    );
  }
}
