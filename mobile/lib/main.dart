import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'app/router.dart';
import 'app/theme.dart';
import 'core/config/app_config.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  final savedBaseUrl = await AppConfig.loadApiBaseUrl();
  runApp(
    ProviderScope(
      overrides: [
        initialApiBaseUrlProvider.overrideWithValue(savedBaseUrl),
      ],
      child: const PhysioTwinApp(),
    ),
  );
}

class PhysioTwinApp extends ConsumerWidget {
  const PhysioTwinApp({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final router = ref.watch(routerProvider);

    return MaterialApp.router(
      title: 'PhysioTwin',
      debugShowCheckedModeBanner: false,
      theme: AppTheme.darkTheme,
      routerConfig: router,
    );
  }
}
