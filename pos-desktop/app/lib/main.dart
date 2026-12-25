import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'core/session.dart';
import 'screens/connect_screen.dart';
import 'screens/login_screen.dart';
import 'screens/shell.dart';
import 'widgets/common.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  final session = Session(await SharedPreferences.getInstance());
  runApp(SessionScope(session: session, child: const TextilePosApp()));
}

class TextilePosApp extends StatelessWidget {
  const TextilePosApp({super.key});

  @override
  Widget build(BuildContext context) {
    final session = SessionScope.of(context);
    return MaterialApp(
      title: session.companyName,
      debugShowCheckedModeBanner: false,
      locale: const Locale('en', 'IN'),
      supportedLocales: const [Locale('en', 'IN'), Locale('en', 'US')],
      localizationsDelegates: const [GlobalMaterialLocalizations.delegate, GlobalWidgetsLocalizations.delegate, GlobalCupertinoLocalizations.delegate],
      theme: ThemeData(
        colorScheme: ColorScheme.fromSeed(seedColor: brand, primary: brand),
        scaffoldBackgroundColor: const Color(0xFFF1F5F9),
        visualDensity: VisualDensity.compact,
        inputDecorationTheme: const InputDecorationTheme(border: OutlineInputBorder(), filled: true, fillColor: Colors.white),
        dataTableTheme: const DataTableThemeData(dividerThickness: 0.6),
      ),
      home: !session.hasServer
          ? const ConnectScreen()
          : session.loggedIn
              ? const Shell()
              : const LoginScreen(),
    );
  }
}
