import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../features/library/presentation/book_import_host.dart';
import 'app_router.dart';
import 'theme.dart';

class MoyeApp extends ConsumerWidget {
  const MoyeApp({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final router = ref.watch(appRouterProvider);
    return MaterialApp.router(
      title: '墨页',
      debugShowCheckedModeBanner: false,
      routerConfig: router,
      builder: (context, child) => BookImportHost(child: child!),
      theme: moyeTheme(Brightness.light),
      darkTheme: moyeTheme(Brightness.dark),
      themeMode: ThemeMode.system,
      locale: const Locale('zh', 'CN'),
      supportedLocales: const [Locale('zh', 'CN'), Locale('en')],
      localizationsDelegates: const [
        GlobalMaterialLocalizations.delegate,
        GlobalWidgetsLocalizations.delegate,
        GlobalCupertinoLocalizations.delegate,
      ],
    );
  }
}
