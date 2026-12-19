import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:video_player/video_player.dart';
import 'package:webview_flutter/webview_flutter.dart';
import 'package:webview_flutter_android/webview_flutter_android.dart';

import '../engine/engine.dart';
import '../main.dart';
import 'expressive.dart';

/// The user's (or the AI's) custom look: background, font, text size, bubble colour and
/// radius. Everything here is stored in Settings.look and reset from Settings → Customise.
class Look {
  const Look(this.m);
  final Map<String, dynamic> m;
  static Look get current => Look(engine.settings.look);

  Map? get background => m['background'] is Map ? m['background'] as Map : null;
  bool get hasBackground => background != null;
  double get fontScale => (m['fontScale'] as num?)?.toDouble() ?? 1.0;
  double? get radius => (m['radius'] as num?)?.toDouble();
  Color? get bubble => m['bubble'] is int ? Color(m['bubble'] as int) : null;
  String? get fontFamily => switch (m['font']) {
        'serif' => 'serif',
        'mono' => 'JetBrainsMono',
        'rounded' => 'sans-serif-medium',
        _ => null,
      };
  Map<String, int> get colors => {
        if (m['colors'] is Map)
          for (final e in (m['colors'] as Map).entries) if (e.value is int) '${e.key}': e.value as int,
      };
  String get key => jsonEncode(m);

  /// Bubble corner radius: rounded, not a pill.
  double get bubbleRadius => radius ?? 22;

  /// The reply bubble: the colour set for replies, else a soft tint of the user's bubble colour
  /// (or the theme's), so a pink look gives pink-tinted replies rather than grey ones.
  Color replyFill(ColorScheme cs) {
    final set = colors['reply'];
    if (set != null) return Color(set);
    final base = Color.lerp(cs.surfaceContainerLow, bubble ?? cs.primaryContainer, .22)!;
    return hasBackground ? base.withValues(alpha: .92) : base;
  }
}

/// A message bubble: rounded corners with a small curled tail at the bottom corner on
/// [tailRight]'s side (no tail when [tail] is false).
class BubbleBorder extends ShapeBorder {
  const BubbleBorder({this.radius = 22, this.tailRight = true, this.tail = true, this.side = BorderSide.none});
  final double radius;
  final bool tailRight, tail;
  final BorderSide side;
  static const tailWidth = 7.0;

  @override
  EdgeInsetsGeometry get dimensions => tail ? (tailRight ? const EdgeInsets.only(right: tailWidth) : const EdgeInsets.only(left: tailWidth)) : EdgeInsets.zero;

  Path _path(Rect rect) {
    final r = radius.clamp(0, rect.shortestSide / 2).toDouble();
    if (!tail) return Path()..addRRect(RRect.fromRectAndRadius(rect, Radius.circular(r)));
    final body = tailRight
        ? Rect.fromLTRB(rect.left, rect.top, rect.right - tailWidth, rect.bottom)
        : Rect.fromLTRB(rect.left + tailWidth, rect.top, rect.right, rect.bottom);
    final p = Path()..addRRect(RRect.fromRectAndRadius(body, Radius.circular(r)));
    final b = rect.bottom;
    final t = Path();
    if (tailRight) {
      final x = body.right;
      t
        ..moveTo(x - 2, b - 18)
        ..quadraticBezierTo(x, b - 4, rect.right, b) // the tip
        ..quadraticBezierTo(x - 6, b + .5, x - 16, b - 4)
        ..close();
    } else {
      final x = body.left;
      t
        ..moveTo(x + 2, b - 18)
        ..quadraticBezierTo(x, b - 4, rect.left, b)
        ..quadraticBezierTo(x + 6, b + .5, x + 16, b - 4)
        ..close();
    }
    return Path.combine(PathOperation.union, p, t);
  }

  @override
  Path getOuterPath(Rect rect, {TextDirection? textDirection}) => _path(rect);
  @override
  Path getInnerPath(Rect rect, {TextDirection? textDirection}) => _path(rect.deflate(side.width));
  @override
  void paint(Canvas canvas, Rect rect, {TextDirection? textDirection}) {
    if (side.style == BorderStyle.none || side.width == 0) return;
    canvas.drawPath(_path(rect.deflate(side.width / 2)), side.toPaint());
  }

  @override
  ShapeBorder scale(double t) => BubbleBorder(radius: radius * t, tailRight: tailRight, tail: tail, side: side.scale(t));
  @override
  bool operator ==(Object o) => o is BubbleBorder && o.radius == radius && o.tailRight == tailRight && o.tail == tail && o.side == side;
  @override
  int get hashCode => Object.hash(radius, tailRight, tail, side);
}

