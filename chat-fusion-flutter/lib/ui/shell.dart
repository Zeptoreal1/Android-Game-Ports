import 'dart:async';

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:webview_flutter/webview_flutter.dart';

import '../main.dart';
import 'chat.dart';
import 'chats.dart';
import 'expressive.dart';
import 'phone.dart';
import 'space.dart';
import 'settings.dart';
import 'tools.dart';
import 'look.dart';
import 'sidebar.dart';

/// Which tab the floating pill shows; other screens switch tabs through this.
final tab = ValueNotifier<int>(0);

/// Whether the keyboard is open, published by the shell (which sees the real inset: its
/// Scaffold strips the inset from everything below it). Widgets that read it rebuild when it
/// changes, so the composer can never be left floating or hidden behind the pill.
class KeyboardState extends InheritedWidget {
  const KeyboardState({super.key, required this.open, required super.child});
  final bool open;
  static bool of(BuildContext context) => context.dependOnInheritedWidgetOfExactType<KeyboardState>()?.open ?? MediaQuery.viewInsetsOf(context).bottom > 0;
  @override
  bool updateShouldNotify(KeyboardState old) => old.open != open;
}

/// The app: the four sections behind a floating pill bar, and the ChatGPT pages underneath
/// (each chat's WebView stays alive under the UI; "Open in ChatGPT" slides the UI away).
class AppShell extends StatefulWidget {
  const AppShell({super.key});
  @override
  State<AppShell> createState() => _AppShellState();
}

class _AppShellState extends State<AppShell> {
  StreamSubscription<String>? _toasts;
  Timer? _signInWatch;


  @override
  void initState() {
    super.initState();
    engine.navRequest.addListener(_onNav);
    _toasts = engine.toasts.listen((s) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(s)));
    });
    // What loading had to recover from (an unreadable file, a restored backup, chats this
    // version could not open) is told once, and stays until dismissed.
    final notice = engine.startupNotice;
    if (notice != null) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted) return;
        ScaffoldMessenger.of(context).showMaterialBanner(MaterialBanner(
          content: Text(notice),
          leading: const Icon(Icons.restore_rounded),
          actions: [TextButton(onPressed: () => ScaffoldMessenger.of(context).hideCurrentMaterialBanner(), child: const Text('OK'))],
        ));
        engine.startupNotice = null;
      });
    }
  }

  void _onNav() {
    final r = engine.navRequest.value;
    if (r == null) return;
    if (engine.shownPage != null) engine.hidePage();
    tab.value = r.$1;
  }

  @override
  void dispose() {
    engine.navRequest.removeListener(_onNav);
    _toasts?.cancel();
    _signInWatch?.cancel();
    super.dispose();
  }

  /// Watches the sign-in page while it is shown. The timer field is cleared whenever it
  /// stops (signed in, or the page closed), so the next time the page opens it starts again.
  void _watchSignIn() {
    _signInWatch?.cancel();
    _signInWatch = Timer.periodic(const Duration(seconds: 2), (t) async {
      if (engine.shownPage != 'signin') {
        t.cancel();
        if (identical(_signInWatch, t)) _signInWatch = null;
        return;
      }
      final st = await engine.signInPage?.status() ?? {};
      if (st['signedIn'] == true && st['composer'] == true) {
        t.cancel();
        if (identical(_signInWatch, t)) _signInWatch = null;
        engine.update((s) => s.signedIn = true);
        engine.hidePage();
        if (mounted) ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Signed in to ChatGPT')));
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: Listenable.merge([engine, tab]),
      builder: (context, _) {
        final shown = engine.shownPage != null;
        if (engine.shownPage == 'signin' && _signInWatch == null) _watchSignIn();
        final keyboard = MediaQuery.viewInsetsOf(context).bottom > 0;
        final pages = <String, WebViewController>{
          if (engine.signInPage != null) 'signin': engine.signInPage!.controller,
          for (final e in engine.pages.entries) e.key: e.value.controller,
        };
        // The page being shown is painted last, so it is on top of the other pages.
        final order = pages.keys.toList()..sort((a, b) => (a == engine.shownPage ? 1 : 0) - (b == engine.shownPage ? 1 : 0));
        return PopScope(
          canPop: !shown && tab.value == 0,
          onPopInvokedWithResult: (did, _) {
            if (did) return;
            if (shown) { engine.hidePage(); return; }
            tab.value = 0;
          },
          child: Stack(children: [
            for (final k in order) Positioned.fill(child: WebViewWidget(key: ValueKey('page-$k'), controller: pages[k]!)),
            if (shown) Positioned(top: 0, left: 0, right: 0, child: _PageBar(onClose: engine.hidePage)),
            AnimatedSlide(
              offset: shown ? const Offset(0, 1.02) : Offset.zero,
              duration: const Duration(milliseconds: 520),
              curve: shown ? Curves.easeInCubic : const SpringCurve(),
              child: IgnorePointer(
                ignoring: shown,
                child: AppBackdrop(child: Scaffold(
                  key: shellKey,
                  backgroundColor: Colors.transparent,
                  drawer: const Sidebar(),
                  drawerEdgeDragWidth: 36,
                  drawerScrimColor: Colors.black.withValues(alpha: .45),
                  body: KeyboardState(
                    open: keyboard,
                    child: _Switcher(index: tab.value, children: const [
                      ChatScreen(), ChatsScreen(), SpaceScreen(), PhoneScreen(), ToolsScreen(), SettingsScreen(),
                    ]),
                  ),
                )),
              ),
            ),
            if (!shown) HighlightLayer(onTab: (i) => tab.value = i),
          ]),
        );
      },
    );
  }
}

/// The top-level screens, kept alive (an IndexedStack), with the screen that comes in fading
/// and sliding up a little on a spring.
class _Switcher extends StatefulWidget {
  const _Switcher({required this.index, required this.children});
  final int index;
  final List<Widget> children;
  @override
  State<_Switcher> createState() => _SwitcherState();
}

class _SwitcherState extends State<_Switcher> with SingleTickerProviderStateMixin {
  late final _c = AnimationController(vsync: this, duration: const Duration(milliseconds: 420), value: 1);
  @override
  void didUpdateWidget(_Switcher old) {
    super.didUpdateWidget(old);
    if (old.index != widget.index) _c.forward(from: 0);
  }

  @override
  void dispose() { _c.dispose(); super.dispose(); }

  @override
  Widget build(BuildContext context) => AnimatedBuilder(
        animation: _c,
        builder: (_, child) {
          final v = const SpringCurve(damping: .8).transform(_c.value);
          return Opacity(opacity: (.2 + .8 * _c.value).clamp(0, 1), child: Transform.translate(offset: Offset(0, (1 - v) * 18), child: child));
        },
        child: IndexedStack(index: widget.index, children: widget.children),
      );
}

class _PageBar extends StatelessWidget {
  const _PageBar({required this.onClose});
  final VoidCallback onClose;
  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return SafeArea(
      bottom: false,
      child: Align(
        alignment: Alignment.topRight,
        child: Padding(
          padding: const EdgeInsets.all(8),
          child: FloatingActionButton.small(
            heroTag: 'closePage',
            backgroundColor: cs.primaryContainer,
            foregroundColor: cs.onPrimaryContainer,
            onPressed: onClose,
            tooltip: 'Back to Chat Fusion',
            child: const Icon(Icons.close_rounded),
          ),
        ),
      ),
    );
  }
}
