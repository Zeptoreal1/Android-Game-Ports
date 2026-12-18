import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import 'engine/engine.dart';
import 'ui/shell.dart';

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

/// Rebuilds only when the look changes (dark, wallpaper colours, accent), not on every engine
/// update: rebuilding MaterialApp on each tick made switches and chips stutter.
class ChatFusionApp extends StatefulWidget {
  const ChatFusionApp({super.key, this.wallpaper});
  final int? wallpaper;
  @override
  State<ChatFusionApp> createState() => _ChatFusionAppState();
}

class _ChatFusionAppState extends State<ChatFusionApp> {
  String _key = '';
  ThemeData? _light, _dark;
  int? get wallpaper => widget.wallpaper;

  String get _lookKey => '${engine.settings.dark}/${engine.settings.dynamicColor}/${engine.settings.seed}';

  late final AppLifecycleListener _life;

  @override
  void initState() {
    super.initState();
    engine.addListener(_onEngine);
    _life = AppLifecycleListener(onStateChange: (st) => engine.foreground = st == AppLifecycleState.resumed);
  }

  @override
  void dispose() {
    engine.removeListener(_onEngine);
    _life.dispose();
    super.dispose();
  }

  void _onEngine() {
    if (_lookKey != _key) setState(() {});
  }

  ThemeData _theme(Brightness b) {
    final s = engine.settings;
    final seed = Color(s.dynamicColor && wallpaper != null ? wallpaper! : s.seed);
    final scheme = ColorScheme.fromSeed(seedColor: seed, brightness: b, dynamicSchemeVariant: DynamicSchemeVariant.tonalSpot);
    final base = ThemeData(colorScheme: scheme, useMaterial3: true, fontFamily: 'Inter');
    // Inter, tuned for reading on a phone: semibold, slightly tighter headings; calm body text
    // with a little more line height.
    final b0 = base.textTheme;
    final text = b0.copyWith(
      displaySmall: b0.displaySmall?.copyWith(fontWeight: FontWeight.w600, letterSpacing: -1.0),
      headlineMedium: b0.headlineMedium?.copyWith(fontWeight: FontWeight.w600, letterSpacing: -0.6),
      headlineSmall: b0.headlineSmall?.copyWith(fontWeight: FontWeight.w600, letterSpacing: -0.4),
      titleLarge: b0.titleLarge?.copyWith(fontWeight: FontWeight.w600, letterSpacing: -0.3),
      titleMedium: b0.titleMedium?.copyWith(fontWeight: FontWeight.w600, letterSpacing: -0.1),
      titleSmall: b0.titleSmall?.copyWith(fontWeight: FontWeight.w600, letterSpacing: 0),
      bodyLarge: b0.bodyLarge?.copyWith(fontSize: 16, height: 1.5, letterSpacing: -0.1),
      bodyMedium: b0.bodyMedium?.copyWith(height: 1.45, letterSpacing: -0.05),
      bodySmall: b0.bodySmall?.copyWith(height: 1.4, letterSpacing: 0),
      labelLarge: b0.labelLarge?.copyWith(fontWeight: FontWeight.w600, letterSpacing: 0),
      labelMedium: b0.labelMedium?.copyWith(fontWeight: FontWeight.w500, letterSpacing: 0.1),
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
    if (_lookKey != _key || _light == null) {
      _key = _lookKey;
      _light = _theme(Brightness.light);
      _dark = _theme(Brightness.dark);
    }
    return MaterialApp(
      title: 'Chat Fusion',
      debugShowCheckedModeBanner: false,
      theme: _light,
      darkTheme: _dark,
      themeMode: engine.settings.dark ? ThemeMode.dark : ThemeMode.light,
      themeAnimationDuration: const Duration(milliseconds: 350),
      themeAnimationCurve: Curves.easeOutCubic,
      home: const AppShell(),
    );
  }
}