/// Text colour that reads on [c].
Color inkOn(Color c) => c.computeLuminance() > .45 ? const Color(0xFF15171A) : Colors.white;

/// The scheme with the look's colour overrides: each set role replaces the generated one, and
/// the text role on it follows (readable) unless that is set too.
/// Chat On Steroids' palette (its styles.css variables): page, sunk sidebar, card, popover and
/// hover greys; soft blue accent; green/red/amber states.
ColorScheme steroidsScheme(Brightness b) => b == Brightness.dark
    ? const ColorScheme(
        brightness: Brightness.dark,
        primary: Color(0xFFB0CBED), onPrimary: Color(0xFF0F1B29),
        primaryContainer: Color(0xFF25313F), onPrimaryContainer: Color(0xFFD6E4F6),
        secondary: Color(0xFFB5B7B3), onSecondary: Color(0xFF181818),
        secondaryContainer: Color(0xFF30322F), onSecondaryContainer: Color(0xFFECEEEB),
        tertiary: Color(0xFF63C795), onTertiary: Color(0xFF0B1F15),
        tertiaryContainer: Color(0xFF10201A), onTertiaryContainer: Color(0xFFA6E6C4),
        error: Color(0xFFEF8A8A), onError: Color(0xFF2A0D0F),
        errorContainer: Color(0xFF241416), onErrorContainer: Color(0xFFF6C4C4),
        surface: Color(0xFF181818), onSurface: Color(0xFFECEEEB), onSurfaceVariant: Color(0xFFB5B7B3),
        surfaceDim: Color(0xFF141414), surfaceBright: Color(0xFF2C2D2C),
        surfaceContainerLowest: Color(0xFF141414), surfaceContainerLow: Color(0xFF20221F),
        surfaceContainer: Color(0xFF262725), surfaceContainerHigh: Color(0xFF2C2D2C),
        surfaceContainerHighest: Color(0xFF30322F),
        outline: Color(0xFF8F9488), outlineVariant: Color(0xFF323430),
        shadow: Color(0xFF000000), scrim: Color(0xFF000000),
        inverseSurface: Color(0xFFECEEEB), onInverseSurface: Color(0xFF181818), inversePrimary: Color(0xFF486F9D),
        surfaceTint: Color(0x00000000),
      )
    : const ColorScheme(
        brightness: Brightness.light,
        primary: Color(0xFF486F9D), onPrimary: Color(0xFFFFFFFF),
        primaryContainer: Color(0xFFEAF1F9), onPrimaryContainer: Color(0xFF1D3550),
        secondary: Color(0xFF56565E), onSecondary: Color(0xFFFFFFFF),
        secondaryContainer: Color(0xFFF0F0F2), onSecondaryContainer: Color(0xFF0C0C0E),
        tertiary: Color(0xFF1F7A4D), onTertiary: Color(0xFFFFFFFF),
        tertiaryContainer: Color(0xFFEEF6F1), onTertiaryContainer: Color(0xFF0E3B25),
        error: Color(0xFFB4262C), onError: Color(0xFFFFFFFF),
        errorContainer: Color(0xFFFBF0F0), onErrorContainer: Color(0xFF5E1216),
        surface: Color(0xFFF4F4F5), onSurface: Color(0xFF0C0C0E), onSurfaceVariant: Color(0xFF56565E),
        surfaceDim: Color(0xFFE9E9EC), surfaceBright: Color(0xFFFFFFFF),
        surfaceContainerLowest: Color(0xFFFFFFFF), surfaceContainerLow: Color(0xFFF7F7F8),
        surfaceContainer: Color(0xFFFFFFFF), surfaceContainerHigh: Color(0xFFFFFFFF),
        surfaceContainerHighest: Color(0xFFF0F0F2),
        outline: Color(0xFF6F6F78), outlineVariant: Color(0xFFE7E7EA),
        shadow: Color(0xFF0C0C0E), scrim: Color(0xFF000000),
        inverseSurface: Color(0xFF0C0C0E), onInverseSurface: Color(0xFFF4F4F5), inversePrimary: Color(0xFFB0CBED),
        surfaceTint: Color(0x00000000),
      );

