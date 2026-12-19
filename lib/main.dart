import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:intl/date_symbol_data_local.dart';
import 'package:intl/intl.dart';
import 'package:provider/provider.dart';

import 'app_state.dart';
import 'config.dart';
import 'db/database.dart';
import 'screens/login_screen.dart';
import 'services/demo.dart';
import 'utils/notify.dart';
import 'widgets/pita_demo.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  await initializeDateFormatting('id_ID');
  Intl.defaultLocale = 'id_ID';
  // VERSI DEMO: tanpa aktivasi, data contoh diisi otomatis saat pertama dibuka
  try {
    await Demo.siapkan();
  } catch (_) {}
  final app = AppState();
  await app.load();
  final hasUser = await Repo.userCount() > 0;
  runApp(
    ChangeNotifierProvider<AppState>.value(
      value: app,
      child: TokoApp(start: hasUser ? const LoginScreen() : const SetupOwnerScreen()),
    ),
  );
}

ThemeData buildTheme(Color seed, Brightness brightness, {Color? accent, String? font}) {
  var cs = ColorScheme.fromSeed(seedColor: seed, brightness: brightness);
  if (accent != null) {
    final ac = ColorScheme.fromSeed(seedColor: accent, brightness: brightness);
    cs = cs.copyWith(
      secondary: ac.primary,
      onSecondary: ac.onPrimary,
      secondaryContainer: ac.primaryContainer,
      onSecondaryContainer: ac.onPrimaryContainer,
      tertiary: ac.primary,
      onTertiary: ac.onPrimary,
      tertiaryContainer: ac.primaryContainer,
      onTertiaryContainer: ac.onPrimaryContainer,
    );
  }
  final light = brightness == Brightness.light;
  return ThemeData(
    useMaterial3: true,
    colorScheme: cs,
    fontFamily: font,
    visualDensity: VisualDensity.compact,
    materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
    listTileTheme: const ListTileThemeData(
      dense: true,
      visualDensity: VisualDensity(horizontal: 0, vertical: -2),
      minVerticalPadding: 4,
      contentPadding: EdgeInsets.symmetric(horizontal: 12),
    ),
    dividerTheme: const DividerThemeData(space: 12),
    brightness: brightness,
    scaffoldBackgroundColor: light ? const Color(0xFFF5F7FB) : cs.surface,
    appBarTheme: AppBarTheme(
      centerTitle: false,
      elevation: 0,
      scrolledUnderElevation: 1,
      toolbarHeight: 52,
      backgroundColor: light ? const Color(0xFFF5F7FB) : cs.surface,
      titleTextStyle: TextStyle(fontSize: 18.5, fontWeight: FontWeight.w800, color: cs.onSurface, fontFamily: font),
    ),
    cardTheme: CardThemeData(
      elevation: 0,
      color: cs.surfaceContainerLow,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(18), side: BorderSide(color: cs.outlineVariant.withOpacity(0.4))),
      margin: EdgeInsets.zero,
    ),
    inputDecorationTheme: InputDecorationTheme(
      filled: true,
      fillColor: light ? Colors.white : cs.surfaceContainerHighest.withOpacity(0.3),
      border: OutlineInputBorder(borderRadius: BorderRadius.circular(12)),
      isDense: true,
      contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 11),
    ),
    filledButtonTheme: FilledButtonThemeData(
      style: FilledButton.styleFrom(shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14))),
    ),
    navigationBarTheme: NavigationBarThemeData(
      height: 62,
      backgroundColor: light ? Colors.white : cs.surfaceContainer,
      indicatorColor: cs.primaryContainer,
      labelTextStyle: WidgetStateProperty.all(TextStyle(fontSize: 11.5, fontWeight: FontWeight.w600, fontFamily: font)),
    ),
  );
}

class TokoApp extends StatelessWidget {
  final Widget start;
  const TokoApp({super.key, required this.start});

  @override
  Widget build(BuildContext context) {
    final app = context.watch<AppState>();
    return MaterialApp(
      title: AppConfig.appName,
      debugShowCheckedModeBanner: false,
      navigatorKey: Notify.navKey,
      theme: buildTheme(app.seedColor, Brightness.light, accent: app.accentColor, font: app.fontFamily),
      darkTheme: buildTheme(app.seedColor, Brightness.dark, accent: app.accentColor, font: app.fontFamily),
      themeMode: app.themeMode,
      locale: const Locale('id', 'ID'),
      supportedLocales: const [Locale('id', 'ID'), Locale('en', 'US')],
      localizationsDelegates: const [
        GlobalMaterialLocalizations.delegate,
        GlobalWidgetsLocalizations.delegate,
        GlobalCupertinoLocalizations.delegate,
      ],
      builder: (context, child) {
        // Pita demo di paling bawah semua halaman
        return PitaDemo(
          child: Builder(
            builder: (c) => MediaQuery(
              data: MediaQuery.of(c).copyWith(textScaler: TextScaler.linear(app.textScale)),
              child: child ?? const SizedBox.shrink(),
            ),
          ),
        );
      },
      home: start,
    );
  }
}
