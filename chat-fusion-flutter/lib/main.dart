import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import 'engine/engine.dart';
import 'ui/home.dart';

final engine = Engine();

/// The phone's wallpaper accent (Android 12+ Material You), read by MainActivity.
const _system = MethodChannel('chatfusion/system');

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  int? wallpaper;
  try {
    wallpaper = await _system.invokeMethod<int>('accent');
  } catch (_) {}
  await engine.init();
  runApp(ChatFusionApp(wallpaper: wallpaper));
}

class ChatFusionApp extends StatelessWidget {
  const ChatFusionApp({super.key, this.wallpaper});
  final int? wallpaper;

  ThemeData _theme(Brightness b) {
    final s = engine.settings;
    final seed = Color(s.dynamicColor && wallpaper != null ? wallpaper! : s.seed);
    final scheme = ColorScheme.fromSeed(seedColor: seed, brightness: b, dynamicSchemeVariant: DynamicSchemeVariant.expressive);
    final base = ThemeData(colorScheme: scheme, useMaterial3: true);
    // M3 Expressive type: emphasized headline weights, a little tighter display tracking.
    final text = base.textTheme.copyWith(
      displaySmall: base.textTheme.displaySmall?.copyWith(fontWeight: FontWeight.w500, letterSpacing: -0.5),
      headlineMedium: base.textTheme.headlineMedium?.copyWith(fontWeight: FontWeight.w500),
      headlineSmall: base.textTheme.headlineSmall?.copyWith(fontWeight: FontWeight.w500),
      titleLarge: base.textTheme.titleLarge?.copyWith(fontWeight: FontWeight.w500),
    );
    return base.copyWith(
      textTheme: text,
      // Material 3 Expressive variants from the official Material library.
      iconButtonTheme: const IconButtonThemeData(variant: StyleVariant.material3Expressive),
      textButtonTheme: const TextButtonThemeData(variant: StyleVariant.material3Expressive),
      outlinedButtonTheme: const OutlinedButtonThemeData(variant: StyleVariant.material3Expressive),
      elevatedButtonTheme: const ElevatedButtonThemeData(variant: StyleVariant.material3Expressive),
      floatingActionButtonTheme: const FloatingActionButtonThemeData(variant: StyleVariant.material3Expressive),
      pageTransitionsTheme: const PageTransitionsTheme(builders: {
        TargetPlatform.android: PredictiveBackPageTransitionsBuilder(),
      }),
      appBarTheme: AppBarTheme(backgroundColor: scheme.surface, scrolledUnderElevation: 0, surfaceTintColor: Colors.transparent),
      navigationDrawerTheme: NavigationDrawerThemeData(backgroundColor: scheme.surfaceContainerLow, indicatorColor: scheme.secondaryContainer),
      bottomSheetTheme: BottomSheetThemeData(backgroundColor: scheme.surfaceContainerLow, showDragHandle: true,
          shape: const RoundedRectangleBorder(borderRadius: BorderRadius.vertical(top: Radius.circular(28)))),
      snackBarTheme: SnackBarThemeData(behavior: SnackBarBehavior.floating, shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12))),
      cardTheme: CardThemeData(elevation: 0, color: scheme.surfaceContainerLow, shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)), margin: EdgeInsets.zero),
      filledButtonTheme: const FilledButtonThemeData(variant: StyleVariant.material3Expressive),
      switchTheme: const SwitchThemeData(),
    );
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: engine,
      builder: (context, _) => MaterialApp(
        title: 'Chat Fusion',
        debugShowCheckedModeBanner: false,
        theme: _theme(Brightness.light),
        darkTheme: _theme(Brightness.dark),
        themeMode: engine.settings.dark ? ThemeMode.dark : ThemeMode.light,
        themeAnimationDuration: const Duration(milliseconds: 450),
        themeAnimationCurve: Curves.easeOutCubic,
        home: const HomeScreen(),
      ),
    );
  }
}