ColorScheme applyLookColors(ColorScheme s, Map<String, int> cols) {
  if (cols.isEmpty) return s;
  Color? g(String k) => cols[k] == null ? null : Color(cols[k]!);
  Color? on(String base, String onKey) => g(onKey) ?? (g(base) == null ? null : inkOn(g(base)!));
  final surface = g('surface');
  final text = g('onSurface') ?? (surface == null ? null : inkOn(surface));
  return s.copyWith(
    primary: g('primary'), onPrimary: on('primary', 'onPrimary'),
    primaryContainer: g('primaryContainer'), onPrimaryContainer: on('primaryContainer', 'onPrimaryContainer'),
    secondary: g('secondary'), onSecondary: on('secondary', 'onSecondary'),
    secondaryContainer: g('secondaryContainer'), onSecondaryContainer: on('secondaryContainer', 'onSecondaryContainer'),
    tertiary: g('tertiary'), onTertiary: on('tertiary', 'onTertiary'),
    tertiaryContainer: g('tertiaryContainer'), onTertiaryContainer: on('tertiaryContainer', 'onTertiaryContainer'),
    error: g('error'), onError: on('error', 'onError'),
    surface: surface,
    onSurface: text,
    onSurfaceVariant: g('onSurfaceVariant') ?? text?.withValues(alpha: .72),
    surfaceContainerLowest: g('surfaceContainerLowest'),
    surfaceContainerLow: g('surfaceContainerLow'),
    surfaceContainer: g('surfaceContainer'),
    surfaceContainerHigh: g('surfaceContainerHigh'),
    surfaceContainerHighest: g('surfaceContainerHighest'),
    outline: g('outline'), outlineVariant: g('outlineVariant'),
  );
}

/// The surface a screen paints: see-through when a custom background is set, so it shows.
Color surfaceOf(BuildContext context) {
  final cs = Theme.of(context).colorScheme;
  return Look.current.hasBackground ? cs.surface.withValues(alpha: .55) : cs.surface;
}

/// Paints the custom background (a colour, a gradient, an image or a sandboxed HTML mod)
/// behind [child].
class AppBackdrop extends StatelessWidget {
  const AppBackdrop({super.key, required this.child});
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final bg = Look.current.background;
    if (bg == null) return child;
    Widget layer;
    final cols = [for (final c in (bg['colors'] as List? ?? const [])) if (c is int) Color(c)];
    switch (bg['type']) {
      case 'color' when cols.isNotEmpty:
        layer = ColoredBox(color: cols.first);
      case 'gradient' when cols.length > 1:
        layer = DecoratedBox(decoration: BoxDecoration(gradient: LinearGradient(begin: Alignment.topCenter, end: Alignment.bottomCenter, colors: cols)));
      case 'image':
        final f = File('${bg['path']}');
        layer = f.existsSync()
            ? Image.file(f, fit: BoxFit.cover, errorBuilder: (_, _, _) => const SizedBox.shrink())
            : const SizedBox.shrink();
      case 'video':
        layer = VideoBackdrop(key: ValueKey('vid-${bg['path']}'), path: '${bg['path']}');
      case 'mod':
        final mod = engine.settings.mods.where((x) => x['id'] == bg['id']).firstOrNull;
        layer = mod == null ? const SizedBox.shrink() : IgnorePointer(child: ModView(key: ValueKey('bg-${mod['id']}-${mod.hashCode}'), mod: mod));
      default:
        layer = const SizedBox.shrink();
    }
    return Stack(children: [
      Positioned.fill(child: ColoredBox(color: Theme.of(context).colorScheme.surface)),
      Positioned.fill(child: layer),
      // A photo or video is dimmed a little (or as much as the look says) so text stays readable.
      if ((bg['dim'] as num?) != 0 && (bg['type'] == 'image' || bg['type'] == 'video' || bg['dim'] != null))
        Positioned.fill(child: IgnorePointer(child: ColoredBox(color: Colors.black.withValues(alpha: ((bg['dim'] as num?)?.toDouble() ?? .25).clamp(0, .8))))),
      Positioned.fill(child: child),
    ]);
  }
}

/// HTML, CSS and JavaScript from a mod, in a web view that has no bridge to the app, no file
/// access and no way to read the app's data. It can only draw (and load web content).
class ModView extends StatefulWidget {
  const ModView({super.key, required this.mod});
  final Map<String, dynamic> mod;
  @override
  State<ModView> createState() => _ModViewState();
}

class _ModViewState extends State<ModView> {
  late final WebViewController _c;
  String? _error;

