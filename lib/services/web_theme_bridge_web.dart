import 'dart:js_interop';

@JS('champSyncThemeColor')
external JSFunction? get _champSyncThemeColor;

/// Синхронно обновляет фон `html`, `body` и мета-тег `meta[name="theme-color"]`
/// в iOS Safari PWA (`#000000` для тёмной темы и `#FFFFFF` для светлой),
/// полностью устраняя чёрную полосу в зоне Home Indicator и статус-бара.
void syncWebThemeColor({required bool isDark}) {
  final fn = _champSyncThemeColor;
  if (fn == null) return;
  try {
    fn.callAsFunction(null, isDark.toJS);
  } catch (_) {
    // Безопасный fallback, если DOM ещё не инициализирован
  }
}
