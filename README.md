# CHAMP Finance

Минималистичное кроссплатформенное Flutter-приложение (iOS, Android, macOS, Web) для контроля персональных финансов в монохромной эстетике **B&W** (OLED Dark / Crisp Light).

## Архитектура (`lib/`)
- `core/theme/` — строго монохромные темы `OLED Dark` (`#000000`) и `Crisp Light` (`#FFFFFF`), типографика с tabular figures и базовые UI-примитивы.
- `core/utils/` — форматирование сумм (`UAH`, `USD`, `EUR`, `USDT`) и дат.
- `models/` — неизменяемые модели `Account`, `Transaction`, `CurrencyRate`, `SavingsRule`, `ChampAppState`.
- `services/` — `RatesService` (дефолтные курсы + адаптеры НБУ и Monobank API), `StorageService` (SharedPreferences + JSON Export/Import + 7 предзаполненных UA-счетов), `ChampStateNotifier` (Riverpod).
- `features/dashboard/` — адаптивный дашборд (Net Worth, переключение валют и тем без перезапуска, сетка/лента 7 счетов, журнал транзакций с фильтрами и откатом баланса).
- `features/smart_input/` — CHAMP AI Smart Input (парсер естественного языка + анимированный макет OCR-сканера чеков).
- `features/savings_analytics/` — автонакопления (округление карточных трат и % от доходов в «ПриватБанк Конверт») и монохромная аналитика (категории, cashflow, donut-диаграмма активов).

## Команда и регламент
См. [`AGENTS.md`](AGENTS.md).

## Быстрый старт
```bash
flutter pub get
flutter analyze
flutter test
flutter run
```