  static String page(Map<String, dynamic> m) {
    final html = '${m['html'] ?? ''}';
    final css = '${m['css'] ?? ''}'.replaceAll('</style', '<\\/style');
    final js = '${m['js'] ?? ''}'.replaceAll('</script', '<\\/script');
    final full = html.toLowerCase().contains('<html');
    final head = '<meta name="viewport" content="width=device-width,initial-scale=1"><style>html,body{margin:0;background:transparent}$css</style>';
    final tail = js.isEmpty ? '' : '<script>$js</script>';
    if (full) {
      final headTag = RegExp('<head[^>]*>', caseSensitive: false), bodyEnd = RegExp('</body>', caseSensitive: false);
      var out = headTag.hasMatch(html) ? html.replaceFirstMapped(headTag, (x) => '${x[0]}$head') : '$head$html';
      out = bodyEnd.hasMatch(out) ? out.replaceFirst(bodyEnd, '$tail</body>') : '$out$tail';
      return out;
    }
    return '<!doctype html><html><head>$head</head><body>$html$tail</body></html>';
  }

  @override
  void initState() {
    super.initState();
    _c = WebViewController()
      ..setJavaScriptMode(JavaScriptMode.unrestricted)
      ..setBackgroundColor(const Color(0x00000000))
      ..setNavigationDelegate(NavigationDelegate(
        // Links leave nothing behind in the app: only web pages, never intents or files.
        onNavigationRequest: (r) => r.url.startsWith('https://') || r.url.startsWith('about:') || r.url.startsWith('data:')
            ? NavigationDecision.navigate
            : NavigationDecision.prevent,
        onWebResourceError: (e) {
          if (e.isForMainFrame == true && mounted) setState(() => _error = e.description);
        },
      ));
    final p = _c.platform;
    if (p is AndroidWebViewController) {
      p.setAllowFileAccess(false);
      p.setAllowContentAccess(false);
    }
    _c.loadHtmlString(page(widget.mod));
  }

  @override
  Widget build(BuildContext context) {
    if (_error != null) {
      return Center(child: Text('This mod could not load: $_error', style: TextStyle(color: Theme.of(context).colorScheme.error)));
    }
    return WebViewWidget(controller: _c);
  }
}

class ModPage extends StatelessWidget {
  const ModPage({super.key, required this.mod});
  final Map<String, dynamic> mod;
  @override
  Widget build(BuildContext context) => Scaffold(
        appBar: AppBar(title: Text('${mod['title'] ?? mod['id']}')),
        body: SafeArea(top: false, child: ModView(mod: mod)),
      );
}

/// A card for a mod placed in the Chats tab or in Settings.
class ModCard extends StatelessWidget {
  const ModCard({super.key, required this.mod, this.height = 180});
  final Map<String, dynamic> mod;
  final double height;
  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return Card(
      clipBehavior: Clip.antiAlias,
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        SizedBox(height: height, child: IgnorePointer(child: ModView(key: ValueKey('card-${mod['id']}-${mod.hashCode}'), mod: mod))),
        ListTile(
          dense: true,
          leading: Icon(Icons.html_rounded, color: cs.primary),
          title: Text('${mod['title'] ?? mod['id']}'),
          trailing: const Icon(Icons.open_in_full_rounded),
          onTap: () => Navigator.of(context).push(MaterialPageRoute(builder: (_) => ModPage(mod: mod))),
        ),
      ]),
    );
  }
}

// ------------------------------------------------------------------ highlights

final _targets = <String, GlobalKey>{};

/// Marks a widget app_highlight can point at.
class HighlightTarget extends StatefulWidget {
  const HighlightTarget({super.key, required this.id, required this.child});
  final String id;
  final Widget child;
  @override
  State<HighlightTarget> createState() => _HighlightTargetState();
}

class _HighlightTargetState extends State<HighlightTarget> {
  final _key = GlobalKey();
  @override
  void initState() {
    super.initState();
    _targets[widget.id] = _key;
  }

