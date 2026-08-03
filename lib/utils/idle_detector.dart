import 'dart:async';
import 'package:flutter/material.dart';
import 'package:gb_hos_cust/screens/ads_screen.dart';

/// Wraps the entire app and pushes the guest back to [AdsScreen] when there
/// has been no pointer input for [timeout].
///
/// Mount this once at the [MaterialApp.builder] level (not per-screen) so a
/// single [Listener] sits above the Navigator and receives pointer events for
/// *every* route — pushed pages, modal bottom sheets, dialogs. The old
/// per-screen wrapper missed inputs on routes pushed above it, which is why
/// browsing the menu / configuring the cart would still time out at 1 minute.
class IdleDetector extends StatefulWidget {
  final Widget child;
  final Duration timeout;

  const IdleDetector({
    super.key,
    required this.child,
    this.timeout = const Duration(minutes: 2),
  });

  // AdsScreen toggles this in initState/dispose so the timer doesn't keep
  // re-pushing AdsScreen on top of itself once we're already there.
  static bool _suppressed = false;
  static void suppress() => _suppressed = true;
  static void release() => _suppressed = false;

  // Plumbed into MaterialApp.navigatorKey so the timer callback can navigate
  // without a page-specific BuildContext. Public so main.dart can wire it.
  static final navigatorKey = GlobalKey<NavigatorState>();

  @override
  State<IdleDetector> createState() => _IdleDetectorState();
}

class _IdleDetectorState extends State<IdleDetector> {
  Timer? _timer;

  @override
  void initState() {
    super.initState();
    _resetTimer();
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  void _resetTimer() {
    _timer?.cancel();
    _timer = Timer(widget.timeout, _onTimeout);
  }

  void _onTimeout() {
    if (IdleDetector._suppressed) return;
    final nav = IdleDetector.navigatorKey.currentState ?? Navigator.of(context);
    nav.pushAndRemoveUntil(
      MaterialPageRoute(builder: (context) => const AdsScreen()),
      (route) => false, // wipe history so back button doesn't return
    );
  }

  @override
  Widget build(BuildContext context) {
    return Listener(
      onPointerDown: (_) => _resetTimer(),
      onPointerMove: (_) => _resetTimer(),
      onPointerUp: (_) => _resetTimer(),
      behavior: HitTestBehavior.translucent,
      child: widget.child,
    );
  }
}

