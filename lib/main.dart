import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'app.dart';
import 'services/champ_state_provider.dart';
import 'services/storage_service.dart';
import 'services/web_theme_bridge.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  final prefs = await SharedPreferences.getInstance();
  final storageService = StorageService(prefs);

  // Плавно убираем мгновенный HTML-сплеш `#champ-boot-splash` сразу после отрисовки
  // первого кадра Flutter, чтобы переход в анимацию `C -> CHAMP FINANCE` был бесшовным.
  WidgetsBinding.instance.addPostFrameCallback((_) {
    removeWebBootSplash();
  });

  runApp(
    ProviderScope(
      overrides: [
        storageServiceProvider.overrideWithValue(storageService),
      ],
      child: const ChampFinanceApp(),
    ),
  );
}