  @override
  void dispose() {
    if (_targets[widget.id] == _key) _targets.remove(widget.id);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => KeyedSubtree(key: _key, child: widget.child);
}

/// The control showing [query] on screen now: the visible text (or tooltip) that matches best,
/// exact words first, then the shortest text containing them, and around it the nearest button,
/// switch, tile, chip or card. Hidden tabs (IndexedStack) and offstage widgets are skipped.
BuildContext? findControl(String query) {
  final q = query.trim().toLowerCase();
  if (q.isEmpty) return null;
  final root = WidgetsBinding.instance.rootElement;
  if (root == null) return null;
  Element? best;
  var bestScore = 1 << 30;
  void consider(Element e, String text) {
    final t = text.trim().toLowerCase();
    if (t.isEmpty || !t.contains(q)) return;
    final ro = e.renderObject;
    if (ro is! RenderBox || !ro.attached || !ro.hasSize || ro.size.isEmpty) return;
    final score = t == q ? 0 : 1 + t.length - q.length;
    if (score < bestScore) { bestScore = score; best = e; }
  }
  void visit(Element e) {
    final w = e.widget;
    if (w is Offstage && w.offstage) return;
    if (w is Visibility && !w.visible) return;
    if (w is HighlightLayer) return;
    if (w is Text) consider(e, w.data ?? w.textSpan?.toPlainText() ?? '');
    if (w is RichText) consider(e, w.text.toPlainText());
    if (w is Tooltip) consider(e, w.message ?? '');
    if (w is IndexedStack) {
      final kids = <Element>[];
      e.visitChildElements(kids.add);
      // IndexedStack has one child (its internal stack); the shown page is the index-th below it.
      void shownOnly(Element x) {
        final inner = <Element>[];
        x.visitChildElements(inner.add);
        if (inner.length > 1) {
          final i = (w.index ?? 0).clamp(0, inner.length - 1);
          visit(inner[i]);
        } else {
          for (final c in inner) { shownOnly(c); }
        }
      }
      for (final k in kids) { shownOnly(k); }
      return;
    }
    e.visitChildElements(visit);
  }
  visit(root);
  final hit = best;
  if (hit == null) return null;
  Element target = hit;
  var depth = 0;
  hit.visitAncestorElements((a) {
    final w = a.widget;
    if (w is ListTile || w is SwitchListTile || w is CheckboxListTile || w is RadioListTile || w is ButtonStyleButton ||
        w is IconButton || w is ChoiceChip || w is FilterChip || w is ActionChip || w is InputChip || w is Chip ||
        w is FloatingActionButton || w is Card || w is InkWell || w is SegmentedButton) {
      final ro = a.renderObject;
      if (ro is RenderBox && ro.hasSize && ro.size.height < 220) target = a;
      return false;
    }
    return ++depth < 40;
  });
  return target;
}

/// Draws the ring and label for engine.highlight, over the whole app. It switches to the
/// target's tab, scrolls it into view, and reports back whether it was found.
class HighlightLayer extends StatefulWidget {
  const HighlightLayer({super.key, required this.onTab});
  final ValueChanged<int> onTab;
  @override
  State<HighlightLayer> createState() => _HighlightLayerState();
}

class _HighlightLayerState extends State<HighlightLayer> with SingleTickerProviderStateMixin {
  late final _pulse = AnimationController(vsync: this, duration: const Duration(milliseconds: 1200));
  HighlightRequest? _req;
  Rect? _rect;
  Timer? _end;

  @override
  void initState() {
    super.initState();
    engine.highlight.addListener(_onReq);
  }

  @override
  void dispose() {
    engine.highlight.removeListener(_onReq);
    _end?.cancel();
    _pulse.dispose();
    super.dispose();
  }

  Future<void> _onReq() async {
    final req = engine.highlight.value;
    if (req == null) return;
    // A tab button is always visible in the pill: ring it where it is. Anything else lives on
    // a tab, which opens first.
    final tabIndex = req.find.isNotEmpty ? req.tab : appTargets[req.target];
    if (tabIndex != null && !req.target.startsWith('tab.')) widget.onTab(tabIndex);
    // Let the tab switch paint, then find the target and bring it into view.
    await Future<void>.delayed(const Duration(milliseconds: 350));
    final ctx = req.find.isNotEmpty ? findControl(req.find) : _targets[req.target]?.currentContext;
    if (ctx == null || !ctx.mounted) {
      if (!req.done.isCompleted) req.done.complete(false);
      return;
    }
    try {
      await Scrollable.ensureVisible(ctx, alignment: .3, duration: const Duration(milliseconds: 300), curve: Curves.easeOutCubic);
    } catch (_) {}
    if (!mounted || !ctx.mounted) {
      if (!req.done.isCompleted) req.done.complete(false);
      return;
    }
    final box = ctx.findRenderObject() as RenderBox?;
    final me = context.findRenderObject() as RenderBox?;
    if (box == null || me == null || !box.attached || !box.hasSize) {
      if (!req.done.isCompleted) req.done.complete(false);
      return;
    }
    final topLeft = box.localToGlobal(Offset.zero, ancestor: me);
    HapticFeedback.lightImpact();
    setState(() { _req = req; _rect = (topLeft & box.size).inflate(6); });
    _pulse.repeat(reverse: true);
    if (!req.done.isCompleted) req.done.complete(true);
    _end?.cancel();
    _end = Timer(Duration(seconds: req.seconds), _clear);
  }

