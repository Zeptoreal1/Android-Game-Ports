import 'ui/learn.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import 'engine/engine.dart';
import 'engine/native.dart';
import 'ui/shell.dart';
import 'ui/look.dart';

final engine = Engine();

/// The phone's wallpaper accent (Android 12+ Material You), read by MainActivity.
const _system = MethodChannel('chatfusion/system');

Future<int?> _accent() async {
  try {
    return await _system.invokeMethod<int>('accent');
  } catch (_) {
    return null;
  }
}

/// The interface starts at once; saved state loads behind a boot screen that shows a failure
/// with Retry instead of a blank app (nothing is written until loading succeeded).
Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  Engine.learnTool = Learn.tool;
  runApp(ChatFusionApp(wallpaper: await _accent()));
}

/// Loading state of [Engine.init]: null while loading, then ok or the error.
final boot = ValueNotifier<(bool, Object?)?>(null);

Future<void> startEngine() async {
  boot.value = null;
  try {
    await engine.init();
    boot.value = (true, null);
  } catch (e) {
    boot.value = (false, e);
  }
}

/// Rebuilds only when the look changes (dark, wallpaper colours, accent), not on every engine
/// update: rebuilding MaterialApp on each tick made switches and chips stutter.
class ChatFusionApp extends StatefulWidget {
  const ChatFusionApp({super.key, this.wallpaper, this.start = true});
  final int? wallpaper;
  /// False in tests, which set the engine up themselves.
  final bool start;
  @override
  State<ChatFusionApp> createState() => _ChatFusionAppState();
}

class _ChatFusionAppState extends State<ChatFusionApp> {
  String _key = '';
  ThemeData? _light, _dark;
  late int? wallpaper = widget.wallpaper;

  String get _lookKey => '${engine.settings.dark}/${engine.settings.dynamicColor}/${engine.settings.steroids}/${engine.settings.seed}/$wallpaper/${Look.current.key}/${engine.settings.mods.length}';

  late final AppLifecycleListener _life;

  @override
  void initState() {
    super.initState();
    engine.addListener(_onEngine);
    if (widget.start) {
      startEngine();
    } else {
      boot.value = (true, null);
    }
    _life = AppLifecycleListener(
      onStateChange: (st) => engine.foreground = st == AppLifecycleState.resumed,
      // Leaving the app writes pending changes now instead of within 1.5 s.
      onHide: () => engine.flushNow(),
      onPause: () => engine.flushNow(),
      onDetach: () {
        engine.flushNow();
        Native.cancelAll();
      },
      // The wallpaper (and so the system accent) may have changed while away.
      onResume: () async {
        final a = await _accent();
        if (a != wallpaper && mounted) setState(() => wallpaper = a);
      },
    );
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
    final look = Look.current;
    final scheme = applyLookColors(s.steroids
        ? steroidsScheme(b)
        : ColorScheme.fromSeed(seedColor: seed, brightness: b, dynamicSchemeVariant: DynamicSchemeVariant.tonalSpot), look.colors);
    final base = ThemeData(colorScheme: scheme, useMaterial3: true, fontFamily: look.fontFamily ?? 'Inter');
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
      appBarTheme: AppBarTheme(backgroundColor: look.hasBackground ? scheme.surface.withValues(alpha: .55) : scheme.surface, scrolledUnderElevation: 0, surfaceTintColor: Colors.transparent),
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
      // The custom text size multiplies the phone's own setting.
      builder: (context, child) {
        final scale = Look.current.fontScale;
        if (scale == 1.0 || child == null) return child ?? const SizedBox.shrink();
        final mq = MediaQuery.of(context);
        return MediaQuery(data: mq.copyWith(textScaler: _Scaled(mq.textScaler, scale)), child: child);
      },
      home: const _Boot(),
    );
  }
}

class _Scaled extends TextScaler {
  const _Scaled(this.base, this.k);
  final TextScaler base;
  final double k;
  @override
  double scale(double fontSize) => base.scale(fontSize) * k;
  @override
  double get textScaleFactor => base.scale(14) / 14 * k;
  @override
  bool operator ==(Object other) => other is _Scaled && other.base == base && other.k == k;
  @override
  int get hashCode => Object.hash(base, k);
}

class _Boot extends StatelessWidget {
  const _Boot();
  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final t = Theme.of(context).textTheme;
    return ValueListenableBuilder(
      valueListenable: boot,
      builder: (context, st, _) {
        if (st != null && st.$1) return const AppShell();
        return Scaffold(
          backgroundColor: cs.surface,
          body: Center(
            child: Padding(
              padding: const EdgeInsets.all(32),
              child: st == null
                  ? SizedBox(width: 48, height: 48, child: LoadingIndicator(color: cs.primary))
                  : Column(mainAxisSize: MainAxisSize.min, children: [
                      Icon(Icons.error_outline_rounded, size: 48, color: cs.error),
                      const SizedBox(height: 16),
                      Text('Chat Fusion could not start', style: t.titleLarge, textAlign: TextAlign.center),
                      const SizedBox(height: 8),
                      Text('${st.$2}'.replaceFirst('Exception: ', ''), style: t.bodyMedium?.copyWith(color: cs.onSurfaceVariant), textAlign: TextAlign.center),
                      const SizedBox(height: 8),
                      Text('Your saved chats were not changed.', style: t.bodySmall?.copyWith(color: cs.onSurfaceVariant)),
                      const SizedBox(height: 24),
                      FilledButton.icon(onPressed: startEngine, icon: const Icon(Icons.refresh_rounded), label: const Text('Try again')),
                    ]),
            ),
          ),
        );
      },
    );
  }
}
