import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import 'core/theme/champ_theme.dart';
import 'features/dashboard/dashboard_screen.dart';
import 'services/champ_state_provider.dart';

/// Корневой виджет CHAMP Finance с мгновенным переключением тем
/// (OLED Dark / Crisp Light) и фоновой синхронизацией курсов валют при старте.
class ChampFinanceApp extends ConsumerStatefulWidget {
  const ChampFinanceApp({
    super.key,
    this.autoSyncRatesOnStart = true,
  });

  /// Автоматически запрашивать живые курсы НБУ/Monobank после первого кадра.
  final bool autoSyncRatesOnStart;

  @override
  ConsumerState<ChampFinanceApp> createState() => _ChampFinanceAppState();
}

class _ChampFinanceAppState extends ConsumerState<ChampFinanceApp> {
  @override
  void initState() {
    super.initState();
    if (widget.autoSyncRatesOnStart) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted) return;
        ref.read(champStateProvider.notifier).refreshLiveRates(manual: false);
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final isDark = ref.watch(champStateProvider.select((s) => s.isDark));

    return MaterialApp(
      title: 'CHAMP Finance',
      debugShowCheckedModeBanner: false,
      theme: ChampTheme.crispLight,
      darkTheme: ChampTheme.oledDark,
      themeMode: isDark ? ThemeMode.dark : ThemeMode.light,
      themeAnimationDuration: const Duration(milliseconds: 200),
      themeAnimationCurve: Curves.easeOutCubic,
      home: const DashboardScreen(),
    );
  }
}