  void _clear() {
    _end?.cancel();
    _pulse.stop();
    if (mounted) setState(() { _req = null; _rect = null; });
  }

  @override
  Widget build(BuildContext context) {
    final r = _rect, req = _req;
    if (r == null || req == null) return const SizedBox.shrink();
    final cs = Theme.of(context).colorScheme, t = Theme.of(context).textTheme;
    final size = MediaQuery.sizeOf(context);
    final below = r.center.dy < size.height / 2;
    return Positioned.fill(
      child: GestureDetector(
        behavior: HitTestBehavior.translucent,
        onTap: _clear,
        child: Stack(children: [
          AnimatedBuilder(
            animation: _pulse,
            builder: (context, _) => Positioned.fromRect(
              rect: r.inflate(4 * _pulse.value),
              child: IgnorePointer(child: CustomPaint(painter: _Ring(cs.primary, _pulse.value))),
            ),
          ),
          if (req.text.isNotEmpty)
            Positioned(
              left: 24, right: 24,
              top: below ? r.bottom + 12 : null,
              bottom: below ? null : size.height - r.top + 12,
              child: Center(
                child: TweenAnimationBuilder<double>(
                  tween: Tween(begin: 0, end: 1),
                  duration: const Duration(milliseconds: 380),
                  curve: const SpringCurve(),
                  builder: (context, v, child) => Opacity(opacity: v.clamp(0, 1), child: Transform.scale(scale: .85 + .15 * v, child: child)),
                  child: Material(
                    color: cs.inverseSurface,
                    shape: const StadiumBorder(),
                    elevation: 4,
                    child: Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 10),
                      child: Text(req.text, textAlign: TextAlign.center, style: t.bodyMedium?.copyWith(color: cs.onInverseSurface)),
                    ),
                  ),
                ),
              ),
            ),
        ]),
      ),
    );
  }
}

/// An outline only (the target stays readable inside it) with a soft glow that breathes.
class _Ring extends CustomPainter {
  _Ring(this.color, this.t);
  final Color color;
  final double t;
  @override
  void paint(Canvas canvas, Size size) {
    final radius = Radius.circular((size.shortestSide / 2).clamp(8.0, 28.0));
    final rr = RRect.fromRectAndRadius(Offset.zero & size, radius);
    canvas.drawRRect(rr, Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 6
      ..color = color.withValues(alpha: .25 + .25 * t)
      ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 8));
    canvas.drawRRect(rr, Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 3
      ..color = color);
  }

  @override
  bool shouldRepaint(_Ring old) => old.t != t || old.color != color;
}


/// A video file playing behind the app: muted, looping, covering the screen. It pauses while
/// the app is in the background, and a file that cannot play shows nothing.
class VideoBackdrop extends StatefulWidget {
  const VideoBackdrop({super.key, required this.path});
  final String path;
  @override
  State<VideoBackdrop> createState() => _VideoBackdropState();
}

class _VideoBackdropState extends State<VideoBackdrop> with WidgetsBindingObserver {
  VideoPlayerController? _c;
  bool _failed = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    final f = File(widget.path);
    if (!f.existsSync()) { _failed = true; return; }
    final c = VideoPlayerController.file(f, videoPlayerOptions: VideoPlayerOptions(mixWithOthers: true));
    _c = c;
    c.initialize().then((_) async {
      await c.setVolume(0);
      await c.setLooping(true);
      await c.play();
      if (mounted) setState(() {});
    }).catchError((Object _) {
      if (mounted) setState(() => _failed = true);
    });
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState s) {
    final c = _c;
    if (c == null || !c.value.isInitialized) return;
    if (s == AppLifecycleState.resumed) { c.play(); } else if (s == AppLifecycleState.paused) { c.pause(); }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _c?.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final c = _c;
    if (_failed || c == null || !c.value.isInitialized) return const SizedBox.shrink();
    return ClipRect(
      child: FittedBox(
        fit: BoxFit.cover,
        child: SizedBox(width: c.value.size.width, height: c.value.size.height, child: VideoPlayer(c)),
      ),
    );
  }
}
