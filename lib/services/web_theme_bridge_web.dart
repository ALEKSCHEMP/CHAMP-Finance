import 'dart:js_interop';

@JS('champSyncThemeColor')
external JSFunction? get _champSyncThemeColor;

@JS('champRemoveBootSplash')
external JSFunction? get _champRemoveBootSplash;

/// Синхронно обновляет фон `html`, `body` и мета-тег `meta[name="theme-color"]`
/// в iOS Safari PWA (`#000000` для тёмной темы / заставки и `#FFFFFF` для светлой).
void syncWebThemeColor({required bool isDark}) {
  final fn = _champSyncThemeColor;
  if (fn == null) return;
  try {
    fn.callAsFunction(null, isDark.toJS);
  } catch (_) {
    // Безопасный fallback, если DOM ещё не инициализирован
  }
}

/// Плавно удаляет мгновенный HTML-сплеш `#champ-boot-splash` после первого кадра Flutter,
/// обеспечивая бесшовный переход в анимацию `C -> CHAMP FINANCE`.
void removeWebBootSplash() {
  final fn = _champRemoveBootSplash;
  if (fn == null) return;
  try {
    fn.callAsFunction(null);
  } catch (_) {
    // Безопасный fallback
  }
}
