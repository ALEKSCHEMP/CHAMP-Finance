import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'core/theme/champ_theme.dart';
import 'features/dashboard/dashboard_screen.dart';
import 'services/champ_state_provider.dart';

/// Root CHAMP Finance application widget supporting live OLED Dark / Crisp Light theme switching.
class ChampFinanceApp extends ConsumerWidget {
  const ChampFinanceApp({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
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
