import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';

import 'screens.dart';
import 'state.dart';

void main() {
  WidgetsFlutterBinding.ensureInitialized();
  final state = AppState()..load();
  runApp(RatsApp(state: state));
}

class AppScope extends InheritedNotifier<AppState> {
  const AppScope({super.key, required AppState state, required super.child})
      : super(notifier: state);

  static AppState of(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<AppScope>()!.notifier!;
}

class Palette {
  static const bg = Color(0xFF0C1310);
  static const card = Color(0xFF16201B);
  static const line = Color(0x1FFFFFFF);
  static const lime = Color(0xFFC8F25C);
  static const ember = Color(0xFFFF6B3D);
  static const cyan = Color(0xFF4CC9F0);
  static const amber = Color(0xFFFFBE55);
  static const muted = Color(0xFF9DB0A3);
}

class RatsApp extends StatelessWidget {
  const RatsApp({super.key, required this.state});
  final AppState state;

  @override
  Widget build(BuildContext context) {
    final scheme = ColorScheme.fromSeed(
      seedColor: Palette.lime,
      brightness: Brightness.dark,
      surface: Palette.bg,
      primary: Palette.lime,
      onPrimary: const Color(0xFF142008),
      error: Palette.ember,
    );
    return AppScope(
      state: state,
      child: MaterialApp(
        title: 'كاشف الجرذان',
        debugShowCheckedModeBanner: false,
        locale: const Locale('ar'),
        supportedLocales: const [Locale('ar')],
        localizationsDelegates: GlobalMaterialLocalizations.delegates,
        theme: ThemeData(
          colorScheme: scheme,
          scaffoldBackgroundColor: Palette.bg,
          cardTheme: const CardThemeData(
            color: Palette.card,
            elevation: 0,
            margin: EdgeInsets.zero,
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.all(Radius.circular(20)),
              side: BorderSide(color: Palette.line),
            ),
          ),
          appBarTheme: const AppBarTheme(backgroundColor: Palette.bg, centerTitle: false),
          inputDecorationTheme: const InputDecorationTheme(
            border: OutlineInputBorder(borderRadius: BorderRadius.all(Radius.circular(14))),
          ),
        ),
        home: const Root(),
      ),
    );
  }
}

class Root extends StatelessWidget {
  const Root({super.key});

  @override
  Widget build(BuildContext context) {
    final state = AppScope.of(context);
    if (!state.loaded) {
      return const Scaffold(body: Center(child: CircularProgressIndicator()));
    }
    return state.api == null ? const ConnectScreen() : const HomeScreen();
  }
}
