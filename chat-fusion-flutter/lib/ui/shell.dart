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

  static const _dests = [
    (Icons.chat_bubble_outline_rounded, Icons.chat_bubble_rounded, 'Chat'),
    (Icons.forum_outlined, Icons.forum_rounded, 'Chats'),
    (Icons.folder_outlined, Icons.folder_rounded, 'Space'),
    (Icons.phone_android_outlined, Icons.phone_android_rounded, 'Phone'),
    (Icons.handyman_outlined, Icons.handyman_rounded, 'Tools'),
    (Icons.tune_outlined, Icons.tune_rounded, 'Settings'),
  ];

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
                  backgroundColor: Colors.transparent,
                  extendBody: true,
                  body: KeyboardState(
                    open: keyboard,
                    child: IndexedStack(index: tab.value, children: const [
                      ChatScreen(), ChatsScreen(), SpaceScreen(), PhoneScreen(), ToolsScreen(), SettingsScreen(),
                    ]),
                  ),
                  bottomNavigationBar: AnimatedSlide(
                    offset: keyboard ? const Offset(0, 1.6) : Offset.zero,
                    duration: const Duration(milliseconds: 280),
                    curve: Curves.easeOutCubic,
                    child: _PillBar(index: tab.value, dests: _dests, onTap: (i) {
                      HapticFeedback.selectionClick();
                      tab.value = i;
                    }),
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

/// M3 Expressive floating toolbar used as navigation: a pill that floats above content, the
/// selected item grows into a labelled pill with a spring.
class _PillBar extends StatelessWidget {
  const _PillBar({required this.index, required this.dests, required this.onTap});
  final int index;
  final List<(IconData, IconData, String)> dests;
  final ValueChanged<int> onTap;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final running = engine.chats.where((c) => c.running).length;
    final waiting = engine.approvals.length;
    return SafeArea(
      top: false,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
        child: Center(
          heightFactor: 1,
          child: FittedBox(fit: BoxFit.scaleDown, child: Material(
            color: cs.surfaceContainerHighest,
            elevation: 3,
            shadowColor: cs.shadow.withValues(alpha: .35),
            shape: const StadiumBorder(),
            child: Padding(
              padding: const EdgeInsets.all(6),
              child: Row(mainAxisSize: MainAxisSize.min, children: [
                for (var i = 0; i < dests.length; i++)
                  HighlightTarget(
                    id: 'tab.${dests[i].$3.toLowerCase()}',
                    child: _PillItem(
                      icon: dests[i].$1, selectedIcon: dests[i].$2, label: dests[i].$3, selected: i == index, onTap: () => onTap(i),
                      badge: i == 0 && waiting > 0 ? '$waiting' : i == 1 && running > 0 ? '$running' : null,
                    ),
                  ),
              ]),
            ),
          )),
        ),
      ),
    );
  }
}

class _PillItem extends StatelessWidget {
  const _PillItem({required this.icon, required this.selectedIcon, required this.label, required this.selected, required this.onTap, this.badge});
  final IconData icon, selectedIcon;
  final String label;
  final bool selected;
  final VoidCallback onTap;
  final String? badge;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final t = Theme.of(context).textTheme;
    return Semantics(
      selected: selected,
      button: true,
      label: label,
      child: InkWell(
        onTap: onTap,
        customBorder: const StadiumBorder(),
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 420),
          curve: const SpringCurve(damping: .72),
          height: 48,
          padding: EdgeInsets.symmetric(horizontal: selected ? 16 : 11),
          decoration: ShapeDecoration(shape: const StadiumBorder(), color: selected ? cs.primary : Colors.transparent),
          child: Row(mainAxisSize: MainAxisSize.min, children: [
            Badge(
              isLabelVisible: badge != null,
              label: Text(badge ?? ''),
              child: Icon(selected ? selectedIcon : icon, size: 22, color: selected ? cs.onPrimary : cs.onSurfaceVariant),
            ),
            AnimatedSize(
              duration: const Duration(milliseconds: 420),
              curve: const SpringCurve(damping: .72),
              child: selected
                  ? Padding(padding: const EdgeInsets.only(left: 8), child: Text(label, style: t.labelLarge?.copyWith(color: cs.onPrimary, fontWeight: FontWeight.w600)))
                  : const SizedBox.shrink(),
            ),
          ]),
        ),
      ),
    );
  }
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
